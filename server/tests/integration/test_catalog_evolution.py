from __future__ import annotations

from datetime import timedelta
from typing import Any
from uuid import uuid4

import pytest
from arq import Retry
from arq.connections import ArqRedis
from arq.jobs import Job
from arq.worker import Worker, func
from httpx import ASGITransport, AsyncClient
from sqlalchemy import select

from anima.core.clock import utcnow
from anima.core.exceptions import FeedFetchError
from anima.db.types import FeedKind, FeedScope, TasteSentiment
from anima.integrations.nyaa import FeedItem
from anima.main import create_app
from anima.models.catalog import Anime, AnimeAlias, AnimeSeason, Episode
from anima.models.ingestion import FeedSource
from anima.models.override import UserAnimeOverride
from anima.models.release import Release
from anima.models.taste import UserTasteAnime
from anima.models.user import User
from anima.services.cache import CacheService
from anima.services.home_service import HomeService, current_season
from anima.workers.tasks import ingestion_tasks

pytestmark = pytest.mark.asyncio


async def test_accueil_et_fiche_choisissent_le_meme_fond_sauf_correction(
    session: Any, session_factory: Any, redis: Any, token_service: Any
) -> None:
    user = User(email="uhd@example.com", email_normalized="uhd@example.com", password_hash="x")
    anime = Anime(
        canonical_title="La mer",
        average_score=9.1,
        synopsis_fr="Une île.",
        banner_image_url="https://image.tmdb.org/t/p/original/hd.jpg",
        extra={
            "images": [
                {"kind": "backdrop", "path": "/hd.jpg", "width": 1920, "height": 1080},
                {"kind": "backdrop", "path": "/uhd.jpg", "width": 3840, "height": 2160},
            ]
        },
    )
    session.add_all(
        [user, anime, *(Anime(canonical_title=str(i), average_score=5) for i in range(9))]
    )
    await session.flush()
    session.add_all(
        [
            Episode(anime_id=anime.id, season_number=1, episode_number=1, duration_seconds=1420),
            UserAnimeOverride(
                user_id=user.id,
                anime_id=anime.id,
                banner_image_url="/media/perso.jpg",
                episode_run_time=27,
                average_score=87,
            ),
        ]
    )
    await session.commit()
    app = create_app()
    app.state.session_factory = session_factory
    app.state.token_service = token_service
    app.state.redis = redis
    token = token_service.create_access_token(subject=user.id)
    async with AsyncClient(
        transport=ASGITransport(app=app), base_url="http://anima.test"
    ) as client:
        for personal in [False, True, False]:
            headers = {"Authorization": f"Bearer {token.token}"} if personal else {}
            home = (await client.get("/api/home", headers=headers)).json()
            card = home["sections"][0]["items"][0]
            detail = (
                await client.get(f"/api/anime/{anime.id}?compact=true", headers=headers)
            ).json()
            for item in (card, detail):
                assert item["banner_image_url"] == (
                    "/media/perso.jpg"
                    if personal
                    else "https://image.tmdb.org/t/p/original/uhd.jpg"
                )
                assert item["average_score"] == (8.7 if personal else 9.1)
                assert item["synopsis"] == "Une île."
            assert card["banner_uhd"] is (not personal)
            assert card["duration_minutes"] == (27 if personal else 24)


async def test_portable_key_resolves_movie_and_series_separately(
    session: Any, session_factory: Any, redis: Any, token_service: Any
) -> None:
    series = Anime(canonical_title="Series", search_text="series", kind="tv", tmdb_id=77)
    movie = Anime(canonical_title="Movie", search_text="movie", kind="movie", tmdb_id=77)
    session.add_all([series, movie])
    await session.commit()
    app = create_app()
    app.state.session_factory = session_factory
    app.state.token_service = token_service
    app.state.redis = redis
    async with AsyncClient(
        transport=ASGITransport(app=app), base_url="http://anima.test"
    ) as client:
        for kind, work in [("movie", movie), ("tv", series)]:
            response = await client.get(f"/api/anime/by-tmdb/{kind}/77")
            assert response.json()["id"] == str(work.id)
            assert response.json()["tmdb_id"] == 77
        assert (await client.get("/api/anime/by-tmdb/tv/78")).status_code == 404


