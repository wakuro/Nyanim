"""Dépendances FastAPI partagées."""

from __future__ import annotations

import uuid
from collections.abc import AsyncIterator
from typing import Annotated

from arq.connections import ArqRedis
from fastapi import Depends, Header, Request
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from redis.asyncio import Redis
from sqlalchemy.ext.asyncio import AsyncSession

from anima.core.config import Settings, get_settings
from anima.core.exceptions import AuthenticationError, PermissionDeniedError
from anima.core.logging import user_id_var
from anima.core.security import TokenService, TokenType
from anima.models.user import User, UserPreferences
from anima.services.auth_service import AuthService, DeviceInfo
from anima.services.cache import CacheService
from anima.services.ratelimit import RateLimiter
from anima.services.sync_service import SyncService

# ``auto_error=False`` : on préfère lever nos propres erreurs RFC 7807 plutôt
# que le 403 générique de Starlette, qui ne dit rien d'exploitable au client.
bearer_scheme = HTTPBearer(auto_error=False)


def get_app_settings() -> Settings:
    return get_settings()


async def get_session(request: Request) -> AsyncIterator[AsyncSession]:
    factory = request.app.state.session_factory
    async with factory() as session:
        try:
            yield session
        except Exception:
            await session.rollback()
            raise


def get_redis(request: Request) -> Redis:
    return request.app.state.redis  # type: ignore[no-any-return]


def get_arq(request: Request) -> ArqRedis | None:
    """File de tâches de fond, ou ``None`` si elle n'a pas pu s'ouvrir."""
    return getattr(request.app.state, "arq_pool", None)


def get_token_service(request: Request) -> TokenService:
    return request.app.state.token_service  # type: ignore[no-any-return]


def get_cache(
    redis: Annotated[Redis, Depends(get_redis)],
    settings: Annotated[Settings, Depends(get_app_settings)],
) -> CacheService:
    return CacheService(redis, settings)


def get_rate_limiter(redis: Annotated[Redis, Depends(get_redis)]) -> RateLimiter:
    return RateLimiter(redis)


def get_auth_service(
    session: Annotated[AsyncSession, Depends(get_session)],
    settings: Annotated[Settings, Depends(get_app_settings)],
    tokens: Annotated[TokenService, Depends(get_token_service)],
    redis: Annotated[Redis, Depends(get_redis)],
) -> AuthService:
    return AuthService(session, settings, tokens, redis)


def get_sync_service(
    request: Request,
    session: Annotated[AsyncSession, Depends(get_session)],
    settings: Annotated[Settings, Depends(get_app_settings)],
) -> SyncService:
    return SyncService(session, settings, publisher=request.app.state.sync_publisher)


# ── Authentification ───────────────────────────────────────────────────────
async def get_current_user(
    request: Request,
    session: Annotated[AsyncSession, Depends(get_session)],
    tokens: Annotated[TokenService, Depends(get_token_service)],
    credentials: Annotated[HTTPAuthorizationCredentials | None, Depends(bearer_scheme)] = None,
) -> User:
    if credentials is None or not credentials.credentials:
        raise AuthenticationError("Jeton d'accès manquant.")

    payload = tokens.decode(credentials.credentials, expected_type=TokenType.ACCESS)

    redis: Redis = request.app.state.redis
    # Révocation immédiate : le seul point où l'on renonce au « sans état »,
    # et seulement pour la durée de vie résiduelle du jeton (15 min au plus).
    #
    # Une borne temporelle, pas une liste de `jti` : le serveur ne connaît pas
    # les identifiants des jetons d'accès en circulation — ils sont sans état,
    # c'est tout leur intérêt. La liste noire par `jti` qui existait ici ne
    # pouvait donc jamais être alimentée : vérifié, la clé était lue à chaque
    # requête et écrite nulle part. « Déconnecter tous les appareils » laissait
    # ainsi les jetons d'accès valides un quart d'heure de plus.
    scopes = [f"jwt:revoked_before:user:{payload.subject}"]
    if payload.device_id is not None:
        scopes.append(f"jwt:revoked_before:dev:{payload.device_id}")
    for raw in await redis.mget(scopes):
        if raw is not None and payload.issued_at < int(raw):
            raise AuthenticationError("Cette session a été fermée. Veuillez vous reconnecter.")

    user = await session.get(User, payload.subject)
    if user is None or not user.is_active:
        raise AuthenticationError("Compte introuvable ou désactivé.")

    request.state.device_id = payload.device_id
    user_id_var.set(str(user.id))
    return user


