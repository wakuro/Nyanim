"""Corriger une fiche à la main, sans abîmer le catalogue partagé.

Trois choses doivent tenir ensemble : TMDB propose toutes ses illustrations
au choix, la correction se pose par-dessus le catalogue sans y toucher, et
« restaurer » enlève la couche plutôt que d'en écrire une autre.
"""

from __future__ import annotations

import uuid
from typing import Any, ClassVar

from anima.integrations.tmdb import _image_variants, _media_from_detail_node
from anima.models.override import UserAnimeOverride
from anima.schemas.catalog import AnimeCard
from anima.services import override_service
from anima.services.media_store import MediaStore

# Extrait réel d'une réponse TMDB : plusieurs affiches, plusieurs langues.
IMAGES_TMDB: dict[str, Any] = {
    "posters": [
        {"file_path": "/ja.jpg", "iso_639_1": "ja", "width": 2000, "vote_average": 5.0},
        {"file_path": "/fr.jpg", "iso_639_1": "fr", "width": 1000, "vote_average": 5.0},
        {"file_path": "/muet.jpg", "iso_639_1": None, "width": 1500, "vote_average": 9.0},
    ],
    "backdrops": [{"file_path": "/bd.jpg", "iso_639_1": "en", "width": 3840}],
    "logos": [{"file_path": "/logo.png", "iso_639_1": "fr", "width": 800}],
}


def _store() -> MediaStore:
    import pathlib
    import tempfile

    # Le stockage n'est jamais écrit ici : seules ses URLs sont vérifiées.
    return MediaStore(
        pathlib.Path(tempfile.gettempdir()) / "anima-test-media",
        base_url="/media",
        tmdb_image_url="https://image.tmdb.org/t/p",
    )


def test_toutes_les_variantes_sont_retenues_pas_seulement_la_meilleure() -> None:
    """On n'en élisait qu'une ; le choix suppose de les garder toutes."""
    variantes = _image_variants({"images": IMAGES_TMDB})

    chemins = [v.file_path for v in variantes]
    assert chemins == ["/fr.jpg", "/ja.jpg", "/muet.jpg", "/bd.jpg", "/logo.png"]
    assert [v.kind for v in variantes[:3]] == ["poster", "poster", "poster"]
    # Le français passe devant, même moins bien noté et moins large : c'est
    # la langue qui classe d'abord, la qualité ensuite.
    assert variantes[0].lang == "fr"


def test_le_logo_elu_reste_celui_du_classement_par_langue() -> None:
    """Le classement commun ne devait pas changer le logo retenu."""
    media = _media_from_detail_node({"id": 1, "name": "Une Œuvre", "images": IMAGES_TMDB})

    assert media.logo_image_url is not None
    assert media.logo_image_url.endswith("/logo.png")
    assert len(media.images) == 5


def test_une_correction_remplace_le_titre_dans_toutes_les_langues() -> None:
    """Ne corriger que le canonique laissait l'ancien nom resurgir.

    L'affichage préfère le titre français quand il existe, puis le romaji :
    un canonique corrigé seul n'aurait rien changé à l'écran.
    """
    card = AnimeCard(
        id=uuid.uuid4(),
        canonical_title="Victoria of Many Faces",
        title_fr="Victoria aux mille visages",
        title_romaji="Fudatsuki no Kyoko-chan",
        kind="tv",
        status="releasing",
        cover_image_url="https://image.tmdb.org/t/p/original/vieille.jpg",
    )
    override_service.apply_to(
        card,
        UserAnimeOverride(
            user_id=uuid.uuid4(),
            anime_id=card.id,
            title="Victoria",
            cover_image_url="/media/abc.jpg",
        ),
    )

    assert card.canonical_title == "Victoria"
    assert card.title_fr == "Victoria"
    assert card.title_romaji == "Victoria"
    assert card.cover_image_url == "/media/abc.jpg"


def test_un_champ_non_corrige_laisse_passer_le_catalogue() -> None:
    """Un champ nul ne veut pas dire « vide » mais « rien à dire »."""
    card = AnimeCard(
        id=uuid.uuid4(),
        canonical_title="Une Œuvre",
        kind="tv",
        status="releasing",
        cover_image_url="https://tmdb/affiche.jpg",
        banner_image_url="https://tmdb/banniere.jpg",
    )
    override_service.apply_to(
        card,
        UserAnimeOverride(user_id=uuid.uuid4(), anime_id=card.id, cover_image_url="/media/abc.jpg"),
    )

    assert card.cover_image_url == "/media/abc.jpg"
    assert card.banner_image_url == "https://tmdb/banniere.jpg"
    assert card.canonical_title == "Une Œuvre"


