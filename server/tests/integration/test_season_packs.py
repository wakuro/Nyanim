"""Packs de saison : une seule release, plusieurs épisodes du même catalogue."""

from __future__ import annotations

from datetime import timedelta
from typing import Any
from uuid import uuid4

import pytest
from sqlalchemy import select

from anima.core.clock import utcnow
from anima.core.exceptions import NoEpisodeSourcesError
from anima.db.types import FeedKind, ReleaseVisibility, TakedownStatus
from anima.ingestion.matcher import AnimeMatcher
from anima.ingestion.parser import default_parser
from anima.ingestion.pipeline import IngestionPipeline, IngestionReport
from anima.integrations.nyaa import FeedItem
from anima.integrations.nyaa_scrape import NyaaScrapeClient
from anima.models.catalog import Anime, AnimeAlias, AnimeSeason, Episode
from anima.models.ingestion import FeedSource
from anima.models.release import Release
from anima.models.user import User
from anima.services.catalog_service import CatalogService
from anima.workers.tasks import ingestion_tasks

pytestmark = pytest.mark.asyncio


def item(title: str, index: int) -> FeedItem:
    return FeedItem(
        title, f"{index:040x}", "magnet:", None, None, 100, 8, 0, 0, None, False, False, None
    )


@pytest.fixture
async def series(session: Any) -> tuple[Anime, FeedSource, list[Episode]]:
    anime = Anime(canonical_title="Les Dunes")
    feed = FeedSource(name="Nyaa", url="https://nyaa.si/", kind=FeedKind.NYAA_SCRAPE)
    session.add_all([anime, feed])
    await session.flush()
    episodes = [
        Episode(anime_id=anime.id, season_number=season, episode_number=number)
        for season, number in [(1, 1), (2, 1), (2, 2), (2, 3), (2, 4), (2, 5)]
    ]
    episodes[-1].air_date = utcnow().date() + timedelta(days=1)
    episodes[-2].absolute_number = 99
    session.add_all(
        [
            *episodes,
            AnimeAlias(anime_id=anime.id, raw_title="Les Dunes", normalized_title="dunes"),
            AnimeSeason(anime_id=anime.id, season_number=1, episode_count=12, absolute_offset=0),
            AnimeSeason(anime_id=anime.id, season_number=2, episode_count=5, absolute_offset=12),
        ]
    )
    await session.commit()
    return anime, feed, episodes


async def test_pack_replay_covers_only_its_season_and_reports_target_coordinates(
    session: Any, series: Any, settings: Any, preferences: Any
) -> None:
    anime, feed, episodes = series
    pipeline = IngestionPipeline(session, settings)
    report = IngestionReport(feed.id, feed.name)
    for _ in range(2):
        await pipeline._ingest_item(
            item("Les Dunes S02 MULTi 1080p", 1),
            feed,
            default_parser,
            AnimeMatcher(session, settings),
            report,
        )
    await session.commit()
    assert (report.items_new, report.items_duplicate) == (1, 1)
    release = (await session.scalars(select(Release))).one()
    assert release.episode_id == episodes[1].id
    catalogue = CatalogService(session)
    for compact in (True, False):
        detail = await catalogue.get_anime(
            anime.id, prefs=preferences, user_id=None, compact=compact
        )
        assert [(e.id, e.source_count) for e in detail.episodes] == [
            (e.id, int(e.season_number == 2)) for e in episodes[:-1]
        ]
    for episode, absolute in zip(episodes[1:5], [13, 14, 15, 99], strict=True):
        result = await catalogue.get_episode_sources(episode.id, prefs=preferences, user_id=None)
        assert (result.season_number, result.episode_number, result.absolute_number) == (
            2,
            episode.episode_number,
            absolute,
        )
        assert result.total_sources == 1
        assert result.default_source is not None
        assert result.default_source.id == release.id
    for episode in (episodes[0], episodes[-1]):
        with pytest.raises(NoEpisodeSourcesError):
            await catalogue.get_episode_sources(episode.id, prefs=preferences, user_id=None)
    assert not await ingestion_tasks._couverture_insuffisante(session, anime)


@pytest.mark.parametrize("marker", ["S02E02-E03", "S02 (02-03)", "EP14-EP15", "- 14-15"])
async def test_range_excludes_neighbours_and_other_seasons(
    marker: str, session: Any, series: Any, settings: Any
) -> None:
    anime, feed, episodes = series
    # L'alias a été appris pendant la première saison, avant ce lot en absolu.
    alias = (await session.scalars(select(AnimeAlias))).one()
    alias.season_number = 1
    await IngestionPipeline(session, settings)._ingest_item(
        item(f"Les Dunes {marker} VOSTFR", 1),
        feed,
        default_parser,
        AnimeMatcher(session, settings),
        IngestionReport(feed.id, feed.name),
    )
    await session.commit()
    release = (await session.scalars(select(Release))).one()
    assert release.episode_id == episodes[2].id
    detail = await CatalogService(session).get_anime(anime.id, prefs=None, user_id=None)
    assert [e.source_count for e in detail.episodes] == [0, 0, 1, 1, 0]


