"""Synchronisation du compte, indépendante du catalogue et de la lecture."""

from typing import Annotated

from fastapi import APIRouter, Query, Request

from anima.api.deps import CurrentUser, RateLimitDep, SessionDep, SettingsDep
from anima.core.exceptions import ValidationError
from anima.schemas.portable_sync import (
    PortableDeltaResponse,
    PortableStateRequest,
    PortableStateResponse,
)
from anima.services.portable_sync import PortableSyncService

router = APIRouter(prefix="/sync/v2", tags=["sync-v2"])


@router.post("/state")
async def push_portable_state(
    payload: PortableStateRequest,
    user: CurrentUser,
    session: SessionDep,
    settings: SettingsDep,
    limiter: RateLimitDep,
    request: Request,
) -> PortableStateResponse:
    await limiter.enforce(
        f"sync:{user.id}", limit=settings.ratelimit_sync_per_minute, window_seconds=60
    )
    if payload.device_id != getattr(request.state, "device_id", None):
        raise ValidationError("L'appareil du lot ne correspond pas à la session.")
    return await PortableSyncService(session, settings).apply_batch(user.id, payload)


@router.get("/delta")
async def pull_portable_delta(
    user: CurrentUser,
    session: SessionDep,
    settings: SettingsDep,
    since: Annotated[int | None, Query(ge=0, description="Curseur V2 `next_sync_token`.")] = None,
) -> PortableDeltaResponse:
    return await PortableSyncService(session, settings).fetch_delta(user.id, since)
