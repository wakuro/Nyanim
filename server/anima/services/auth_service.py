"""Inscription, connexion, rotation des jetons et enregistrement des appareils."""

from __future__ import annotations

import secrets
import uuid
from dataclasses import dataclass
from datetime import timedelta

from redis.asyncio import Redis
from sqlalchemy import and_, select, update
from sqlalchemy.dialects.postgresql import insert as pg_insert
from sqlalchemy.exc import IntegrityError
from sqlalchemy.ext.asyncio import AsyncSession

from anima.core.clock import utcnow
from anima.core.config import Settings
from anima.core.exceptions import AuthenticationError, ConflictError, TokenReuseError
from anima.core.logging import get_logger
from anima.core.security import (
    TokenPayload,
    TokenService,
    TokenType,
    hash_password,
    hash_refresh_token,
    password_needs_rehash,
    verify_password,
)
from anima.models.auth import RefreshToken, RevokedTokenFamily
from anima.models.user import User, UserDevice, UserPreferences

log = get_logger(__name__)


@dataclass(frozen=True, slots=True)
class AuthTokens:
    access_token: str
    refresh_token: str
    expires_in: int
    device_id: uuid.UUID
    token_type: str = "Bearer"  # noqa: S105 - schéma d'authentification, pas un secret


@dataclass(frozen=True, slots=True)
class DeviceInfo:
    install_id: str
    platform: str = "unknown"
    model_name: str | None = None
    app_version: str | None = None
    user_agent: str | None = None
    ip_address: str | None = None


async def require_active_session(redis: Redis, payload: TokenPayload) -> None:
    """Même borne de révocation pour HTTP et les abonnements de synchronisation."""
    scopes = [f"jwt:revoked_before:user:{payload.subject}"]
    if payload.device_id is not None:
        scopes.append(f"jwt:revoked_before:dev:{payload.device_id}")
    for raw in await redis.mget(scopes):
        if raw is not None and payload.issued_at <= float(raw):
            raise AuthenticationError("Cette session a été fermée. Veuillez vous reconnecter.")


