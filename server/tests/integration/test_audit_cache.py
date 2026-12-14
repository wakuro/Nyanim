from typing import Any

import pytest
from sqlalchemy import event

from anima.models.catalog import Anime
from anima.services.cache import STALE_GRACE_SECONDS, CacheService
from anima.services.home_service import HomeService
from anima.services.taste_service import TasteProfile

pytestmark = pytest.mark.asyncio


async def test_old_producer_cannot_replace_the_new_value_or_release_its_lock(
    redis: Any, settings: Any
) -> None:
    cache = CacheService(redis, settings)

    async def slow() -> str:
        # Le bail est passé au producteur suivant pendant le calcul.
        await redis.set("home:lock", "next", ex=20)
        await cache.set_json("home", "frais", ttl=3600)
        return "ancien"

    await cache.get_or_set("home", slow, ttl=3600)
    assert await redis.get("home:lock") == b"next"
    assert await cache.get_json("home") == await cache.get_json("home:stale") == "frais"


async def test_stale_grace_and_invalidation_during_refresh(
    redis: Any, settings: Any, monkeypatch: Any
) -> None:
    cache = CacheService(redis, settings)
    jitter = iter([4000, 3200])
    monkeypatch.setattr(cache, "_jittered", lambda _: next(jitter))
    await cache.set_json("home", 1, ttl=3600)
    assert await redis.ttl("home:stale") == 4000 + STALE_GRACE_SECONDS

    async def invalidated() -> int:
        await cache.invalidate("schedule")
        return 2

    assert await cache.get_or_set("schedule", invalidated, ttl=3600) == 2
    assert not await redis.exists("schedule", "schedule:stale", "schedule:lock")


async def test_only_selected_suggestions_fetch_the_image_catalog(
    session: Any, redis: Any, settings: Any
) -> None:
    session.add_all(
        [
            Anime(
                canonical_title=str(i),
                average_score=i,
                banner_image_url="https://image.tmdb.org/t/p/original/hd.jpg",
                synopsis_fr="Résumé",
                studios=["A"],
                extra={
                    "images": [
                        {"kind": "backdrop", "path": "/4k.jpg", "width": 3840, "height": 2160}
                    ]
                },
            )
            for i in range(1, 10)
        ]
    )
    await session.commit()
    session.expunge_all()
    queries: list[str] = []
    conn = (await session.connection()).sync_connection
    event.listen(conn, "before_cursor_execute", lambda c, cur, sql, *args: queries.append(sql))
    cards = await HomeService(session, CacheService(redis, settings), settings)._for_you(
        TasteProfile(studio_weights={"A": 1}), limit=2
    )
    assert [card.canonical_title for card in cards] == ["9", "8"]
    assert all(card.banner_uhd and card.synopsis == "Résumé" for card in cards)
    assert ".extra" not in queries[0]
    assert len(queries) <= 4