async def test_legacy_packs_apply_visibility_takedowns_and_future_filter_even_at_anchor(
    session: Any, series: Any, preferences: Any
) -> None:
    anime, _, episodes = series
    owner = User(email="owner@test.fr", email_normalized="owner@test.fr", password_hash="x")
    other = Anime(canonical_title="Autre")
    session.add_all([owner, other])
    await session.flush()
    foreign = Episode(anime_id=other.id, season_number=2, episode_number=1)
    session.add(foreign)
    await session.flush()
    for index, (anchor, marker) in enumerate(
        [
            (episodes[1], "S02 (02-03)"),
            (episodes[1], "S02"),
            (episodes[1], "S02E01 (Batch)"),
            (episodes[1], "S02 Part 1"),
            (foreign, "S02"),
            (episodes[-1], "S02E05-E06"),
        ]
    ):
        release = Release(
            episode_id=anchor.id,
            raw_title=f"Les Dunes {marker} MULTi",
            magnet_uri="magnet:",
            info_hash=f"{index:040x}",
        )
        if index == 0:
            release.visibility = ReleaseVisibility.OWNER_ONLY
            release.owner_user_id = owner.id
        if index == 1:
            release.takedown_status = TakedownStatus.REMOVED
        session.add(release)
    await session.commit()
    catalogue = CatalogService(session)
    for user_id in (None, uuid4(), owner.id):
        detail = await catalogue.get_anime(anime.id, prefs=preferences, user_id=user_id)
        assert [e.id for e in detail.episodes] == [e.id for e in episodes[:-1]]
        assert [e.source_count for e in detail.episodes[2:]] == (
            [1, 1, 0] if user_id == owner.id else [0, 0, 0]
        )
        assert detail.episodes[1].source_count == 2
    with pytest.raises(NoEpisodeSourcesError):
        await catalogue.get_episode_sources(episodes[-1].id, prefs=preferences, user_id=owner.id)


async def test_old_season_pack_misclassified_as_movie_and_episodes_added_later(
    session: Any, series: Any, preferences: Any
) -> None:
    anime, _, episodes = series
    anchor = Episode(anime_id=anime.id, season_number=0, episode_number=1)
    session.add(anchor)
    await session.flush()
    session.add(
        Release(
            episode_id=anchor.id,
            raw_title="Les Dunes (Season 2) [Batch] VOSTFR",
            info_hash="a" * 40,
            magnet_uri="magnet:",
            parsed={"is_movie": True},
        )
    )
    await session.commit()
    catalogue = CatalogService(session)
    result = await catalogue.get_episode_sources(episodes[2].id, prefs=preferences, user_id=None)
    assert result.total_sources == 1
    with pytest.raises(NoEpisodeSourcesError):
        await catalogue.get_episode_sources(anchor.id, prefs=preferences, user_id=None)
    episodes[-1].air_date = utcnow().date()
    await session.commit()
    detail = await catalogue.get_anime(anime.id, prefs=None, user_id=None, compact=True)
    assert [ep.source_count for ep in detail.episodes] == [0, 0, 1, 1, 1, 1, 1]


@pytest.mark.parametrize("marker", ["S02", "S02E02-E03"])
async def test_hydration_finds_a_public_season_without_episode_in_query_and_reuses_it(
    marker: str,
    session: Any,
    session_factory: Any,
    engine: Any,
    settings: Any,
    series: Any,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    _, _, episodes = series
    alias = (await session.scalars(select(AnimeAlias))).one()
    alias.season_number = 1
    await session.commit()
    calls = []

    async def factory() -> tuple[Any, Any]:
        return session_factory, engine

    async def search(client: Any, query: str, **kwargs: Any) -> list[FeedItem]:
        calls.append(query)
        if query != "Les Dunes S02" or kwargs["user"] is not None:
            return []
        return [
            item("Les Dunes S01 MULTi VOSTFR", 1),
            item("Les Dunes S02E03-E04 MULTi VOSTFR", 2),
            item("Autre S02 MULTi VOSTFR", 3),
            item("Les Dunes S02E02 [Batch] VOSTFR", 4),
            item("Les Dunes S02 VOSTA", 5),
            item(f"Les Dunes {marker} MULTi", 7),
            item(f"Les Dunes {marker} MULTi VOSTFR", 6),
        ]

    settings.scrape_request_delay_seconds = 0
    monkeypatch.setattr(ingestion_tasks, "_session_factory", factory)
    monkeypatch.setattr(ingestion_tasks, "get_settings", lambda: settings)
    monkeypatch.setattr(NyaaScrapeClient, "search", search)
    assert await ingestion_tasks.hydrate_episode_sources({}, episodes[2].id) == 1
    assert (await session.scalars(select(Release.info_hash))).one() == f"{6:040x}"
    calls.clear()
    assert await ingestion_tasks.hydrate_episode_sources({}, episodes[3].id) == 0
    assert not calls
