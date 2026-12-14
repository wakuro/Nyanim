"""Classement commun au catalogue et aux deux compartiments de TMDB."""

from __future__ import annotations

import asyncio
import uuid
from unittest.mock import AsyncMock, MagicMock

import pytest
from sqlalchemy.ext.asyncio import AsyncSession

from anima.db.types import AnimeKind, AnimeStatus
from anima.integrations.tmdb import TmdbClient, TmdbMedia
from anima.models.catalog import Anime
from anima.services.discovery_service import search


def _session(*animes: Anime) -> AsyncSession:
    result = MagicMock()
    result.scalars.return_value.all.return_value = list(animes)
    session = AsyncMock(spec=AsyncSession)
    session.execute.return_value = result
    return session


def _serie(title: str, tmdb_id: int | None = None) -> Anime:
    return Anime(
        id=uuid.uuid4(),
        tmdb_id=tmdb_id,
        canonical_title=title,
        kind=AnimeKind.TV,
        status=AnimeStatus.FINISHED,
    )


def _media(title: str, tmdb_id: int, media_type: str = "tv") -> TmdbMedia:
    return TmdbMedia(
        tmdb_id=tmdb_id,
        media_type=media_type,
        mal_id=None,
        title_english=title,
        title_romaji=None,
        title_native=None,
    )


async def test_film_exact_avant_les_series_partielles_et_la_limite() -> None:
    tmdb = AsyncMock(spec=TmdbClient)
    tmdb.search.return_value = [_media("Nana et ses amis", 1), _media("Banana Fish", 2)]
    films = [_media("Nana 2", 3, "movie"), _media("Nana", 4, "movie")]
    tmdb.search_movies.side_effect = lambda term, *, per_page, language: films[:per_page]

    hits = await search(_session(_serie("Nana la série")), "nana", tmdb, limit=1)

    assert len(hits) == 1
    assert hits[0].title == "Nana"
    assert hits[0].media_type == "movie"


async def test_meme_numero_tmdb_deux_compartiments_et_priorite_a_la_fiche_locale() -> None:
    serie = _serie("Nana", 7)
    tmdb = AsyncMock(spec=TmdbClient)
    tmdb.search.return_value = [_media("Nana", 7)]
    film = _media("Nana", 7, "movie")
    tmdb.search_movies.return_value = [film, film]

    hits = await search(_session(serie), "Nana", tmdb)

    assert [(h.media_type, h.tmdb_id, h.anime_id) for h in hits] == [
        ("tv", 7, serie.id),
        ("movie", 7, None),
    ]


@pytest.mark.parametrize("term", ["pokemon", "POKE-MON", "poke\u0301 mon"])
async def test_variante_exacte_meme_si_le_titre_affiche_est_different(term: str) -> None:
    serie = _serie("Pocket Monsters")
    serie.title_romaji = "Pokémon"
    hits = await search(_session(_serie("Pokémon Horizons"), serie), term, None, limit=1)
    assert [h.anime_id for h in hits] == [serie.id]


async def test_titre_alternatif_tmdb_et_classement_des_fautes_simples() -> None:
    tmdb = AsyncMock(spec=TmdbClient)
    exact = _media("Les Titans", 1)
    exact.alt_titles = ["Shingeki"]
    tmdb.search.return_value = [
        _media("Autre résultat TMDB", 4),
        _media("Shingkei no Kyojin", 3),
        _media("Shingeki Junior High", 2),
        exact,
    ]
    tmdb.search_movies.return_value = []
    hits = await search(_session(), "shingeki", tmdb)
    assert [h.tmdb_id for h in hits] == [1, 2, 3, 4]


@pytest.mark.parametrize("films_en_panne", [True, False])
async def test_panne_tmdb_conserve_le_catalogue_et_les_reponses_disponibles(
    films_en_panne: bool,
) -> None:
    tmdb = AsyncMock(spec=TmdbClient)
    tmdb.search.side_effect = TimeoutError
    if films_en_panne:
        tmdb.search_movies.side_effect = OSError
    else:
        tmdb.search_movies.return_value = [_media("Nana le film", 3, "movie")]
    hits = await search(_session(_serie("Banana"), _serie("Nana")), "nana", tmdb)
    assert [h.title for h in hits] == (
        ["Nana", "Banana"] if films_en_panne else ["Nana", "Nana le film", "Banana"]
    )


async def test_ponctuation_seule_ne_lance_pas_de_recherche() -> None:
    tmdb = AsyncMock(spec=TmdbClient)
    session = _session(_serie("Nana"))
    assert await search(session, " %_!? ", tmdb) == []
    tmdb.search.assert_not_awaited()


async def test_tmdb_lent_ne_bloque_ni_le_catalogue_ni_les_films(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    monkeypatch.setattr("anima.services.discovery_service.REMOTE_TIMEOUT", 0.02, raising=False)
    cancelled = asyncio.Event()

    async def stalled(*args: object, **kwargs: object) -> None:
        try:
            await asyncio.Event().wait()
        finally:
            cancelled.set()

    tmdb = AsyncMock(spec=TmdbClient)
    tmdb.search.side_effect = stalled
    tmdb.search_movies.return_value = [_media("Nana le film", 3, "movie")]
    async with asyncio.timeout(1):
        hits = await search(_session(_serie("Nana")), "nana", tmdb)
    assert [h.title for h in hits] == ["Nana", "Nana le film"]
    assert cancelled.is_set()
