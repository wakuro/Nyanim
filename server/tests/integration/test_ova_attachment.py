"""Un OAV se rattache à sa série, il ne devient pas sa propre fiche.

Ce que ces tests prouvent, contre un vrai Postgres
----------------------------------------------------
Le client TMDB expose les rapprochements sous forme de relations ``SIMILAR``.
Ces tests couvrent le rattachement au premier parent déjà catalogué, le
filtrage des autres types de relations et l'idempotence d'une nouvelle
collecte, qui passe par la table d'alias sans rappeler TMDB.
"""

from __future__ import annotations

import uuid
from typing import Any

import pytest
from sqlalchemy import func, select

from anima.db.types import AnimeKind, AnimeStatus
from anima.ingestion.matcher import AnimeMatcher
from anima.ingestion.parser import default_parser
from anima.integrations.tmdb import TmdbMedia, TmdbRelation, _media_from_detail_node
from anima.models.catalog import Anime, AnimeAlias, AnimeSeason

pytestmark = pytest.mark.asyncio


class _StubTmdb:
    """Sert des fiches TMDB figées, sans jamais toucher au réseau."""

    def __init__(self, by_id: dict[int, TmdbMedia], by_term: dict[str, TmdbMedia]) -> None:
        self._by_id = by_id
        self._by_term = by_term
        self.calls = 0

    async def get_by_id(self, tmdb_id: int, *, media_type: str = "tv") -> TmdbMedia | None:
        self.calls += 1
        return self._by_id.get(tmdb_id)

    async def search(self, term: str, *, per_page: int = 5) -> list[TmdbMedia]:
        self.calls += 1
        media = self._by_term.get(term)
        return [media] if media else []

    async def search_movies(self, term: str, *, per_page: int = 5) -> list[TmdbMedia]:
        self.calls += 1
        return []


def _ova(tmdb_id: int, title: str, *, similar_ids: list[int]) -> TmdbMedia:
    return _media_from_detail_node(
        {
            "id": tmdb_id,
            "name": title,
            "status": "Ended",
            "number_of_episodes": 2,
            "episode_run_time": [45],
            "similar": {"results": [{"id": related_id} for related_id in similar_ids]},
        }
    )


async def _seed_parent(session: Any, *, tmdb_id: int, title: str) -> uuid.UUID:
    anime = Anime(
        tmdb_id=tmdb_id,
        canonical_title=title,
        search_text=title,
        kind=AnimeKind.TV,
        status=AnimeStatus.FINISHED,
    )
    session.add(anime)
    await session.flush()
    session.add(AnimeSeason(anime_id=anime.id, season_number=1, tmdb_id=tmdb_id, title=title))
    session.add(
        AnimeAlias(
            anime_id=anime.id,
            normalized_title=title.lower(),
            raw_title=title,
            source="test",
        )
    )
    await session.commit()
    return anime.id


# ── Rattachement à une série connue ─────────────────────────────────────────
async def test_un_oav_similaire_rejoint_la_serie(session: Any, settings: Any) -> None:
    parent_id = await _seed_parent(session, tmdb_id=16498, title="Shingeki no Kyojin")

    ova = _ova(
        99634,
        "Shingeki no Kyojin LOST GIRLS",
        similar_ids=[16498],
    )
    tmdb = _StubTmdb(by_id={99634: ova}, by_term={"Shingeki no Kyojin LOST GIRLS": ova})
    matcher = AnimeMatcher(session, settings, tmdb)  # type: ignore[arg-type]

    parsed = default_parser.parse(
        "Shingeki no Kyojin LOST GIRLS MULTi 1080p WEB-DL AAC2.0 x264-Tsundere-Raws"
    )
    result = await matcher.match(parsed)
    await session.commit()

    assert result.anime_id == parent_id, "aucune nouvelle fiche : l'OAV rejoint la série"
    assert result.season_number == 2, "saison suivante attribuée, la saison 1 est déjà prise"

    total_animes = await session.scalar(select(func.count()).select_from(Anime))
    assert total_animes == 1

    season = (
        await session.execute(
            select(AnimeSeason).where(
                AnimeSeason.anime_id == parent_id, AnimeSeason.season_number == 2
            )
        )
    ).scalar_one()
    assert season.title == "OAV"
    assert season.tmdb_id == 99634