async def test_catalogue_public_ne_degrade_pas_une_session_invalide_en_visiteur(
    session_factory: Any, redis: Any, token_service: Any
) -> None:
    app = create_app()
    app.state.session_factory = session_factory
    app.state.token_service = token_service
    app.state.redis = redis
    async with AsyncClient(
        transport=ASGITransport(app=app), base_url="http://anima.test"
    ) as client:
        url = "/api/anime?q=nana"
        assert (await client.get(url)).status_code == 200
        response = await client.get(url, headers={"Authorization": "Bearer invalide"})
        assert response.status_code == 401


async def test_catalog_cards_load_only_requested_titles_and_account_corrections(
    session: Any, session_factory: Any, redis: Any, token_service: Any
) -> None:
    user = User(email="cards@anima.test", email_normalized="cards@anima.test", password_hash="x")
    first = Anime(canonical_title="Le Phare")
    second = Anime(canonical_title="Le Refuge")
    session.add_all([user, first, second])
    await session.flush()
    session.add_all(
        [
            UserAnimeOverride(user_id=user.id, anime_id=first.id, title="Mon Phare"),
            Episode(anime_id=first.id, season_number=1, episode_number=1),
        ]
    )
    await session.commit()

    app = create_app()
    app.state.session_factory = session_factory
    app.state.token_service = token_service
    app.state.redis = redis
    token = token_service.create_access_token(subject=user.id)
    params = {"ids": [str(first.id), str(uuid4()), str(first.id)]}
    async with AsyncClient(
        transport=ASGITransport(app=app), base_url="http://anima.test"
    ) as client:
        assert (await client.get("/api/anime/cards", params=params)).status_code == 401
        response = await client.get(
            "/api/anime/cards", params=params, headers={"Authorization": f"Bearer {token.token}"}
        )
    assert response.status_code == 200
    assert response.headers["cache-control"] == "private, no-store"
    (card,) = response.json()
    assert (card["id"], card["canonical_title"]) == (str(first.id), "Mon Phare")
    assert "episodes" not in card


async def test_search_applies_only_the_active_accounts_corrections(
    session: Any, session_factory: Any, redis: Any, token_service: Any
) -> None:
    accounts = [
        User(email=email, email_normalized=email, password_hash="x")
        for email in ("alice@anima.test", "bob@anima.test")
    ]
    anime = Anime(
        canonical_title="Le Phare",
        search_text="Le Phare",
        season_year=2023,
        next_airing_at=utcnow() + timedelta(days=1),
    )
    session.add_all([*accounts, anime])
    await session.flush()
    correction = UserAnimeOverride(
        user_id=accounts[0].id,
        anime_id=anime.id,
        title="Mon Phare",
        season_year=2024,
        cover_image_url="/media/affiche-corrigee.jpg",
    )
    session.add(correction)
    await session.commit()

    app = create_app()
    app.state.session_factory = session_factory
    app.state.token_service = token_service
    app.state.redis = redis
    async with AsyncClient(
        transport=ASGITransport(app=app), base_url="http://anima.test"
    ) as client:
        for account, title, year, cover, restore in (
            (accounts[0], "Mon Phare", 2024, "/media/affiche-corrigee.jpg", False),
            (accounts[1], "Le Phare", 2023, None, False),
            (None, "Le Phare", 2023, None, False),
            (accounts[0], "Le Phare", 2023, None, True),
        ):
            headers = {}
            if account:
                token = token_service.create_access_token(subject=account.id)
                headers["Authorization"] = f"Bearer {token.token}"
            if restore:
                response = await client.delete(f"/api/anime/{anime.id}/override", headers=headers)
                assert response.status_code == 200
            response = await client.get("/api/search", params={"q": "Le Phare"}, headers=headers)
            assert response.status_code == 200
            hit = next(hit for hit in response.json() if hit["anime_id"] == str(anime.id))
            assert (hit["title"], hit["year"], hit["cover_image_url"]) == (title, year, cover)
            planning = await client.get("/api/simulcast", headers=headers)
            assert planning.status_code == 200
            assert planning.headers["vary"] == "Authorization"
            card = planning.json()["schedule"][0]["anime"]
            assert (card["canonical_title"], card["cover_image_url"]) == (title, cover)
            compact = await client.get("/api/simulcast?compact=true", headers=headers)
            assert compact.json()["schedule"] == planning.json()["schedule"]
            assert not compact.json()["items"]
            assert len(compact.content) < len(planning.content) * 0.75


