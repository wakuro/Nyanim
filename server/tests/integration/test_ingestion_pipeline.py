"""Ingestion de bout en bout, contre un vrai Postgres.

Ce que ces tests prouvent, et que rien d'autre ne peut prouver
--------------------------------------------------------------
Les tests unitaires montrent que l'analyseur *déduit* 35 épisodes et 32 œuvres
du flux. Ici on vérifie que la base les *matérialise* bien ainsi : ce sont les
contraintes d'unicité de Postgres — ``(anime_id, saison, épisode)`` et
``info_hash`` — qui font converger les variantes, pas le code Python.

Le rapprochement TMDB est court-circuité : les alias sont pré-enregistrés,
comme ils le seraient après quelques jours de fonctionnement. C'est le
comportement nominal, et cela évite de dépendre du réseau dans les tests.
"""

from __future__ import annotations

import uuid
import xml.etree.ElementTree as ET
from typing import Any

import pytest
from sqlalchemy import func, select

from anima.db.types import AnimeKind, FeedKind, FeedScope
from anima.ingestion.parser import default_parser
from anima.ingestion.pipeline import IngestionPipeline
from anima.integrations.nyaa import FeedFetchResult, parse_feed
from anima.models.catalog import Anime, AnimeAlias, Episode
from anima.models.ingestion import FeedSource
from anima.models.release import Release
from anima.models.user import UserPreferences
from anima.services.catalog_service import CatalogService

pytestmark = pytest.mark.asyncio


class _StubNyaaClient:
    """Sert le flux figé au lieu d'appeler le réseau."""

    def __init__(self, xml: str) -> None:
        self._items = parse_feed(xml)
        self.calls = 0

    async def fetch(self, url: str, **_: Any) -> FeedFetchResult:
        self.calls += 1
        return FeedFetchResult(items=list(self._items), etag=None, last_modified=None)


async def _seed_catalog(session: Any, xml: str) -> dict[str, uuid.UUID]:
    """Crée une œuvre et son alias pour chaque titre distinct du flux.

    Reproduit l'état du système **après rodage** : le rapprochement se résout
    alors sur un index local, sans le moindre appel réseau.
    """
    titles = [i.findtext("title") or "" for i in ET.fromstring(xml).findall(".//item")]  # noqa: S314
    mapping: dict[str, uuid.UUID] = {}
    for title in titles:
        parsed = default_parser.parse(title)
        key = parsed.grouping_key
        if key in mapping:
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
                normalized_title=key,
                raw_title=parsed.work_title,
                source="test",
            )
        )
        mapping[key] = anime.id
    await session.commit()
    return mapping


async def _make_feed(session: Any) -> FeedSource:
    feed = FeedSource(
        name=f"Flux de test {uuid.uuid4().hex[:6]}",
        url=f"https://nyaa.si/?page=rss&u=test-{uuid.uuid4().hex[:6]}",
        kind=FeedKind.NYAA_RSS,
        scope=FeedScope.GLOBAL,
    )
    session.add(feed)
    await session.commit()
    return feed


# ── L'assertion centrale, vérifiée en base ─────────────────────────────────
async def test_75_releases_donnent_35_episodes_et_32_oeuvres(
    session: Any, settings: Any, nyaa_feed_xml: str
) -> None:
    mapping = await _seed_catalog(session, nyaa_feed_xml)
    feed = await _make_feed(session)
    pipeline = IngestionPipeline(
        session, settings, client=_StubNyaaClient(nyaa_feed_xml), tmdb=None
    )

    report = await pipeline.run_feed(feed)
    await session.commit()

    assert report.items_seen == 75
    assert report.items_new == 75
    assert report.items_pending == 0
    assert report.items_failed == 0

    anime_ids = list(mapping.values())
    episodes = await session.scalar(
        select(func.count()).select_from(Episode).where(Episode.anime_id.in_(anime_ids))
    )
    releases = await session.scalar(
        select(func.count()).select_from(Release).where(Release.feed_source_id == feed.id)
    )

    assert len(mapping) == 32, "le catalogue devrait contenir 32 œuvres"
    assert episodes == 35, "les variantes n'ont pas convergé vers un épisode unique"
    assert releases == 75, "toutes les variantes doivent être conservées"


async def test_relancer_la_collecte_ne_cree_aucun_doublon(
    session: Any, settings: Any, nyaa_feed_xml: str
) -> None:
    """L'idempotence qui autorise un worker *at-least-once* comme arq."""
    mapping = await _seed_catalog(session, nyaa_feed_xml)
    feed = await _make_feed(session)
    client = _StubNyaaClient(nyaa_feed_xml)
    pipeline = IngestionPipeline(session, settings, client=client, tmdb=None)

    await pipeline.run_feed(feed)
    await session.commit()
    second = await pipeline.run_feed(feed)
    await session.commit()

    assert second.items_new == 0
    assert second.items_duplicate == 75

    episodes = await session.scalar(
        select(func.count())
        .select_from(Episode)
        .where(Episode.anime_id.in_(list(mapping.values())))
    )
    releases = await session.scalar(
        select(func.count()).select_from(Release).where(Release.feed_source_id == feed.id)
    )
    assert episodes == 35
    assert releases == 75


