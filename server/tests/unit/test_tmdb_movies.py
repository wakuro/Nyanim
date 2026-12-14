"""Les films, absents de ``/search/tv``.

TMDB range séries et films sous deux endpoints et deux espaces
d'identifiants distincts. Le client n'interrogeait que les séries : aucune
release de long métrage ne pouvait donc être rapprochée, et c'était le
premier motif d'échec en production — les deux titres les plus bloquants,
avec 192 et 174 occurrences, étaient les deux films *Gundam Hathaway*.
"""

from __future__ import annotations

from typing import Any

import pytest

from anima.integrations.tmdb import TmdbClient, _movie_node_as_tv

FICHE_FILM: dict[str, Any] = {
    "id": 685274,
    "title": "Mobile Suit Gundam Hathaway",
    "original_title": "機動戦士ガンダム 閃光のハサウェイ",
    "release_date": "2021-06-11",
    "genre_ids": [16, 878],
    "poster_path": "/affiche.jpg",
    "original_language": "ja",
    "origin_country": ["JP"],
}


def test_le_film_prend_la_forme_d_une_serie() -> None:
    adapte = _movie_node_as_tv(FICHE_FILM)

    # Mêmes notions, noms différents chez TMDB : renommer les quelques clés
    # qui diffèrent évite de dupliquer toute la correspondance.
    assert adapte["name"] == "Mobile Suit Gundam Hathaway"
    assert adapte["original_name"] == "機動戦士ガンダム 閃光のハサウェイ"
    assert adapte["first_air_date"] == "2021-06-11"
    assert adapte["_anima_media_type"] == "movie"


def test_un_film_est_termine_par_nature() -> None:
    # Sans statut, la fiche resterait « en cours » et le job de
    # resynchronisation la revisiterait indéfiniment.
    assert _movie_node_as_tv(FICHE_FILM)["status"] == "Released"


def test_les_traductions_suivent_le_renommage() -> None:
    node = {
        **FICHE_FILM,
        "translations": {
            "translations": [{"iso_639_1": "fr", "data": {"title": "Le Flash de Hathaway"}}]
        },
    }
    traduites = _movie_node_as_tv(node)["translations"]["translations"]
    assert traduites[0]["data"]["name"] == "Le Flash de Hathaway"


@pytest.mark.asyncio
async def test_la_recherche_de_films_vise_le_bon_endpoint() -> None:
    appels: list[str] = []

    class ClientSonde(TmdbClient):
        async def _get(  # type: ignore[override]
            self, path: str, params: dict[str, Any], *, label: str = ""
        ) -> dict[str, Any] | None:
            appels.append(path)
            return {"results": [FICHE_FILM]}

    client = ClientSonde(api_key="factice")
    trouves = await client.search_movies("Gundam Hathaway")

    assert appels == ["/search/movie"]
    assert len(trouves) == 1
    media = trouves[0]
    assert media.media_type == "movie"
    # Le matcher refuse d'apparier une release de film à une fiche série :
    # sans ce format, la correspondance serait pénalisée jusqu'à l'échec.
    assert media.format == "MOVIE"
    assert media.season_year == 2021


@pytest.mark.asyncio
async def test_un_film_sans_animation_est_ecarte() -> None:
    class ClientSonde(TmdbClient):
        async def _get(  # type: ignore[override]
            self, path: str, params: dict[str, Any], *, label: str = ""
        ) -> dict[str, Any] | None:
            return {"results": [{**FICHE_FILM, "genre_ids": [878]}]}

    # Le filtre Animation vaut pour les films comme pour les séries : sans
    # lui, un film live-action homonyme passe devant l'anime.
    assert await ClientSonde(api_key="factice").search_movies("Gundam") == []


@pytest.mark.asyncio
async def test_la_fiche_complete_d_un_film_passe_par_movie() -> None:
    appels: list[str] = []

    class ClientSonde(TmdbClient):
        async def _get(  # type: ignore[override]
            self, path: str, params: dict[str, Any], *, label: str = ""
        ) -> dict[str, Any] | None:
            appels.append(path)
            return FICHE_FILM

    client = ClientSonde(api_key="factice")
    await client.get_by_id(685274, media_type="movie")
    assert appels == ["/movie/685274"]

    await client.get_by_id(300126)
    assert appels[-1] == "/tv/300126"