class AuthService:
    def __init__(
        self,
        session: AsyncSession,
        settings: Settings,
        tokens: TokenService,
        redis: Redis | None = None,
    ) -> None:
        self._session = session
        self._settings = settings
        self._tokens = tokens
        #: Optionnel : les tests construisent le service sans Redis. Seule la
        #: révocation immédiate des jetons d'accès en dépend.
        self._redis = redis

    # ─────────────────────────────────────────────────────────────────────
    async def register(
        self, *, email: str, password: str, display_name: str | None, device: DeviceInfo
    ) -> tuple[User, AuthTokens]:
        normalized = email.strip().lower()
        user = User(
            email=email.strip(),
            email_normalized=normalized,
            password_hash=hash_password(password),
            display_name=display_name,
        )
        # Les préférences par défaut sont créées immédiatement : sans elles,
        # la sélection de source n'aurait rien sur quoi s'appuyer au tout
        # premier appel, avant même l'onboarding.
        user.preferences = UserPreferences(
            preferred_langs=["vostfr", "vf"],
            preferred_resolutions=["1080p", "720p"],
            preferred_codecs=["h264", "h265", "av1"],
        )
        self._session.add(user)
        try:
            await self._session.flush()
        except IntegrityError as exc:
            await self._session.rollback()
            raise ConflictError("Un compte existe déjà avec cette adresse e-mail.") from exc

        tokens = await self._issue_session(user, device)
        await self._session.commit()
        return user, tokens

    # ─────────────────────────────────────────────────────────────────────
    async def login(
        self, *, email: str, password: str, device: DeviceInfo
    ) -> tuple[User, AuthTokens]:
        stmt = select(User).where(User.email_normalized == email.strip().lower())
        user = (await self._session.execute(stmt)).scalar_one_or_none()

        if user is None:
            # Vérification factice : sans elle, l'écart de temps de réponse
            # entre « e-mail inconnu » et « mot de passe faux » permettrait
            # d'énumérer les comptes existants.
            verify_password(password, hash_password(secrets.token_urlsafe(16)))
            raise AuthenticationError("Adresse e-mail ou mot de passe incorrect.")

        if not verify_password(password, user.password_hash):
            raise AuthenticationError("Adresse e-mail ou mot de passe incorrect.")
        if not user.is_active:
            raise AuthenticationError("Ce compte est désactivé.")

        if password_needs_rehash(user.password_hash):
            # Remontée transparente du coût Argon2, sans rien demander à
            # l'utilisateur.
            user.password_hash = hash_password(password)

        user.last_login_at = utcnow()
        tokens = await self._issue_session(user, device)
        await self._session.commit()
        return user, tokens

    # ─────────────────────────────────────────────────────────────────────
    async def refresh(self, *, refresh_token: str, device: DeviceInfo) -> AuthTokens:
        """Échange un refresh token contre un nouveau couple de jetons.

        Détection de rejeu
        ------------------
        Si le jeton présenté a **déjà été consommé**, deux explications
        seulement : le client rejoue une requête, ou un attaquant utilise un
        jeton volé. Impossible de trancher — on traite donc le cas comme un
        vol et on révoque **toute la famille**. L'attaquant et la victime sont
        déconnectés ; la victime se reconnecte, l'attaquant n'a plus rien.
        Sans cette règle, un jeton dérobé resterait exploitable indéfiniment
        par rotations successives.
        """
        payload = self._tokens.decode(refresh_token, expected_type=TokenType.REFRESH)
        token_hash = hash_refresh_token(refresh_token)

        stmt = select(RefreshToken).where(RefreshToken.token_hash == token_hash)
        stored = (await self._session.execute(stmt)).scalar_one_or_none()

        if stored is None:
            raise AuthenticationError("Session expirée, veuillez vous reconnecter.")

        if stored.consumed_at is not None or stored.revoked_at is not None:
            await self._revoke_family(stored.family_id, stored.user_id, reason="reuse_detected")
            await self._session.commit()
            log.warning(
                "auth.refresh_reuse_detected",
                user_id=str(stored.user_id),
                family_id=str(stored.family_id),
            )
            raise TokenReuseError(
                "Cette session a été invalidée pour raison de sécurité. Veuillez vous reconnecter."
            )

        if stored.expires_at <= utcnow():
            raise AuthenticationError("Session expirée, veuillez vous reconnecter.")

        user = await self._session.get(User, stored.user_id)
        if user is None or not user.is_active:
            raise AuthenticationError("Ce compte n'est plus accessible.")

        now = utcnow()
        stored.consumed_at = now

        device_id = stored.device_id or (await self._upsert_device(user.id, device)).id
        issued = self._tokens.create_refresh_token(
            subject=user.id,
            device_id=device_id,
            family_id=stored.family_id,  # la lignée est conservée
            is_admin=user.is_admin,
        )
        new_row = RefreshToken(
            user_id=user.id,
            device_id=device_id,
            token_hash=hash_refresh_token(issued.token),
            family_id=stored.family_id,
            jti=issued.jti,
            expires_at=now + timedelta(seconds=self._settings.refresh_token_ttl_seconds),
            user_agent=device.user_agent,
            ip_address=device.ip_address,
        )
        self._session.add(new_row)
        await self._session.flush()
        stored.replaced_by_id = new_row.id

        access = self._tokens.create_access_token(
            subject=user.id, device_id=device_id, is_admin=user.is_admin
        )
        await self._session.commit()
        _ = payload  # le contenu est validé, seule la ligne en base fait foi
        return AuthTokens(
            access_token=access.token,
            refresh_token=issued.token,
            expires_in=access.expires_in,
            device_id=device_id,
        )

    # ─────────────────────────────────────────────────────────────────────
    async def logout(self, *, refresh_token: str) -> None:
        token_hash = hash_refresh_token(refresh_token)
        row = (
            await self._session.execute(
                select(RefreshToken).where(RefreshToken.token_hash == token_hash)
            )
        ).scalar_one_or_none()
        if row is None:
            return

        row.revoked_at = utcnow()
        row.revoked_reason = "logout"
        await self._session.commit()
        # Le refresh est mort, mais le jeton d'**accès** déjà émis vivait
        # encore jusqu'à quinze minutes : se déconnecter ne déconnectait donc
        # pas vraiment. On pose une borne pour cet appareil.
        if row.device_id is not None:
            await self._revoke_access_before(f"dev:{row.device_id}")

    async def logout_all_devices(self, user_id: uuid.UUID) -> None:
        await self._session.execute(
            update(RefreshToken)
            .where(and_(RefreshToken.user_id == user_id, RefreshToken.revoked_at.is_(None)))
            .values(revoked_at=utcnow(), revoked_reason="logout_all")
        )
        await self._session.commit()
        await self._revoke_access_before(f"user:{user_id}")

    async def _revoke_access_before(self, scope: str) -> None:
        """Invalide les jetons d'accès émis avant maintenant, pour ce périmètre.

        Pourquoi une borne temporelle et pas une liste de ``jti``
        --------------------------------------------------------
        Le serveur ne connaît pas les identifiants des jetons d'accès en
        circulation : ils sont sans état, c'est tout leur intérêt. Une liste
        noire par ``jti`` ne pouvait donc jamais être alimentée — et de fait
        elle ne l'était pas, la clé était lue à chaque requête et écrite nulle
        part.

        Une borne « rien d'émis avant cet instant » se pose, elle, en une
        écriture. Son TTL est la durée de vie d'un jeton d'accès : au-delà,
        tous les jetons concernés ont expiré d'eux-mêmes.
        """
        if self._redis is None:  # pragma: no cover - hors requête HTTP
            return
        await self._redis.set(
            f"jwt:revoked_before:{scope}",
            str(utcnow().timestamp()),
            ex=self._settings.access_token_ttl_seconds + 60,
        )

    # ─────────────────────────────────────────────────────────────────────
    async def _issue_session(self, user: User, device: DeviceInfo) -> AuthTokens:
        device_row = await self._upsert_device(user.id, device)
        family_id = uuid.uuid4()
        now = utcnow()

        refresh = self._tokens.create_refresh_token(
            subject=user.id,
            device_id=device_row.id,
            family_id=family_id,
            is_admin=user.is_admin,
        )
        self._session.add(
            RefreshToken(
                user_id=user.id,
                device_id=device_row.id,
                token_hash=hash_refresh_token(refresh.token),
                family_id=family_id,
                jti=refresh.jti,
                expires_at=now + timedelta(seconds=self._settings.refresh_token_ttl_seconds),
                user_agent=device.user_agent,
                ip_address=device.ip_address,
            )
        )
        access = self._tokens.create_access_token(
            subject=user.id, device_id=device_row.id, is_admin=user.is_admin
        )
        return AuthTokens(
            access_token=access.token,
            refresh_token=refresh.token,
            expires_in=access.expires_in,
            device_id=device_row.id,
        )

    async def _upsert_device(self, user_id: uuid.UUID, device: DeviceInfo) -> UserDevice:
        """Retrouve l'appareil par son ``install_id``, ou l'enregistre.

        Réinstaller l'application génère un nouvel ``install_id`` et donc un
        nouvel appareil ; c'est voulu, l'ancien conserve son historique de
        synchronisation.
        """
        table = UserDevice.__table__
        now = utcnow()
        stmt = (
            pg_insert(UserDevice)
            .values(
                user_id=user_id,
                install_id=device.install_id,
                platform=device.platform,
                model_name=device.model_name,
                app_version=device.app_version,
                last_seen_at=now,
            )
            .on_conflict_do_update(
                index_elements=[table.c.user_id, table.c.install_id],
                set_={
                    "last_seen_at": now,
                    "app_version": device.app_version,
                    "platform": device.platform,
                    "is_revoked": False,
                },
            )
            .returning(table.c.id)
        )
        device_id = (await self._session.execute(stmt)).scalar_one()
        row = await self._session.get(UserDevice, device_id)
        assert row is not None
        return row

    async def _revoke_family(
        self, family_id: uuid.UUID, user_id: uuid.UUID, *, reason: str
    ) -> None:
        await self._session.execute(
            update(RefreshToken)
            .where(
                and_(
                    RefreshToken.family_id == family_id,
                    RefreshToken.revoked_at.is_(None),
                )
            )
            .values(revoked_at=utcnow(), revoked_reason=reason)
        )
        self._session.add(
            RevokedTokenFamily(
                family_id=family_id,
                user_id=user_id,
                reason=reason,
                detected_reuse=(reason == "reuse_detected"),
            )
        )
