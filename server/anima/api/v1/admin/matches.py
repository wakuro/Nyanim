"""Panel d'administration : file « à vérifier ».

Chaque entrée est un titre que le rapprochement automatique n'a pas su
trancher. On affiche le titre brut, ce qui en a été déduit, et jusqu'à cinq
propositions classées. Un clic suffit : l'alias créé est définitif, le même
titre ne reviendra plus jamais dans la file.
"""

from __future__ import annotations

import uuid
from typing import Annotated

from fastapi import APIRouter, Query, Response, status

from anima.api.deps import AdminUser, SessionDep, SettingsDep
from anima.schemas.ingestion import PendingMatchOut, ResolveMatchRequest
from anima.services.feed_service import FeedService

router = APIRouter(prefix="/matches", tags=["admin"])


@router.get("", response_model=list[PendingMatchOut])
async def list_pending(
    admin: AdminUser,
    session: SessionDep,
    settings: SettingsDep,
    limit: Annotated[int, Query(ge=1, le=200)] = 50,
) -> list[PendingMatchOut]:
    """Les titres en attente, les plus bloquants d'abord.

    Le tri par ``occurrences`` n'est pas cosmétique : résoudre un titre vu
    quarante fois débloque quarante releases d'un coup, alors qu'un titre vu
    une fois n'en débloque qu'une.
    """
    _ = admin
    rows = await FeedService(session, settings).list_pending(limit=limit)
    return [PendingMatchOut.model_validate(r) for r in rows]


@router.post("/{pending_id}/resolve", status_code=status.HTTP_204_NO_CONTENT)
async def resolve_pending(
    pending_id: uuid.UUID,
    payload: ResolveMatchRequest,
    admin: AdminUser,
    session: SessionDep,
    settings: SettingsDep,
) -> Response:
    """Rattache le titre à une œuvre, l'importe depuis TMDB, ou l'ignore."""
    await FeedService(session, settings).resolve_pending(pending_id, payload, resolved_by=admin.id)
    return Response(status_code=status.HTTP_204_NO_CONTENT)