# ── Une seule fiche, sources interchangeables ──────────────────────────────
async def test_une_oeuvre_a_trois_variantes_sur_un_seul_episode(
    session: Any, settings: Any, nyaa_feed_xml: str
) -> None:
    """« Chainsmoker Cat » S01E07 existe en x264, H.265 et AV1.

    L'utilisateur doit voir **une** fiche et **un** épisode, avec trois
    sources au sélecteur — pas trois épisodes ni trois fiches.
    """
    mapping = await _seed_catalog(session, nyaa_feed_xml)
    feed = await _make_feed(session)
    pipeline = IngestionPipeline(
        session, settings, client=_StubNyaaClient(nyaa_feed_xml), tmdb=None
    )
    await pipeline.run_feed(feed)
    await session.commit()

    anime_id = mapping["chainsmoker cat"]
    episodes = (
        (await session.execute(select(Episode).where(Episode.anime_id == anime_id))).scalars().all()
    )
    assert len(episodes) == 1, "un seul épisode attendu"

    releases = (
        (await session.execute(select(Release).where(Release.episode_id == episodes[0].id)))
        .scalars()
        .all()
    )
    assert len(releases) == 3
    assert {r.video_codec.value for r in releases} == {"h264", "h265", "av1"}
    # MULTi : les deux pistes audio sont dans le fichier.
    assert all(set(r.audio_langs) == {"fr", "ja"} for r in releases)


async def test_la_source_par_defaut_privilegie_le_swarm(
    session: Any, settings: Any, nyaa_feed_xml: str
) -> None:
    """Bout en bout : l'API sert le x264 (82 seeders) plutôt que l'AV1 (26)."""
    mapping = await _seed_catalog(session, nyaa_feed_xml)
    feed = await _make_feed(session)
    await IngestionPipeline(
        session, settings, client=_StubNyaaClient(nyaa_feed_xml), tmdb=None
    ).run_feed(feed)
    await session.commit()

    anime_id = mapping["chainsmoker cat"]
    episode = (
        await session.execute(select(Episode).where(Episode.anime_id == anime_id))
    ).scalar_one()

    prefs = UserPreferences(
        preferred_langs=["vostfr", "vf"],
        preferred_resolutions=["1080p", "720p"],
        preferred_codecs=["h264", "h265", "av1"],
        min_seeders=5,
        data_saver=False,
        prefer_multi_audio=True,
    )
    sources = await CatalogService(session).get_episode_sources(
        episode.id, prefs=prefs, user_id=None
    )

    assert sources.total_sources == 3
    assert sources.default_source is not None
    assert sources.default_source.video_codec == "h264"
    assert sources.default_source.seeders == 82
    # Les trois variantes sont en 1080p : un seul groupe au sélecteur.
    assert list(sources.sources_by_resolution) == ["1080p"]
    # Sur un MULTi, la langue se change sans changer de source.
    assert set(sources.inline_audio_tracks) == {"fr", "ja"}
    assert sources.languages_requiring_switch == []


async def test_la_fiche_anime_ne_montre_qu_une_source_par_episode(
    session: Any, settings: Any, nyaa_feed_xml: str
) -> None:
    """La combinatoire reste côté serveur ; la fiche reste lisible."""
    mapping = await _seed_catalog(session, nyaa_feed_xml)
    feed = await _make_feed(session)
    await IngestionPipeline(
        session, settings, client=_StubNyaaClient(nyaa_feed_xml), tmdb=None
    ).run_feed(feed)
    await session.commit()

    prefs = UserPreferences(
        preferred_langs=["vostfr", "vf"],
        preferred_resolutions=["1080p", "720p"],
        preferred_codecs=["h264", "h265", "av1"],
        min_seeders=5,
        data_saver=False,
        prefer_multi_audio=True,
    )
    detail = await CatalogService(session).get_anime(
        mapping["you and i are polar opposites"], prefs=prefs, user_id=None
    )

    # Trois épisodes (S02E01, E02, E09), chacun avec une seule source servie.
    assert len(detail.episodes) == 3
    for episode in detail.episodes:
        assert episode.default_source is not None
        assert episode.default_source.is_default is True
        assert episode.source_count >= 2, "les variantes existent bien en base"
    assert "1080p" in detail.available_resolutions
    lightweight = await CatalogService(session).get_anime(
        mapping["you and i are polar opposites"], prefs=prefs, user_id=None, compact=True
    )
    assert [(ep.id, ep.source_count) for ep in lightweight.episodes] == [
        (ep.id, ep.source_count) for ep in detail.episodes
    ]
    assert all(ep.default_source is None for ep in lightweight.episodes)
    assert lightweight.available_languages == detail.available_languages
