"""Une ligne orpheline ne doit pas bloquer les treize autres.

Un appareil garde en local des progressions bien après que le catalogue a
changé d'avis : une fiche fusionnée, un épisode fantôme supprimé, une œuvre
retirée parce qu'elle n'en était pas une. La ligne, elle, survit dans
l'outbox.

Sans filtre, une seule d'entre elles faisait échouer **tout le lot** sur une
violation de clé étrangère — et comme le client renvoie le même lot tant
qu'il n'est pas accepté, la synchronisation s'arrêtait définitivement.
"""

from __future__ import annotations

import asyncio
import uuid
from datetime import UTC, datetime
from typing import Any

from anima.core.config import Settings
from anima.db.types import WatchStatus
from anima.schemas.sync import (
    AnimeStateIn,
    EpisodeProgressIn,
    SyncStateRequest,
)
from anima.services.sync_service import SyncService

VIVANT_ANIME = uuid.uuid4()
VIVANT_EPISODE = uuid.uuid4()
DISPARU = uuid.uuid4()


class _SessionSonde:
    """Ne connaît qu'une œuvre et qu'un épisode ; le reste a disparu."""

    async def execute(self, stmt: Any) -> Any:
        texte = str(stmt)
        connus = [VIVANT_ANIME] if "animes.id" in texte else [VIVANT_EPISODE]

        class Resultat:
            def scalars(self) -> list[uuid.UUID]:
                return connus

        return Resultat()


def _reglages() -> Settings:
    return Settings(
        database_url="postgresql+asyncpg://x/y",
        database_direct_url="postgresql+asyncpg://x/y",
        redis_url="redis://x",
    )


def _service() -> SyncService:
    service = SyncService.__new__(SyncService)
    service._session = _SessionSonde()  # type: ignore[attr-defined]
    service._settings = _reglages()  # type: ignore[attr-defined]
    return service


def _requete(**kwargs: Any) -> SyncStateRequest:
    return SyncStateRequest(
        device_id=uuid.uuid4(),
        client_request_id="lot-de-mesure-1",
        client_time=datetime.now(UTC),
        **kwargs,
    )


def test_ce_qui_designe_une_oeuvre_disparue_est_ecarte() -> None:
    payload = _requete(
        anime_states=[
            AnimeStateIn(
                anime_id=VIVANT_ANIME,
                status=WatchStatus.WATCHING,
                updated_at=datetime.now(UTC),
            ),
            AnimeStateIn(
                anime_id=DISPARU,
                status=WatchStatus.WATCHING,
                updated_at=datetime.now(UTC),
            ),
        ]
    )

    propre = asyncio.run(_service()._sans_orphelins(payload))

    assert [i.anime_id for i in propre.anime_states] == [VIVANT_ANIME]


def test_une_progression_orpheline_ne_emporte_pas_les_valides() -> None:
    """C'est exactement le cas qui bloquait quatorze modifications."""
    payload = _requete(
        episode_progress=[
            EpisodeProgressIn(
                episode_id=VIVANT_EPISODE,
                anime_id=VIVANT_ANIME,
                progress_seconds=120,
                updated_at=datetime.now(UTC),
            ),
            EpisodeProgressIn(
                episode_id=DISPARU,
                anime_id=VIVANT_ANIME,
                progress_seconds=42,
                updated_at=datetime.now(UTC),
            ),
        ]
    )

    propre = asyncio.run(_service()._sans_orphelins(payload))

    assert len(propre.episode_progress) == 1
    assert propre.episode_progress[0].episode_id == VIVANT_EPISODE


def test_un_lot_entierement_valide_traverse_sans_etre_recopie() -> None:
    """Le cas courant ne doit rien payer : pas de copie, pas de journal."""
    payload = _requete(
        anime_states=[
            AnimeStateIn(
                anime_id=VIVANT_ANIME,
                status=WatchStatus.COMPLETED,
                updated_at=datetime.now(UTC),
            )
        ]
    )

    propre = asyncio.run(_service()._sans_orphelins(payload))

    assert propre is payload


def test_un_lot_vide_ne_declenche_aucune_requete() -> None:
    class _SessionMuette:
        async def execute(self, stmt: Any) -> Any:
            raise AssertionError("aucune requête ne doit partir pour un lot vide")

    service = SyncService.__new__(SyncService)
    service._session = _SessionMuette()  # type: ignore[attr-defined]
    service._settings = _reglages()  # type: ignore[attr-defined]

    payload = _requete()
    assert asyncio.run(service._sans_orphelins(payload)) is payload
