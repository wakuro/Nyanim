"""Les métadonnées sont demandées pour la France.

Deux paramètres, deux effets distincts, et il fallait les deux. ``language``
choisit la langue des textes — synopsis, genres, titres d'épisodes — *et*
celle des images que TMDB retient ; ``region`` choisit le marché dont il
rapporte dates de sortie et classifications.

Une exception assumée : la recherche d'appariement reste en anglais. Elle sert
à rapprocher des noms de fichiers de release, écrits en romaji ou en anglais ;
comparer « Frieren » à « Frieren et la Fête des Funérailles » ferait chuter le
score de correspondance jusqu'à l'échec.
"""

from __future__ import annotations

from typing import Any

import pytest

from anima.ingestion.matcher import refresh_automatic_images
from anima.integrations.tmdb import (
    _LANGUAGE,
    _MATCH_LANGUAGE,
    _REGION,
    TmdbClient,
    _media_from_detail_node,
)
from anima.models.catalog import Anime


class ClientSonde(TmdbClient):
    """Retient les paramètres envoyés, sans toucher au réseau."""

    def __init__(self, payload: dict[str, Any] | None = None) -> None:
        super().__init__(api_key="factice")
        self.appels: list[tuple[str, dict[str, str]]] = []
        self._payload = payload if payload is not None else {"results": []}

    async def _get(  # type: ignore[override]
        self, path: str, params: dict[str, str], *, label: str = ""
    ) -> dict[str, Any] | None:
        self.appels.append((path, params))
        return self._payload


@pytest.mark.asyncio
async def test_la_fiche_complete_est_demandee_en_francais() -> None:
    client = ClientSonde({"id": 1, "name": "Une œuvre"})
    await client.get_by_id(1)

    _, params = client.appels[0]
    assert params["language"] == _LANGUAGE
    assert params["region"] == _REGION


@pytest.mark.asyncio
async def test_les_images_francaises_sont_demandees() -> None:
    client = ClientSonde({"id": 1, "name": "Une œuvre"})
    await client.get_by_id(1)

    _, params = client.appels[0]
    # Sans « fr » dans cette liste, un logo ou une affiche localisés existent
    # chez TMDB mais ne descendent jamais jusqu'à nous : la fiche restait
    # anglaise en image alors que son texte était traduit.
    assert "fr" in params["include_image_language"].split(",")


@pytest.mark.asyncio
async def test_la_recherche_d_appariement_reste_en_anglais() -> None:
    client = ClientSonde()
    await client.search("Frieren")

    _, params = client.appels[0]
    assert params["language"] == _MATCH_LANGUAGE


@pytest.mark.asyncio
async def test_la_recherche_montree_peut_passer_en_francais() -> None:
    client = ClientSonde()
    await client.search("Frieren", language=_LANGUAGE)

    _, params = client.appels[0]
    assert params["language"] == _LANGUAGE


def test_le_titre_francais_vient_des_traductions() -> None:
    # Et non du champ « name » : celui-ci retombe silencieusement sur
    # l'anglais faute de traduction, et l'on croirait alors tenir un titre
    # français là où il n'y en a pas.
    node = {
        "id": 209867,
        "name": "Frieren: Beyond Journey's End",
        "original_name": "葬送のフリーレン",
        "translations": {
            "translations": [
                {"iso_639_1": "en", "data": {"name": "Frieren: Beyond Journey's End"}},
                {"iso_639_1": "fr", "data": {"name": "Frieren et la Fête des Funérailles"}},
            ]
        },
    }
    media = _media_from_detail_node(node)
    assert media.title_fr == "Frieren et la Fête des Funérailles"


def test_sans_traduction_francaise_le_titre_reste_nul() -> None:
    node = {
        "id": 1,
        "name": "Une œuvre",
        "translations": {"translations": [{"iso_639_1": "en", "data": {"name": "A Work"}}]},
    }
    assert _media_from_detail_node(node).title_fr is None