async def test_un_oav_ignore_le_premier_parent_si_inconnu(
    session: Any, settings: Any
) -> None:
    parent_id = await _seed_parent(session, tmdb_id=105333, title="Dr Stone")

    ova = _ova(
        142876,
        "Dr Stone Ryuusui",
        similar_ids=[999999, 105333],
    )
    tmdb = _StubTmdb(by_id={142876: ova}, by_term={"Dr Stone Ryuusui": ova})
    matcher = AnimeMatcher(session, settings, tmdb)  # type: ignore[arg-type]

    parsed = default_parser.parse("Dr Stone Ryuusui MULTi 1080p WEB-DL AAC2.0 x264-Tsundere-Raws")
    result = await matcher.match(parsed)
    await session.commit()

    assert result.anime_id == parent_id


# ── ALTERNATIVE ne doit jamais fusionner ────────────────────────────────────
async def test_une_relation_alternative_ne_declenche_pas_le_rattachement(
    session: Any, settings: Any
) -> None:
    """Devilman crybaby (ONA) est un *remake*, pas une extension, de Devilman
    (TV) — relié par ALTERNATIVE. Les deux doivent rester deux fiches."""
    await _seed_parent(session, tmdb_id=1, title="Devilman")

    ona = TmdbMedia(
        tmdb_id=98460,
        media_type="tv",
        mal_id=None,
        title_romaji="Devilman crybaby",
        title_english="Devilman crybaby",
        title_native=None,
        format="OVA",
        status="FINISHED",
        relations=[
            TmdbRelation(relation_type="ALTERNATIVE", tmdb_id=1, media_type="tv", format="TV")
        ],
    )
    tmdb = _StubTmdb(by_id={98460: ona}, by_term={"Devilman crybaby": ona})
    matcher = AnimeMatcher(session, settings, tmdb)  # type: ignore[arg-type]

    parsed = default_parser.parse("Devilman crybaby MULTi 1080p WEB-DL AAC2.0 x264-Tsundere-Raws")
    result = await matcher.match(parsed)
    await session.commit()

    total_animes = await session.scalar(select(func.count()).select_from(Anime))
    assert total_animes == 2, "ALTERNATIVE ne fusionne pas : deux œuvres distinctes"
    assert result.created is True


# ── Aucun parent connu → repli honnête ──────────────────────────────────────
async def test_un_oav_sans_parent_connu_devient_sa_propre_fiche(
    session: Any, settings: Any
) -> None:
    ova = _ova(
        555,
        "Oeuvre Isolee Special",
        similar_ids=[777],
    )
    tmdb = _StubTmdb(by_id={555: ova}, by_term={"Oeuvre Isolee Special": ova})
    matcher = AnimeMatcher(session, settings, tmdb)  # type: ignore[arg-type]

    parsed = default_parser.parse(
        "Oeuvre Isolee Special MULTi 1080p WEB-DL AAC2.0 x264-Tsundere-Raws"
    )
    result = await matcher.match(parsed)
    await session.commit()

    assert result.created is True
    anime = await session.get(Anime, result.anime_id)
    assert anime is not None
    assert anime.kind is AnimeKind.OVA


# ── Idempotence : le re-scrape ne recrée pas de saison fantôme ─────────────
async def test_un_second_scrape_ne_cree_pas_une_deuxieme_saison(
    session: Any, settings: Any
) -> None:
    """Le point le plus délicat : la deuxième collecte passe par la table
    d'alias (aucun appel TMDB) et doit malgré tout retrouver *exactement*
    la même saison — sinon l'épisode se dupliquerait à chaque re-scrape."""
    parent_id = await _seed_parent(session, tmdb_id=16498, title="Shingeki no Kyojin")
    ova = _ova(
        99634,
        "Shingeki no Kyojin LOST GIRLS",
        similar_ids=[16498],
    )
    tmdb = _StubTmdb(by_id={99634: ova}, by_term={"Shingeki no Kyojin LOST GIRLS": ova})
    matcher = AnimeMatcher(session, settings, tmdb)  # type: ignore[arg-type]
    raw_title = "Shingeki no Kyojin LOST GIRLS MULTi 1080p WEB-DL AAC2.0 x264-Tsundere-Raws"

    first = await matcher.match(default_parser.parse(raw_title))
    await session.commit()
    calls_after_first = tmdb.calls

    second = await matcher.match(default_parser.parse(raw_title))
    await session.commit()

    assert second.anime_id == first.anime_id == parent_id
    assert second.season_number == first.season_number
    assert tmdb.calls == calls_after_first, (
        "le second passage ne doit rappeler ni recherche ni get_by_id"
    )

    seasons = await session.scalar(
        select(func.count()).select_from(AnimeSeason).where(AnimeSeason.anime_id == parent_id)
    )
    assert seasons == 2, "saison 1 (parent) + saison 2 (OAV), jamais une troisième"