async def test_taste_does_not_reorder_top_or_latest(
    session: Any, redis: Any, settings: Any, monkeypatch: pytest.MonkeyPatch
) -> None:
    async def no_trending(*args: Any, **kwargs: Any) -> list[Any]:
        return []

    monkeypatch.setattr("anima.integrations.anilist.AniListClient.trending", no_trending)
    year, season = current_season()
    user = User(email="taste@anima.test", email_normalized="taste@anima.test", password_hash="x")
    reference = Anime(canonical_title="Référence", studios=["Studio A"])
    highest = Anime(canonical_title="En tête", average_score=9, studios=["Studio B"])
    recommended = Anime(canonical_title="À suggérer", average_score=7, studios=["Studio A"])
    for anime in (highest, recommended):
        anime.season_year = year
        anime.season_name = season
        anime.banner_image_url = "/banner.jpg"
    session.add_all([user, reference, highest, recommended])
    await session.flush()
    session.add(
        UserTasteAnime(user_id=user.id, anime_id=reference.id, sentiment=TasteSentiment.LOVED)
    )
    for index, (anime, published) in enumerate(
        [(highest, utcnow()), (recommended, utcnow() - timedelta(days=1)), (reference, None)]
    ):
        episode = Episode(anime_id=anime.id, season_number=1, episode_number=1)
        session.add(episode)
        await session.flush()
        session.add(
            Release(
                episode_id=episode.id,
                raw_title=anime.canonical_title,
                magnet_uri="magnet:",
                info_hash=f"{index:040x}",
                published_at=published,
            )
        )
    await session.commit()

    service = HomeService(session, CacheService(redis, settings), settings)
    plain = await service.get_home()
    personalized = await service.personalized(user.id)
    sections = {section.key: [item.id for item in section.items] for section in plain.sections}
    assert sections["top_month"][:2] == [highest.id, recommended.id]
    assert sections["latest_episodes"] == [highest.id, recommended.id, reference.id]
    assert personalized.sections[1:] == plain.sections
    assert personalized.sections[0].key == "for_you"
    assert personalized.sections[0].items[0].id == recommended.id