def test_une_correction_vide_se_sait_vide() -> None:
    """Restaurer champ par champ finit par ne plus rien laisser.

    La ligne doit alors disparaître : la garder ferait porter à chaque
    lecture du catalogue une jointure qui ne peut plus rien apporter.
    """
    correction = UserAnimeOverride(user_id=uuid.uuid4(), anime_id=uuid.uuid4())
    assert correction.is_empty()

    correction.title = "Un titre"
    assert not correction.is_empty()

    correction.title = None
    assert correction.is_empty()


def test_le_selecteur_distingue_le_choix_de_la_valeur_par_defaut() -> None:
    """Sans quoi « restaurer » serait proposé quand il n'y a rien à faire."""

    class _Anime:
        id = uuid.uuid4()
        extra: ClassVar[dict[str, Any]] = {
            "images": [{"kind": "poster", "path": "/fr.jpg", "lang": "fr"}]
        }
        cover_image_url = "https://tmdb/defaut.jpg"
        banner_image_url = None
        logo_image_url = None

    vue = override_service.images_of(
        _Anime(),  # type: ignore[arg-type]
        _store(),
        override=UserAnimeOverride(
            user_id=uuid.uuid4(), anime_id=_Anime.id, cover_image_url="/media/abc.jpg"
        ),
    )

    assert vue.cover_image_url == "/media/abc.jpg"
    assert vue.default_cover_image_url == "https://tmdb/defaut.jpg"
    # Miniature et original ne se confondent pas : on ne télécharge pas
    # quarante affiches en pleine résolution pour en faire choisir une.
    assert vue.images[0].thumb_url.endswith("/w342/fr.jpg")
    assert vue.images[0].full_url.endswith("/original/fr.jpg")


def test_une_variante_mal_formee_est_ignoree_plutot_que_fatale() -> None:
    """``extra`` est du JSON : rien de ce qu'on y range n'est garanti."""

    class _Anime:
        id = uuid.uuid4()
        extra: ClassVar[dict[str, Any]] = {
            "images": [{"kind": "inconnu", "path": "/x.jpg"}, {"path": None}, "bruit"]
        }
        cover_image_url = None
        banner_image_url = None
        logo_image_url = None

    vue = override_service.images_of(_Anime(), _store(), override=None)  # type: ignore[arg-type]
    assert vue.images == []


def test_le_synopsis_corrige_atteint_la_fiche() -> None:
    """Le champ ne s'appelle pas partout pareil, et la vignette ne l'a pas.

    La fiche expose ``synopsis`` ; la première version n'écrivait que dans
    ``synopsis_fr``, nom emprunté à un autre schéma — le synopsis corrigé
    n'atteignait donc jamais le seul écran qui l'affiche. La vignette, elle,
    n'a aucun de ces champs : lui en poser un ferait lever Pydantic.
    """
    from anima.schemas.catalog import AnimeDetail

    correction = UserAnimeOverride(
        user_id=uuid.uuid4(), anime_id=uuid.uuid4(), synopsis="Un résumé à nous."
    )

    fiche = AnimeDetail(
        id=correction.anime_id,
        canonical_title="Une Œuvre",
        kind="tv",
        status="releasing",
        synopsis="Le résumé de TMDB.",
    )
    override_service.apply_to(fiche, correction)
    assert fiche.synopsis == "Un résumé à nous."

    vignette = AnimeCard(
        id=correction.anime_id,
        canonical_title="Une Œuvre",
        kind="tv",
        status="releasing",
    )
    override_service.apply_to(vignette, correction)  # ne doit pas lever
    assert not hasattr(vignette, "synopsis")


