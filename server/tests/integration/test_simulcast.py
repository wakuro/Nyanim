"""Planning de simulcast — ``GET /api/simulcast``, contre un vrai Postgres.

Ce que ces tests prouvent
--------------------------
Que le tri, le filtrage (``RELEASING`` + date connue) et le cache versionné
se comportent correctement, et que le job de resynchronisation (
:func:`anima.workers.tasks.ingestion_tasks.resync_releasing_anime`) rafraîchit
bien ``next_airing_at`` sans jamais recréer l'œuvre ni écraser ses champs
descriptifs.
"""

from __future__ import annotations

import uuid
from datetime import UTC, datetime, timedelta
from typing import Any

import pytest

from anima.db.types import AnimeKind, AnimeStatus
from anima.ingestion.matcher import AnimeMatcher
from anima.integrations.tmdb import TmdbMedia
from anima.models.catalog import Anime
from anima.services.cache import CacheService
from anima.services.simulcast_service import SimulcastService

pytestmark = pytest.mark.asyncio


class _StubTmdb:
    def __init__(self, by_id: dict[int, TmdbMedia]) -> None:
        self._by_id = by_id

    async def get_by_id(self, tmdb_id: int) -> TmdbMedia | None:
        return self._by_id.get(tmdb_id)

    async def search(self, term: str, *, per_page: int = 5) -> list[TmdbMedia]:
        return []


async def _seed(
    session: Any,
    *,
    tmdb_id: int,
    title: str,
    status: AnimeStatus,
    next_airing_at: datetime | None,
) -> uuid.UUID:
    anime = Anime(
        tmdb_id=tmdb_id,
        canonical_title=title,
        search_text=title,
        kind=AnimeKind.TV,
        status=status,
        next_airing_at=next_airing_at,
        next_airing_episode=12 if next_airing_at else None,
    )
    session.add(anime)
    await session.flush()
    await session.commit()
    return anime.id


# ── Tri et filtrage ──────────────────────────────────────────────────────
async def test_le_planning_est_trie_par_prochaine_diffusion(
    session: Any, settings: Any, redis: Any
) -> None:
    now = datetime.now(UTC)
    late_id = await _seed(
        session,
        tmdb_id=1,
        title="Diffuse dans 3 jours",
        status=AnimeStatus.RELEASING,
        next_airing_at=now + timedelta(days=3),
    )
    soon_id = await _seed(
        session,
        tmdb_id=2,
        title="Diffuse demain",
        status=AnimeStatus.RELEASING,
        next_airing_at=now + timedelta(days=1),
    )
    await _seed(
        session,
        tmdb_id=3,
        title="Terminée",
        status=AnimeStatus.FINISHED,
        next_airing_at=None,
    )
    await _seed(
        session,
        tmdb_id=4,
        title="En diffusion mais date inconnue",
        status=AnimeStatus.RELEASING,
        next_airing_at=None,
    )

    cache = CacheService(redis, settings)
    response = await SimulcastService(session, cache, settings).get_simulcast()

    assert [item.id for item in response.items] == [soon_id, late_id]
    assert response.items[0].next_airing_episode == 12


async def test_le_cache_sert_la_meme_reponse_au_second_appel(
    session: Any, settings: Any, redis: Any
) -> None:
    await _seed(
        session,
        tmdb_id=10,
        title="Une œuvre",
        status=AnimeStatus.RELEASING,
        next_airing_at=datetime.now(UTC) + timedelta(hours=2),
    )
    cache = CacheService(redis, settings)
    service = SimulcastService(session, cache, settings)

    first = await service.get_simulcast()
    # Une seconde entrée ajoutée après coup ne doit pas apparaître : la
    # réponse vient du cache, pas d'une nouvelle requête.
    await _seed(
        session,
        tmdb_id=11,
        title="Ajoutée après coup",
        status=AnimeStatus.RELEASING,
        next_airing_at=datetime.now(UTC) + timedelta(hours=1),
    )
    second = await service.get_simulcast()

    assert len(first.items) == len(second.items) == 1


# ── Le job de resynchronisation ─────────────────────────────────────────
async def test_resync_rafraichit_la_date_sans_toucher_au_titre(session: Any, settings: Any) -> None:
    old_date = datetime(2020, 1, 1, tzinfo=UTC)
    anime_id = await _seed(
        session,
        tmdb_id=42,
        title="Titre original",
        status=AnimeStatus.RELEASING,
        next_airing_at=old_date,
    )

    fresh_date = datetime.now(UTC) + timedelta(days=5)
    fresh_media = TmdbMedia(
        tmdb_id=42,
        media_type="tv",
        mal_id=None,
        title_romaji="Un tout autre titre",
        title_english=None,
        title_native=None,
        format="TV",
        status="RELEASING",
        next_airing_at=fresh_date,
        next_airing_episode=8,
    )

    matcher = AnimeMatcher(session, settings, _StubTmdb({42: fresh_media}))  # type: ignore[arg-type]
    anime = await session.get(Anime, anime_id)
    assert anime is not None

    await matcher.refresh_airing(anime, fresh_media)
    await session.commit()

    refreshed = await session.get(Anime, anime_id)
    assert refreshed is not None
    assert refreshed.next_airing_at == fresh_date
    assert refreshed.next_airing_episode == 8
    assert refreshed.status is AnimeStatus.RELEASING
    # Le titre — champ descriptif, potentiellement corrigé à la main depuis
    # le panel — ne doit jamais être réécrit par ce rafraîchissement.
    assert refreshed.canonical_title == "Titre original"
    assert refreshed.metadata_synced_at is not None


async def test_une_oeuvre_qui_se_termine_sort_du_planning(
    session: Any, settings: Any, redis: Any
) -> None:
    anime_id = await _seed(
        session,
        tmdb_id=99,
        title="Bientôt terminée",
        status=AnimeStatus.RELEASING,
        next_airing_at=datetime.now(UTC) + timedelta(hours=1),
    )
    cache = CacheService(redis, settings)
    service = SimulcastService(session, cache, settings)
    assert len((await service.get_simulcast()).items) == 1

    media = TmdbMedia(
        tmdb_id=99,
        media_type="tv",
        mal_id=None,
        title_romaji="Bientôt terminée",
        title_english=None,
        title_native=None,
        format="TV",
        status="FINISHED",
        next_airing_at=None,
        next_airing_episode=None,
    )
    matcher = AnimeMatcher(session, settings, _StubTmdb({99: media}))  # type: ignore[arg-type]
    anime = await session.get(Anime, anime_id)
    assert anime is not None
    await matcher.refresh_airing(anime, media)
    await session.commit()
    await cache.bump_namespace("simulcast")

    assert len((await service.get_simulcast()).items) == 0