async def test_episode_recovery_attaches_only_a_match_from_the_public_feed(
    session: Any,
    session_factory: Any,
    engine: Any,
    redis: Any,
    settings: Any,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    anime = Anime(
        canonical_title="Le Phare !",
        title_english="The Lighthouse",
        title_romaji="Le Phare",
    )
    feed = FeedSource(name="Nyaa", url="https://nyaa.si/", kind=FeedKind.NYAA_SCRAPE)
    session.add_all([anime, feed])
    await session.flush()
    episode = Episode(anime_id=anime.id, season_number=2, episode_number=1)
    session.add_all(
        [
            episode,
            AnimeAlias(anime_id=anime.id, raw_title="Le Phare", normalized_title="phare"),
            AnimeAlias(
                anime_id=anime.id,
                raw_title="Akari no Tou",
                normalized_title="akari no tou",
                season_number=2,
            ),
            AnimeSeason(anime_id=anime.id, season_number=1, episode_count=12, absolute_offset=0),
            AnimeSeason(anime_id=anime.id, season_number=2, episode_count=12, absolute_offset=12),
        ]
    )
    await session.commit()
    assert feed.scope is FeedScope.GLOBAL
    episode_id = episode.id
    feed_id = feed.id

    def item(title: str, index: int) -> FeedItem:
        return FeedItem(
            title, f"{index:040x}", "magnet:", None, None, 100, 5, 0, 0, None, False, False, None
        )

    async def search(
        client: Any, query: str, *, max_pages: int, category: str | None, user: str | None = None
    ) -> list[FeedItem]:
        assert category is None
        assert max_pages == 1
        if query != "Le Phare 13":
            if query == "Akari no Tou 01" and user is None:
                return [
                    item("Akari no Tou S02E01-E12 [VOSTFR]", 6),
                    item("Akari no Tou S02E01 [VOSTFR] (Batch)", 7),
                    item("Akari no Tou - 01 [VOSTFR] [2026-12-11]", 1),
                ]
            return []
        return [
            item("Le Phare - 14 (1080p) [VOSTFR]", 2),
            item("Autre Titre - 13 (1080p) [VOSTFR]", 3),
            item("Le Phare - 13 (1080p) [Tsundere-Raws]", 4),
        ]

    async def factory() -> tuple[Any, Any]:
        return session_factory, engine

    settings.scrape_request_delay_seconds = 0
    monkeypatch.setattr(ingestion_tasks, "get_settings", lambda: settings)
    monkeypatch.setattr(ingestion_tasks, "_session_factory", factory)

    async def throttled(client: Any, query: str, **kwargs: Any) -> list[FeedItem]:
        if query == "Le Phare S02E01":
            return [item("Autre Titre S02E01 [VOSTFR]", 5)]
        raise FeedFetchError("Limite atteinte", retry_after="90")

    monkeypatch.setattr(ingestion_tasks.NyaaScrapeClient, "search", throttled)
    with pytest.raises(Retry) as upstream_retry:
        await ingestion_tasks.hydrate_episode_sources({"redis": redis}, episode_id)
    assert upstream_retry.value.defer_score == 90_000
    with pytest.raises(Retry):
        await ingestion_tasks.hydrate_episode_sources({"redis": redis}, episode_id)
    assert (await session.scalars(select(Release))).first() is None
    await session.rollback()
    await redis.delete("hydrate:nyaa:backoff")

    monkeypatch.setattr(ingestion_tasks.NyaaScrapeClient, "search", search)
    assert await ingestion_tasks.hydrate_episode_sources({"redis": redis}, episode_id) == 1
    assert await ingestion_tasks.hydrate_episode_sources({"redis": redis}, episode_id) == 0
    release = (await session.scalars(select(Release))).one()
    assert (release.info_hash, release.feed_source_id) == (f"{1:040x}", feed_id)


async def test_episode_recovery_uses_the_verified_uploader_for_an_untagged_release(
    session: Any, session_factory: Any, engine: Any, settings: Any, monkeypatch: pytest.MonkeyPatch
) -> None:
    anime = Anime(canonical_title="Area 88")
    feed = FeedSource(name="Nyaa", url="https://nyaa.si/", kind=FeedKind.NYAA_SCRAPE)
    session.add_all([anime, feed])
    await session.flush()
    episode = Episode(anime_id=anime.id, season_number=1, episode_number=9)
    session.add_all(
        [
            episode,
            AnimeAlias(anime_id=anime.id, raw_title="Area 88", normalized_title="area 88"),
        ]
    )
    await session.commit()
    calls = []

    async def search(client: Any, query: str, *, max_pages: int, category: Any, user: Any = None):
        calls.append((query, user))
        assert max_pages == 1
        return [
            FeedItem(
                "Area 88 - 09 1080p",
                "1" * 40,
                "magnet:",
                None,
                None,
                100,
                5,
                0,
                0,
                None,
                False,
                False,
                None,
            )
        ]

    async def factory() -> tuple[Any, Any]:
        return session_factory, engine

    settings.scrape_request_delay_seconds = 0
    monkeypatch.setattr(ingestion_tasks, "get_settings", lambda: settings)
    monkeypatch.setattr(ingestion_tasks, "_session_factory", factory)
    monkeypatch.setattr(ingestion_tasks.NyaaScrapeClient, "search", search)
    assert await ingestion_tasks.hydrate_episode_sources({}, episode.id) == 1
    assert calls[-1] == ("Area 88", ingestion_tasks.HYDRATE_NYAA_USER)
    assert (await session.scalars(select(Release.episode_id))).one() == episode.id


async def test_sources_api_distinguishes_queued_search_from_completed_search(
    session: Any,
    session_factory: Any,
    redis: Any,
    token_service: Any,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    user = User(
        email="sources@anima.test", email_normalized="sources@anima.test", password_hash="x"
    )
    anime = Anime(canonical_title="Le Phare")
    session.add_all([user, anime])
    await session.flush()
    episode = Episode(anime_id=anime.id, season_number=1, episode_number=1)
    session.add(episode)
    await session.commit()

    app = create_app()
    app.state.session_factory = session_factory
    app.state.token_service = token_service
    app.state.redis = redis
    queue = ArqRedis(connection_pool=redis.connection_pool)
    app.state.arq_pool = queue
    token = token_service.create_access_token(subject=user.id)
    url = f"/api/episodes/{episode.id}/sources"
    async with AsyncClient(
        transport=ASGITransport(app=app),
        base_url="http://anima.test",
        headers={"Authorization": f"Bearer {token.token}"},
    ) as client:
        app.state.arq_pool = None
        offline = await client.get(url)
        assert (offline.status_code, offline.json()["code"]) == (
            503,
            "episode_source_search_unavailable",
        )
        app.state.arq_pool = queue
        # La route de lecture sélectionne une source déjà indexée.
        missing_stream = await client.get(f"/api/episodes/{episode.id}/stream")
        assert (missing_stream.status_code, missing_stream.json()["code"]) == (
            404,
            "no_episode_sources",
        )
        for _ in range(2):
            pending = await client.get(url)
            assert (pending.status_code, pending.json()["code"]) == (
                503,
                "episode_source_search_pending",
            )
            assert pending.headers["Retry-After"] == "4"

        async def hydrate_episode_sources(ctx: Any, episode_id: Any) -> int:
            return 0

        worker = Worker(
            [func(hydrate_episode_sources, name="hydrate_episode_sources")],
            redis_pool=queue,
            burst=True,
            handle_signals=False,
        )
        await worker.async_run()
        job = Job(f"episode-sources:{episode.id}", queue)
        result = await job.result_info()
        assert result is not None and result.success
        empty = await client.get(url)
        assert (empty.status_code, empty.json()["code"]) == (404, "no_episode_sources")

        # Le résultat expire après le contrôle de doublon dans enqueue_job.
        original_result = Job.result_info

        async def expired_result(job: Job) -> None:
            await queue.delete(f"arq:result:{job.job_id}")
            return None

        with monkeypatch.context() as patch:
            patch.setattr(Job, "result_info", expired_result)
            pending = await client.get(url)
        assert Job.result_info is original_result
        assert pending.json()["code"] == "episode_source_search_pending"

        async def fail(ctx: Any, episode_id: Any) -> None:
            raise RuntimeError("Index inaccessible")

        worker = Worker(
            [func(fail, name="hydrate_episode_sources")],
            redis_pool=queue,
            burst=True,
            handle_signals=False,
        )
        await worker.async_run()
        unavailable = await client.get(url)
        assert (unavailable.status_code, unavailable.json()["code"]) == (
            503,
            "episode_source_search_unavailable",
        )


async def test_anime_hydration_claims_the_cooldown_before_fetching(
    session: Any, session_factory: Any, engine: Any, settings: Any, monkeypatch: pytest.MonkeyPatch
) -> None:
    anime = Anime(canonical_title="Le Phare")
    session.add(anime)
    await session.commit()
    anime_id = anime.id

    async def factory() -> tuple[Any, Any]:
        return session_factory, engine

    async def source_search(*args: Any) -> int:
        return 0

    async def metadata_search(*args: Any) -> int:
        other = await ingestion_tasks.hydrate_anime({}, anime_id)
        assert other == {"skipped": 1, "episodes": 0, "releases": 0}
        return 0

    monkeypatch.setattr(ingestion_tasks, "get_settings", lambda: settings)
    monkeypatch.setattr(ingestion_tasks, "_session_factory", factory)
    monkeypatch.setattr(ingestion_tasks, "_hydrate_tmdb", metadata_search)
    monkeypatch.setattr(ingestion_tasks, "_hydrate_sources", source_search)
    assert await ingestion_tasks.hydrate_anime({}, anime_id) == {
        "skipped": 0,
        "episodes": 0,
        "releases": 0,
    }
    await session.refresh(anime)
    assert anime.hydrated_at is not None
    assert anime.hydrated_at + ingestion_tasks.HYDRATE_COOLDOWN > utcnow() + timedelta(hours=5)
