"""Page d'accueil et recommandations."""

from __future__ import annotations

import uuid

from fastapi import APIRouter, Response

from anima.api.deps import (
    CacheDep,
    CurrentUser,
    OptionalUser,
    RateLimitDep,
    SessionDep,
    SettingsDep,
)
from anima.core.exceptions import PermissionDeniedError
from anima.schemas.catalog import HomeResponse, RecommendationsResponse, SimulcastResponse
from anima.services import override_service
from anima.services.home_service import HomeService
from anima.services.reco_service import RecommendationService
from anima.services.simulcast_service import SimulcastService

router = APIRouter(tags=["home"])


@router.get("/home", response_model=HomeResponse)
async def get_home(
    session: SessionDep,
    cache: CacheDep,
    settings: SettingsDep,
    response: Response,
    user: OptionalUser = None,
) -> HomeResponse:
    """Tout ce qu'il faut pour la page d'accueil, en un seul appel.

    Pour un visiteur anonyme, la charge utile est **identique pour tous** :
    une seule entrée Redis (TTL 1 h) sert tout ce trafic, et l'en-tête
    ``Cache-Control`` publique permet en plus une mise en cache par un CDN ou
    un reverse proxy.

    Pour un compte connecté, les sections communes conservent leur ordre et
    peuvent être précédées d'une section « Pour vous ». La réponse personnelle
    ne passe jamais dans le cache partagé.
    """
    service = HomeService(session, cache, settings)
    response.headers["Vary"] = "Authorization"
    if user is None:
        payload = await service.get_home()
        response.headers["Cache-Control"] = (
            f"public, max-age=300, stale-while-revalidate={settings.cache_home_ttl_seconds}"
        )
        return payload

    payload = await service.personalized(user.id)
    # Les corrections se posent après le cache, jamais dedans : une entrée
    # Redis porte les œuvres, pas le compte qui les regarde. Les y écrire
    # ferait voir à chacun les affiches choisies par le précédent.
    await override_service.decorate(
        session, user.id, [item for section in payload.sections for item in section.items]
    )
    response.headers["Cache-Control"] = "private, max-age=60"
    return payload


@router.get("/simulcast", response_model=SimulcastResponse)
async def get_simulcast(
    session: SessionDep,
    cache: CacheDep,
    settings: SettingsDep,
    response: Response,
    user: OptionalUser = None,
    compact: bool = False,
) -> SimulcastResponse:
    """Planning des œuvres en diffusion, triées par prochaine sortie.

    Le planning est partagé ; les corrections du compte s'appliquent après
    le cache, à l'instar de l'accueil. Avec ``compact``, les cartes sont
    envoyées uniquement dans ``schedule``, sans copie dans ``items``.
    """
    payload = await SimulcastService(session, cache, settings).get_simulcast()
    if compact:
        payload.items = []
    response.headers["Vary"] = "Authorization"
    if user is not None:
        cards = [*payload.items, *(entry.anime for entry in payload.schedule)]
        await override_service.decorate(session, user.id, cards)
        response.headers["Cache-Control"] = "private, max-age=60"
        return payload
    response.headers["Cache-Control"] = (
        f"public, max-age=60, stale-while-revalidate={settings.cache_simulcast_ttl_seconds}"
    )
    return payload


@router.get("/user/{user_id}/recommendations", response_model=RecommendationsResponse)
async def get_recommendations(
    user_id: uuid.UUID,
    user: CurrentUser,
    session: SessionDep,
    cache: CacheDep,
    settings: SettingsDep,
    limiter: RateLimitDep,
    response: Response,
) -> RecommendationsResponse:
    if user_id != user.id and not user.is_admin:
        # Contrôle explicite : l'identifiant est dans l'URL, il serait sinon
        # trivial de lire les recommandations — donc l'historique implicite —
        # de n'importe quel autre compte.
        raise PermissionDeniedError("Vous ne pouvez consulter que vos recommandations.")

    await limiter.enforce(
        f"reco:{user.id}", limit=settings.ratelimit_user_per_minute, window_seconds=60
    )
    payload = await RecommendationService(session, cache, settings).for_user(user_id)
    # Réponse personnalisée : jamais de cache partagé en amont.
    response.headers["Cache-Control"] = "private, max-age=60"
    return payload
