"""Le choix film/série doit parvenir jusqu'à la fiche ouverte."""

from unittest.mock import AsyncMock

import pytest
from sqlalchemy.ext.asyncio import AsyncSession

from anima.core.config import Settings
from anima.db.types import AnimeKind
from anima.integrations.tmdb import TmdbClient, _media_from_detail_node, _movie_node_as_tv
from anima.models.catalog import Anime
from anima.models.user import UserPreferences
from anima.services.catalog_service import CatalogService
from anima.services.discovery_service import import_from_tmdb, search


async def test_import_explicite_ne_renvoie_pas_une_serie_similaire(
    session: AsyncSession, settings: Settings
) -> None:
    parent = Anime(canonical_title="Autre série", tmdb_id=8)
    session.add(parent)
    await session.flush()
    tmdb = AsyncMock(spec=TmdbClient)
    tmdb.get_by_id.return_value = _media_from_detail_node(
        {
            "id": 9,
            "name": "Voyage",
            "episode_run_time": [48],
            "number_of_episodes": 1,
            "similar": {"results": [{"id": 8}]},
        }
    )
    chosen = await import_from_tmdb(session, settings, tmdb, 9)
    assert chosen != parent.id
    detail = await CatalogService(session).get_anime(chosen, prefs=UserPreferences(), user_id=None)
    assert (detail.tmdb_id, detail.media_type) == (9, "tv")


async def test_alias_exact_transmis_au_client_pour_le_reclassement(session: AsyncSession) -> None:
    session.add(Anime(canonical_title="Géant", extra={"alt_titles": ["Titan"]}))
    await session.flush()
    tmdb = AsyncMock(spec=TmdbClient)
    tmdb.search.return_value = []
    film = _media_from_detail_node(_movie_node_as_tv({"id": 4, "title": "Le géant"}))
    film.alt_titles = ["Titan"]
    tmdb.search_movies.return_value = [film]
    hits = await search(session, "titan", tmdb)
    assert [(h.title, h.matched_title) for h in hits] == [("Géant", "Titan"), ("Le géant", "Titan")]


@pytest.mark.parametrize("episodes", [1, 12])
async def test_import_meme_numero_deux_fiches_distinctes(
    session: AsyncSession, settings: Settings, episodes: int
) -> None:
    tmdb = AsyncMock(spec=TmdbClient)
    medias = {
        "movie": _media_from_detail_node(_movie_node_as_tv({"id": 7, "title": "Nana le film"})),
        "tv": _media_from_detail_node(
            {"id": 7, "name": "Nana la série", "number_of_episodes": episodes}
        ),
    }
    tmdb.get_by_id.side_effect = lambda tmdb_id, *, media_type: medias[media_type]

    async def ouvrir(media_type: str) -> Anime:
        anime_id = await import_from_tmdb(session, settings, tmdb, 7, media_type=media_type)
        anime = await session.get(Anime, anime_id)
        assert anime is not None
        return anime

    serie = await ouvrir("tv")
    film = await ouvrir("movie")
    assert serie.id != film.id
    assert serie.kind is AnimeKind.TV
    assert film.kind is AnimeKind.MOVIE
    assert (await ouvrir("tv")).id == serie.id
    assert (await ouvrir("movie")).id == film.id
    hits = await search(session, "nana", None)
    assert {(hit.media_type, hit.anime_id) for hit in hits} == {
        ("tv", serie.id),
        ("movie", film.id),
    }
