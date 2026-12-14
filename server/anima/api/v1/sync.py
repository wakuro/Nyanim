"""Routes du moteur de synchronisation."""

from __future__ import annotations

from typing import Annotated

from fastapi import APIRouter, Depends, Query, Request

from anima.api.deps import CurrentUser, RateLimitDep, SettingsDep, get_sync_service
from anima.core.exceptions import ValidationError
from anima.schemas.sync import SyncDeltaResponse, SyncStateRequest, SyncStateResponse
from anima.services.sync_service import SyncService

router = APIRouter(prefix="/sync", tags=["sync"])

SyncDep = Annotated[SyncService, Depends(get_sync_service)]


@router.post("/state", response_model=SyncStateResponse)
async def push_state(
    payload: SyncStateRequest,
    user: CurrentUser,
    service: SyncDep,
    limiter: RateLimitDep,
    settings: SettingsDep,
    request: Request,
) -> SyncStateResponse:
    """Pousse les états locaux modifiés et récupère ceux des autres appareils.

    Un seul aller-retour suffit à réconcilier : le client envoie ce qu'il a
    changé, reçoit les conflits **accompagnés de la valeur serveur à
    appliquer**, et le delta écrit par ses autres appareils. Sans la valeur
    serveur dans la réponse, chaque conflit imposerait une requête
    supplémentaire — coûteux sur un réseau mobile instable.
    """
    await limiter.enforce(
        f"sync:{user.id}", limit=settings.ratelimit_sync_per_minute, window_seconds=60
    )
    if payload.device_id != getattr(request.state, "device_id", None):
        raise ValidationError("L'appareil du lot ne correspond pas à la session.")
    return await service.apply_batch(user_id=user.id, payload=payload)


@router.get("/delta", response_model=SyncDeltaResponse)
async def pull_delta(
    user: CurrentUser,
    service: SyncDep,
    since: Annotated[int | None, Query(ge=0, description="Curseur `next_sync_token`.")] = None,
) -> SyncDeltaResponse:
    """Rattrapage seul, sans rien pousser.

    Utilisé au réveil de l'application et à chaque reconnexion du WebSocket :
    c'est ce pull qui **garantit** la cohérence, le temps réel ne fait que
    l'accélérer.
    """
    return await service.fetch_delta(user_id=user.id, since_revision=since)
