"""Paramètres du compte, dont la section avancée (flux personnels)."""

from __future__ import annotations

import uuid
from typing import Annotated

from fastapi import APIRouter, Body, Response, status

from anima.api.deps import CurrentUser, PreferencesDep, SessionDep, SettingsDep
from anima.db.types import FeedScope
from anima.schemas.ingestion import (
    FeedCreate,
    FeedOut,
    FeedPreviewRequest,
    FeedPreviewResponse,
    FeedUpdate,
    PreferencesOut,
    PreferencesUpdate,
)
from anima.services.feed_service import FeedService

router = APIRouter(prefix="/settings", tags=["settings"])

DEFAULT_PREFERENCES = {
    "preferred_langs": ["vostfr", "vf"],
    "preferred_resolutions": ["1080p", "720p"],
    "preferred_codecs": ["h264", "h265", "av1"],
    "max_file_size_mb": None,
    "min_seeders": 5,
    "data_saver": False,
    "prefer_multi_audio": True,
}


# ── Préférences de lecture ─────────────────────────────────────────────────
@router.get("/preferences", response_model=PreferencesOut)
async def get_preferences(prefs: PreferencesDep) -> PreferencesOut:
    return PreferencesOut.model_validate(prefs)


@router.patch("/preferences", response_model=PreferencesOut)
async def update_preferences(
    payload: PreferencesUpdate, prefs: PreferencesDep, session: SessionDep
) -> PreferencesOut:
    for key, value in payload.model_dump(exclude_unset=True).items():
        if value is not None:
            setattr(prefs, key, value)
    await session.commit()
    return PreferencesOut.model_validate(prefs)


@router.post("/preferences/reset", response_model=PreferencesOut)
async def reset_preferences(prefs: PreferencesDep, session: SessionDep) -> PreferencesOut:
    """Retour aux réglages d'origine.

    Toujours accessible depuis la section avancée : c'est ce qui permet d'y
    proposer des réglages fins sans risque, puisqu'une mauvaise manipulation
    se répare en un clic.
    """
    for key, value in DEFAULT_PREFERENCES.items():
        setattr(prefs, key, value)
    await session.commit()
    return PreferencesOut.model_validate(prefs)


# ── Flux personnels (section avancée) ──────────────────────────────────────
@router.get("/feeds", response_model=list[FeedOut])
async def list_my_feeds(
    user: CurrentUser, session: SessionDep, settings: SettingsDep
) -> list[FeedOut]:
    return await FeedService(session, settings).list_feeds(scope=FeedScope.USER, owner_id=user.id)


@router.post("/feeds", response_model=FeedOut, status_code=status.HTTP_201_CREATED)
async def add_my_feed(
    payload: FeedCreate,
    user: CurrentUser,
    session: SessionDep,
    settings: SettingsDep,
) -> FeedOut:
    """Ajoute un flux personnel.

    Mêmes garde-fous que côté administration — validation d'URL, allowlist de
    domaines, quota par compte, protection SSRF. Les releases qui en découlent
    sont marquées ``OWNER_ONLY`` : elles n'apparaissent que pour ce compte et
    ne polluent jamais le catalogue public.
    """
    return await FeedService(session, settings).create_feed(
        payload, scope=FeedScope.USER, owner_id=user.id
    )


@router.post("/feeds/preview", response_model=FeedPreviewResponse)
async def preview_my_feed(
    payload: FeedPreviewRequest,
    user: CurrentUser,
    session: SessionDep,
    settings: SettingsDep,
) -> FeedPreviewResponse:
    """Teste un flux avant de l'enregistrer — rien n'est écrit en base."""
    _ = user
    return await FeedService(session, settings).preview(str(payload.url), limit=payload.limit)


@router.patch("/feeds/{feed_id}", response_model=FeedOut)
async def update_my_feed(
    feed_id: uuid.UUID,
    payload: Annotated[FeedUpdate, Body()],
    user: CurrentUser,
    session: SessionDep,
    settings: SettingsDep,
) -> FeedOut:
    return await FeedService(session, settings).update_feed(feed_id, payload, owner_id=user.id)


@router.delete("/feeds/{feed_id}", status_code=status.HTTP_204_NO_CONTENT)
async def delete_my_feed(
    feed_id: uuid.UUID,
    user: CurrentUser,
    session: SessionDep,
    settings: SettingsDep,
) -> Response:
    await FeedService(session, settings).delete_feed(feed_id, owner_id=user.id)
    return Response(status_code=status.HTTP_204_NO_CONTENT)
