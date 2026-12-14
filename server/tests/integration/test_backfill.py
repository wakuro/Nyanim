"""Rattrapage du catalogue, contre un vrai Postgres.

Ce que ces tests établissent
----------------------------
Le flux RSS plafonne à 75 entrées et ignore la pagination : tout ce qui a été
publié avant reste inaccessible. Le mode « catalogue complet » lit les pages
de listing, qui paginent réellement.

Le point délicat n'est pas d'aller chercher les pages, c'est de le faire
**sans rien changer en aval**. On vérifie donc que les releases rapatriées
convergent exactement comme celles du RSS — mêmes unicités, même
dédoublonnage — et qu'un second passage n'écrit rien de neuf.
"""

from __future__ import annotations

import uuid
from typing import Any

import httpx
import pytest
import respx
from sqlalchemy import func, select

from anima.db.types import AnimeKind, FeedKind, FeedScope, FeedStatus
from anima.ingestion.parser import default_parser
from anima.ingestion.pipeline import IngestionPipeline
from anima.integrations.nyaa import FeedFetchResult, FeedItem
from anima.integrations.nyaa_scrape import parse_listing
from anima.models.catalog import Anime, AnimeAlias, Episode
from anima.models.ingestion import FeedSource
from anima.models.release import Release

pytestmark = pytest.mark.asyncio


class _StubPaginatedClient:
    """Sert les pages figées. Satisfait ``PaginatedFeedClient``."""

    def __init__(self, pages: list[list[FeedItem]]) -> None:
        self._pages = pages
        self.pages_read = 0

    async def fetch(self, url: str, **_: Any) -> FeedFetchResult:
        return FeedFetchResult(items=list(self._pages[0]), etag=None, last_modified=None)

    async def fetch_all(
        self,
        url: str,
        *,
        max_pages: int | None = None,
        known_hashes: frozenset[str] | None = None,
    ) -> FeedFetchResult:
        seen = set(known_hashes or frozenset())
        collected: list[FeedItem] = []
        for page in self._pages[: max_pages or len(self._pages)]:
            self.pages_read += 1
            fresh = [i for i in page if i.info_hash not in seen]
            if not fresh:
                break
            seen.update(i.info_hash for i in fresh)
            collected.extend(fresh)
        return FeedFetchResult(items=collected, etag=None, last_modified=None)


async def _seed_catalog(session: Any, items: list[FeedItem]) -> dict[str, uuid.UUID]:
    mapping: dict[str, uuid.UUID] = {}
    for item in items:
        parsed = default_parser.parse(item.title)
        if parsed.grouping_key in mapping:
            continue
        anime = Anime(
            canonical_title=parsed.work_title,
            kind=AnimeKind.MOVIE if parsed.is_movie else AnimeKind.TV,
            search_text=parsed.work_title,
        )
        session.add(anime)
        await session.flush()
        session.add(
            AnimeAlias(
                anime_id=anime.id,
                normalized_title=parsed.grouping_key,
                raw_title=parsed.work_title,
                source="test",
            )
        )
        mapping[parsed.grouping_key] = anime.id
    await session.commit()
    return mapping


async def _make_feed(session: Any, kind: FeedKind) -> FeedSource:
    feed = FeedSource(
        name=f"Flux {uuid.uuid4().hex[:6]}",
        url=f"https://nyaa.si/user/test-{uuid.uuid4().hex[:6]}",
        kind=kind,
        scope=FeedScope.GLOBAL,
    )
    session.add(feed)
    await session.commit()
    return feed


# ── Le rattrapage dépasse le plafond du RSS ────────────────────────────────
async def test_le_rattrapage_agrege_plusieurs_pages(
    session: Any, settings: Any, nyaa_listing_html: str
) -> None:
    items = parse_listing(nyaa_listing_html)
    half = len(items) // 2
    pages = [items[:half], items[half:]]

    await _seed_catalog(session, items)
    feed = await _make_feed(session, FeedKind.NYAA_SCRAPE)
    client = _StubPaginatedClient(pages)

    report = await IngestionPipeline(session, settings, client=client, tmdb=None).run_backfill(feed)
    await session.commit()

    assert client.pages_read == 2, "les deux pages doivent être lues"
    assert report.items_seen == len(items)
    assert report.items_new == len(items)
    assert report.status is FeedStatus.OK

    releases = await session.scalar(
        select(func.count()).select_from(Release).where(Release.feed_source_id == feed.id)
    )
    assert releases == len(items)


async def test_un_second_rattrapage_n_ecrit_rien(
    session: Any, settings: Any, nyaa_listing_html: str
) -> None:
    """Idempotence : les hachages connus servent de borne d'arrêt.

    Sans cela, chaque passage relirait quarante pages pour, le plus souvent,
    zéro nouveauté — et finirait par faire bannir notre adresse.
    """
    items = parse_listing(nyaa_listing_html)
    await _seed_catalog(session, items)
    feed = await _make_feed(session, FeedKind.NYAA_SCRAPE)
    client = _StubPaginatedClient([items])
    pipeline = IngestionPipeline(session, settings, client=client, tmdb=None)

    await pipeline.run_backfill(feed)
    await session.commit()
    pages_after_first = client.pages_read

    second = await pipeline.run_backfill(feed)
    await session.commit()

    assert second.items_seen == 0, "rien de neuf ne doit être relu"
    assert client.pages_read == pages_after_first + 1, "une seule page sondée"

    releases = await session.scalar(
        select(func.count()).select_from(Release).where(Release.feed_source_id == feed.id)
    )
    assert releases == len(items)


async def test_les_variantes_convergent_comme_avec_le_rss(
    session: Any, settings: Any, nyaa_listing_html: str
) -> None:
    """Le regroupement ne dépend pas du mode de collecte.

    Les douze releases de la page portent des épisodes en double (mêmes
    numéros, qualités différentes) : ce sont les unicités de la base qui les
    font converger, exactement comme pour le RSS.
    """
    items = parse_listing(nyaa_listing_html)
    mapping = await _seed_catalog(session, items)
    feed = await _make_feed(session, FeedKind.NYAA_SCRAPE)

    await IngestionPipeline(
        session, settings, client=_StubPaginatedClient([items]), tmdb=None
    ).run_backfill(feed)
    await session.commit()

    episodes = await session.scalar(
        select(func.count())
        .select_from(Episode)
        .where(Episode.anime_id.in_(list(mapping.values())))
    )
    releases = await session.scalar(
        select(func.count()).select_from(Release).where(Release.feed_source_id == feed.id)
    )

    assert releases == len(items), "toutes les variantes sont conservées"
    assert episodes < releases, "mais elles partagent des épisodes"


@respx.mock
async def test_le_rattrapage_d_un_flux_rss_utilise_le_listing(
    session: Any, settings: Any, nyaa_listing_html: str
) -> None:
    items = parse_listing(nyaa_listing_html)
    await _seed_catalog(session, items)
    feed = await _make_feed(session, FeedKind.NYAA_RSS)
    listing_url = feed.url
    feed.url = f"https://nyaa.si/?page=rss&u={listing_url.rsplit('/', 1)[-1]}"
    listing = respx.get(listing_url).mock(return_value=httpx.Response(200, text=nyaa_listing_html))

    report = await IngestionPipeline(session, settings).run_backfill(feed, max_pages=1)
    await session.commit()

    assert listing.call_count == 1
    assert report.status is FeedStatus.OK
    assert report.items_new == len(items)
    assert feed.kind is FeedKind.NYAA_RSS
