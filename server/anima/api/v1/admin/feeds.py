"""Panel d'administration : gestion des flux.

Conçu pour être utilisable par quelqu'un qui n'a jamais ouvert une base de
données. Aucune requête SQL, aucun identifiant technique à saisir : on colle
une adresse, on clique sur « Tester », on regarde le tableau, on enregistre.
"""

from __future__ import annotations

import uuid
from typing import Annotated

from fastapi import APIRouter, Query, Response, status

from anima.api.deps import AdminUser, ArqDep, SessionDep, SettingsDep
from anima.core.exceptions import ServiceUnavailableError, ValidationError
from anima.db.types import FeedKind, FeedScope
from anima.schemas.ingestion import (
    BackfillAccepted,
    FeedCreate,
    FeedOut,
    FeedPreviewRequest,
    FeedPreviewResponse,
    FeedUpdate,
)
from anima.services.feed_service import FeedService

router = APIRouter(prefix="/feeds", tags=["admin"])


@router.get("", response_model=list[FeedOut])
async def list_feeds(admin: AdminUser, session: SessionDep, settings: SettingsDep) -> list[FeedOut]:
    """Liste les flux globaux, avec un voyant d'état en langage clair."""
    _ = admin
    return await FeedService(session, settings).list_feeds(scope=FeedScope.GLOBAL)


@router.post("/preview", response_model=FeedPreviewResponse)
async def preview_feed(
    payload: FeedPreviewRequest,
    admin: AdminUser,
    session: SessionDep,
    settings: SettingsDep,
) -> FeedPreviewResponse:
    """« Tester » — montre ce que le flux produirait, sans rien enregistrer.

    C'est la pièce maîtresse de l'ergonomie du panel : on voit d'avance,
    ligne par ligne, quelle œuvre / saison / épisode / langue / qualité
    seront déduites, plus une phrase de synthèse (« 10 éléments lus, 4 œuvres
    reconnues, 1 à vérifier »). Aucune surprise après l'enregistrement.
    """
    _ = admin
    return await FeedService(session, settings).preview(str(payload.url), limit=payload.limit)


@router.post("", response_model=FeedOut, status_code=status.HTTP_201_CREATED)
async def create_feed(
    payload: FeedCreate,
    admin: AdminUser,
    session: SessionDep,
    settings: SettingsDep,
) -> FeedOut:
    _ = admin
    return await FeedService(session, settings).create_feed(payload, scope=FeedScope.GLOBAL)


@router.patch("/{feed_id}", response_model=FeedOut)
async def update_feed(
    feed_id: uuid.UUID,
    payload: FeedUpdate,
    admin: AdminUser,
    session: SessionDep,
    settings: SettingsDep,
) -> FeedOut:
    """Renommer, activer/désactiver, réordonner, changer l'adresse."""
    _ = admin
    return await FeedService(session, settings).update_feed(feed_id, payload)


@router.post("/{feed_id}/collect", response_model=FeedOut)
async def collect_now(
    feed_id: uuid.UUID,
    admin: AdminUser,
    session: SessionDep,
    settings: SettingsDep,
) -> FeedOut:
    """Force une collecte immédiate, sans attendre le prochain cycle."""
    _ = admin
    return await FeedService(session, settings).collect_now(feed_id)


@router.post(
    "/{feed_id}/backfill",
    response_model=BackfillAccepted,
    status_code=status.HTTP_202_ACCEPTED,
)
async def backfill_now(
    feed_id: uuid.UUID,
    admin: AdminUser,
    session: SessionDep,
    settings: SettingsDep,
    arq: ArqDep,
    max_pages: Annotated[int | None, Query(ge=1, le=200)] = None,
) -> BackfillAccepted:
    """« Tout récupérer » — remonte l'intégralité du catalogue du flux.

    Le mode « dernières publications » plafonne à 75 entrées : c'est une
    limite du flux RSS lui-même, qui accepte un numéro de page puis l'ignore.
    Ce bouton lit les pages de listing, qui paginent réellement, et rapatrie
    l'historique complet.

    L'opération part en tâche de fond : plusieurs dizaines de requêtes
    espacées d'une seconde, cela dépasserait largement le délai d'une requête
    HTTP. Un second lancement ne recommence pas de zéro — les releases déjà
    connues servent de borne d'arrêt.
    """
    _ = admin
    service = FeedService(session, settings)
    feed = await service.get_feed(feed_id)

    if feed.kind is not FeedKind.NYAA_SCRAPE:
        raise ValidationError(
            "Ce flux est réglé sur « dernières publications », qui plafonne à "
            "75 entrées. Passez-le sur « catalogue complet » dans ses réglages "
            "pour pouvoir tout récupérer."
        )
    if arq is None:
        raise ServiceUnavailableError(
            "Le service de tâches de fond n'est pas disponible pour le moment. "
            "Réessayez dans quelques minutes."
        )

    job = await arq.enqueue_job("backfill_feed", feed.id, max_pages)
    return BackfillAccepted(
        feed_id=feed.id,
        job_id=job.job_id if job is not None else None,
        message=(
            "Récupération du catalogue lancée. Elle peut durer plusieurs "
            "minutes ; l'état du flux se mettra à jour tout seul."
        ),
    )


@router.delete("/{feed_id}", status_code=status.HTTP_204_NO_CONTENT)
async def delete_feed(
    feed_id: uuid.UUID,
    admin: AdminUser,
    session: SessionDep,
    settings: SettingsDep,
) -> Response:
    _ = admin
    await FeedService(session, settings).delete_feed(feed_id)
    return Response(status_code=status.HTTP_204_NO_CONTENT)
