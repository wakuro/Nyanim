"""Corriger un épisode, et non l'œuvre au travers de lui.

Le clic droit sur un épisode proposait de changer les images et le titre de
la série entière. Ces tests tiennent les trois promesses de la correction
d'épisode : elle atteint tous les champs que l'interface lit, le sélecteur a
toujours quelque chose à proposer, et l'image retenue y est reconnue.
"""

from __future__ import annotations

import pathlib
import tempfile
import uuid
from datetime import date
from typing import Any, ClassVar

from anima.integrations.tmdb import TmdbImage, _stills
from anima.models.override import UserEpisodeOverride
from anima.schemas.catalog import EpisodeOut
from anima.services import episode_override_service
from anima.services.media_store import MediaStore, _empreinte


def _store() -> MediaStore:
    return MediaStore(
        pathlib.Path(tempfile.gettempdir()) / "anima-test-media",
        base_url="/media",
        tmdb_image_url="https://image.tmdb.org/t/p",
    )


def _episode_out(**kw: Any) -> EpisodeOut:
    return EpisodeOut(id=uuid.uuid4(), season_number=1, episode_number=4, **kw)


class _Anime:
    id = uuid.uuid4()
    extra: ClassVar[dict[str, Any]] = {
        "images": [
            {"kind": "poster", "path": "/affiche.jpg"},
            {"kind": "backdrop", "path": "/banniere.jpg"},
        ]
    }


class _Episode:
    id = uuid.uuid4()
    still_image_url = "https://image.tmdb.org/t/p/original/en-place.jpg"
    thumbnail_url = None


def test_la_correction_atteint_chaque_champ_que_l_interface_lit() -> None:
    """Un champ oublié, et l'ancienne valeur passe devant la nouvelle.

    La tuile lit le titre français avant le titre, le résumé français avant
    les deux autres ; la rangée « Continuer à regarder » lit la miniature
    avant la vignette. Corriger un seul champ de chaque paire ne changeait
    rien à l'écran.
    """
    episode = _episode_out(
        title="Old",
        title_fr="Ancien",
        overview_fr="Ancien résumé",
        thumbnail_url="https://tmdb/ancienne.jpg",
        still_image_url="https://tmdb/ancienne.jpg",
        duration_seconds=1440,
    )
    episode_override_service.apply_to(
        episode,
        UserEpisodeOverride(
            user_id=uuid.uuid4(),
            episode_id=episode.id,
            title="Le bon titre",
            synopsis="Le bon résumé",
            air_date=date(2026, 9, 12),
            duration_minutes=23,
            still_image_url="/media/abc.jpg",
        ),
    )

    assert (episode.title, episode.title_fr) == ("Le bon titre", "Le bon titre")
    assert episode.overview_fr == episode.overview == episode.synopsis == "Le bon résumé"
    assert episode.air_date == date(2026, 9, 12)
    assert episode.duration_seconds == 23 * 60
    assert episode.still_image_url == episode.thumbnail_url == "/media/abc.jpg"


def test_un_champ_non_corrige_laisse_passer_le_catalogue() -> None:
    episode = _episode_out(title_fr="Titre TMDB", duration_seconds=1440)
    episode_override_service.apply_to(
        episode,
        UserEpisodeOverride(
            user_id=uuid.uuid4(), episode_id=episode.id, still_image_url="/media/x.jpg"
        ),
    )
    assert episode.title_fr == "Titre TMDB"
    assert episode.duration_seconds == 1440


def test_une_correction_d_episode_vide_se_sait_vide() -> None:
    correction = UserEpisodeOverride(user_id=uuid.uuid4(), episode_id=uuid.uuid4())
    assert correction.is_empty()
    correction.duration_minutes = 0
    # Zéro est une valeur, pas une absence.
    assert not correction.is_empty()


def test_le_selecteur_propose_la_vignette_en_place_meme_sans_tmdb() -> None:
    """TMDB injoignable ne doit pas vider le sélecteur.

    La vignette actuelle est reconstituée depuis le catalogue, et les
    bannières de l'œuvre suivent : un épisode tout juste diffusé n'a souvent
    aucune vignette, et c'est alors tout ce qu'on peut proposer.
    """
    vue = episode_override_service.images_of(
        _Episode(),  # type: ignore[arg-type]
        _Anime(),  # type: ignore[arg-type]
        _store(),
        stills=[],
        override=None,
    )

    assert [(i.kind, i.path) for i in vue.images] == [
        ("still", "/en-place.jpg"),
        ("backdrop", "/banniere.jpg"),
    ]
    assert [i.selected for i in vue.images] == [True, False]
    assert vue.default_still_image_url == _Episode.still_image_url


def test_une_banniere_retenue_est_reconnue_et_la_vignette_n_est_pas_doublee() -> None:
    store = _store()
    stills = [
        TmdbImage(kind="still", file_path="/en-place.jpg", lang=None, width=1920,
                  height=1080, vote_average=5.0, vote_count=1),
        TmdbImage(kind="still", file_path="/autre.jpg", lang=None, width=1920,
                  height=1080, vote_average=4.0, vote_count=1),
    ]
    vue = episode_override_service.images_of(
        _Episode(),  # type: ignore[arg-type]
        _Anime(),  # type: ignore[arg-type]
        store,
        stills=stills,
        override=UserEpisodeOverride(
            user_id=uuid.uuid4(),
            episode_id=_Episode.id,
            still_image_url=store.public_url(f"{_empreinte('/banniere.jpg')}.jpg"),
        ),
    )

    assert [i.path for i in vue.images] == ["/en-place.jpg", "/autre.jpg", "/banniere.jpg"]
    assert [i.selected for i in vue.images] == [False, False, True]
    assert vue.images[0].thumb_url.endswith("/w300/en-place.jpg")


def test_les_vignettes_tmdb_sont_lues_et_classees() -> None:
    vignettes = _stills(
        {
            "stills": [
                {"file_path": "/b.jpg", "iso_639_1": None, "vote_average": 3.0},
                {"file_path": "/a.jpg", "iso_639_1": None, "vote_average": 8.0},
                {"file_path": None},
            ]
        }
    )
    assert [v.file_path for v in vignettes] == ["/a.jpg", "/b.jpg"]
    assert {v.kind for v in vignettes} == {"still"}