async def get_optional_user(
    request: Request,
    session: Annotated[AsyncSession, Depends(get_session)],
    tokens: Annotated[TokenService, Depends(get_token_service)],
    credentials: Annotated[HTTPAuthorizationCredentials | None, Depends(bearer_scheme)] = None,
) -> User | None:
    """Seule une requête sans jeton est une consultation publique.

    Le 401 permet au client de renouveler sa session plutôt que d'écraser
    ses fiches personnalisées avec une réponse anonyme.
    """
    if credentials is None:
        return None
    return await get_current_user(request, session, tokens, credentials)


async def require_admin(
    user: Annotated[User, Depends(get_current_user)],
) -> User:
    if not user.is_admin:
        raise PermissionDeniedError("Cette action est réservée à l'administration.")
    return user


async def get_user_preferences(
    session: Annotated[AsyncSession, Depends(get_session)],
    user: Annotated[User, Depends(get_current_user)],
) -> UserPreferences:
    if user.preferences is not None:
        return user.preferences
    # Filet de sécurité pour les comptes créés avant l'introduction des
    # préférences : on matérialise les valeurs par défaut à la volée.
    prefs = UserPreferences(user_id=user.id)
    session.add(prefs)
    await session.flush()
    return prefs


# ── Divers ─────────────────────────────────────────────────────────────────
def get_device_info(
    request: Request,
    x_device_install_id: Annotated[str | None, Header()] = None,
    x_device_platform: Annotated[str | None, Header()] = None,
    x_device_model: Annotated[str | None, Header()] = None,
    x_app_version: Annotated[str | None, Header()] = None,
    user_agent: Annotated[str | None, Header()] = None,
) -> DeviceInfo:
    return DeviceInfo(
        install_id=x_device_install_id or str(uuid.uuid4()),
        platform=(x_device_platform or "unknown")[:16],
        model_name=x_device_model,
        app_version=x_app_version,
        user_agent=user_agent,
        ip_address=client_ip(request),
    )


def client_ip(request: Request) -> str | None:
    """IP réelle du client derrière un reverse proxy.

    On lit le n-ième maillon de ``X-Forwarded-For`` **en partant de la fin**,
    où n est le nombre de relais de confiance (``trusted_proxy_hops``).

    Pourquoi pas le premier
    -----------------------
    Nginx — donc Nginx Proxy Manager — construit l'en-tête avec
    ``$proxy_add_x_forwarded_for``, c'est-à-dire « ce que le client a envoyé,
    suivi de l'adresse réellement vue ». Le **premier** maillon est donc celui
    que l'appelant a écrit lui-même : le lire laissait n'importe qui usurper
    une IP en ajoutant simplement l'en-tête, et vider ainsi les compartiments
    de débit de ``/auth/login`` et ``/auth/register``. Le dernier maillon,
    lui, est écrit par notre propre passerelle.
    """
    forwarded = request.headers.get("x-forwarded-for")
    if forwarded:
        hops = [part.strip() for part in forwarded.split(",") if part.strip()]
        trusted = max(1, get_settings().trusted_proxy_hops)
        # Moins de maillons que de relais annoncés : l'en-tête n'a pas été
        # produit par la chaîne attendue, on ne lui fait pas confiance.
        if len(hops) >= trusted:
            return hops[-trusted]
    return request.client.host if request.client else None


SessionDep = Annotated[AsyncSession, Depends(get_session)]
SettingsDep = Annotated[Settings, Depends(get_app_settings)]
CurrentUser = Annotated[User, Depends(get_current_user)]
OptionalUser = Annotated["User | None", Depends(get_optional_user)]
AdminUser = Annotated[User, Depends(require_admin)]
CacheDep = Annotated[CacheService, Depends(get_cache)]
RateLimitDep = Annotated[RateLimiter, Depends(get_rate_limiter)]
PreferencesDep = Annotated[UserPreferences, Depends(get_user_preferences)]
DeviceDep = Annotated[DeviceInfo, Depends(get_device_info)]
ArqDep = Annotated["ArqRedis | None", Depends(get_arq)]