def test_une_traduction_vide_ne_compte_pas() -> None:
    node = {
        "id": 1,
        "name": "Une œuvre",
        "translations": {"translations": [{"iso_639_1": "fr", "data": {"name": "   "}}]},
    }
    assert _media_from_detail_node(node).title_fr is None


def test_le_logo_francais_passe_devant_l_anglais() -> None:
    node = {
        "id": 1,
        "name": "Une œuvre",
        "images": {
            "logos": [
                {"iso_639_1": "en", "file_path": "/anglais.png", "vote_average": 9},
                {"iso_639_1": "fr", "file_path": "/francais.png", "vote_average": 1},
            ]
        },
    }
    media = _media_from_detail_node(node)
    # La langue tranche avant la note : un logo français moins bien noté
    # reste le bon logo pour une interface française.
    assert media.logo_image_url is not None
    assert media.logo_image_url.endswith("/francais.png")


def test_affiche_localisee_et_fond_sans_texte_passent_devant_les_defauts_tmdb() -> None:
    media = _media_from_detail_node(
        {
            "id": 1,
            "poster_path": "/defaut.jpg",
            "backdrop_path": "/titre.jpg",
            "images": {
                "posters": [
                    {"file_path": "/anglais.jpg", "iso_639_1": "en", "width": 1000, "height": 1500},
                    {
                        "file_path": "/francais.jpg",
                        "iso_639_1": "fr",
                        "width": 1000,
                        "height": 1500,
                    },
                ],
                "backdrops": [
                    {"file_path": "/titre.jpg", "iso_639_1": "fr", "width": 1920, "height": 1080},
                    {"file_path": "/sans-texte.jpg", "width": 1920, "height": 1080},
                    {"file_path": "", "width": 3840, "height": 2160},
                ],
            },
        }
    )

    assert media.cover_image_url and media.cover_image_url.endswith("/francais.jpg")
    assert media.banner_image_url and media.banner_image_url.endswith("/sans-texte.jpg")
    assert [image.file_path for image in media.images if image.kind == "backdrop"] == [
        "/sans-texte.jpg",
        "/titre.jpg",
    ]


def test_fond_uhd_avant_les_votes_et_la_limite_des_variantes() -> None:
    images = [
        {"file_path": f"/{i}.jpg", "width": 1920, "height": 1080, "vote_average": 9}
        for i in range(45)
    ]
    images.extend(
        [
            {"file_path": "/2k.jpg", "width": 2560, "height": 1440},
            {"file_path": "/4k.jpg", "width": 3840, "height": 2160, "iso_639_1": "fr"},
            {"file_path": "/portrait.jpg", "width": 4000, "height": 6000},
        ]
    )
    media = _media_from_detail_node({"id": 1, "images": {"backdrops": images}})
    assert media.banner_image_url == "https://image.tmdb.org/t/p/original/4k.jpg"
    assert media.images[1].file_path == "/2k.jpg"


def test_un_ancien_visuel_tmdb_est_reclasse_sans_perdre_les_images_absentes() -> None:
    anime = Anime(
        canonical_title="Une œuvre",
        cover_image_url="https://image.tmdb.org/t/p/w342/ancienne.jpg",
        banner_image_url="/media/banniere-manuelle.jpg",
        logo_image_url="https://image.tmdb.org/t/p/original/logo.png",
        extra={"images": [{"kind": "logo", "path": "/logo.png"}]},
    )
    media = _media_from_detail_node(
        {
            "id": 1,
            "images": {
                "posters": [{"file_path": "/nouvelle.jpg", "iso_639_1": "fr"}],
                "backdrops": [{"file_path": "/fond.jpg"}],
            },
        }
    )

    assert refresh_automatic_images(anime, media)
    assert anime.cover_image_url == media.cover_image_url
    assert anime.banner_image_url == "/media/banniere-manuelle.jpg"
    assert anime.logo_image_url == "https://image.tmdb.org/t/p/original/logo.png"
    assert {image["kind"] for image in anime.extra["images"]} == {"poster", "backdrop", "logo"}
    assert not refresh_automatic_images(anime, media)