def test_une_correction_couvre_toute_la_fiche_pas_seulement_le_titre() -> None:
    """Trois champs sur trente, c'était trop peu pour être utile.

    Corriger une année, un studio ou un nombre d'épisodes obligeait à passer
    par la base. Ces champs se recopient tels quels quand la réponse les
    possède — et **seulement** dans ce cas : poser un champ absent sur un
    modèle Pydantic lève.
    """
    from datetime import date

    from anima.schemas.catalog import AnimeDetail

    correction = UserAnimeOverride(
        user_id=uuid.uuid4(),
        anime_id=uuid.uuid4(),
        tagline="Une accroche à nous.",
        kind="movie",
        status="finished",
        season_year=2019,
        season_name="summer",
        end_date=date(2019, 9, 30),
        number_of_episodes=13,
        episode_run_time=24,
        average_score=88.5,
        studios=["Bones"],
        genres=["Action", "Science-fiction"],
        color_hex="#3366FF",
    )

    fiche = AnimeDetail(
        id=correction.anime_id,
        canonical_title="Une Œuvre",
        kind="tv",
        status="releasing",
        season_year=2026,
        number_of_episodes=99,
        studios=["Studio Faux"],
    )
    override_service.apply_to(fiche, correction)

    assert fiche.kind == "movie"
    assert fiche.status == "finished"
    assert fiche.season_year == 2019
    assert fiche.season_name == "summer"
    assert fiche.number_of_episodes == 13
    assert fiche.studios == ["Bones"]
    assert fiche.average_score == 8.85
    assert fiche.color_hex == "#3366FF"
    assert fiche.tagline == "Une accroche à nous."
    assert fiche.last_air_date == date(2019, 9, 30)
    # La durée est un entier chez nous, une liste chez TMDB.
    assert fiche.episode_run_time == [24]
    # Les genres sont une relation partagée : on les remplace dans la
    # réponse, jamais dans la table.
    assert [g.name_fr for g in fiche.genres] == ["Action", "Science-fiction"]
    assert [g.slug for g in fiche.genres] == ["action", "science-fiction"]


def test_une_vignette_ignore_les_champs_qu_elle_n_a_pas() -> None:
    """Poser un champ absent sur un modèle Pydantic lève — donc on vérifie."""
    correction = UserAnimeOverride(
        user_id=uuid.uuid4(),
        anime_id=uuid.uuid4(),
        tagline="Une accroche.",
        studios=["Bones"],
        season_year=2019,
    )
    vignette = AnimeCard(
        id=correction.anime_id,
        canonical_title="Une Œuvre",
        kind="tv",
        status="releasing",
    )

    override_service.apply_to(vignette, correction)  # ne doit pas lever
    assert vignette.season_year == 2019


def test_l_image_retenue_est_reconnue_une_fois_rapatriee() -> None:
    """Le sélecteur restait figé après chaque clic.

    L'image retenue est copiée chez nous sous un nom tiré d'une empreinte du
    chemin TMDB. L'interface cherchait le nom de fichier TMDB dans cette
    URL — il n'y figure jamais —, si bien qu'aucune vignette ne passait pour
    sélectionnée après un choix. C'est au serveur, qui connaît l'empreinte,
    de le dire.
    """
    from anima.services.media_store import _empreinte

    class _Anime:
        id = uuid.uuid4()
        extra: ClassVar[dict[str, Any]] = {
            "images": [
                {"kind": "poster", "path": "/fr.jpg"},
                {"kind": "poster", "path": "/ja.jpg"},
                {"kind": "backdrop", "path": "/bd.jpg"},
            ]
        }
        cover_image_url = "https://image.tmdb.org/t/p/original/fr.jpg"
        banner_image_url = "https://image.tmdb.org/t/p/original/bd.jpg"
        logo_image_url = None

    store = _store()
    avant = override_service.images_of(_Anime(), store, override=None)  # type: ignore[arg-type]
    assert [i.selected for i in avant.images] == [True, False, True]

    copie = store.public_url(f"{_empreinte('/ja.jpg')}.jpg")
    apres = override_service.images_of(
        _Anime(),  # type: ignore[arg-type]
        store,
        override=UserAnimeOverride(user_id=uuid.uuid4(), anime_id=_Anime.id, cover_image_url=copie),
    )
    # L'affiche choisie est cochée, l'ancienne ne l'est plus, et la bannière
    # — qu'on n'a pas touchée — le reste.
    assert [i.selected for i in apres.images] == [False, True, True]


def test_une_url_etrangere_n_est_la_copie_de_rien() -> None:
    store = _store()
    assert not store.is_copy_of(None, "/fr.jpg")
    assert not store.is_copy_of("/media/0123456789abcdef.jpg", "/fr.jpg")
    assert store.is_copy_of("https://image.tmdb.org/t/p/w780/fr.jpg", "/fr.jpg")
    assert store.tmdb_path("https://image.tmdb.org/t/p/original/fr.jpg") == "/fr.jpg"
    assert store.tmdb_path("/media/abc.jpg") is None
