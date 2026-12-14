"""Les genres arrivent bien jusqu'à la base.

Ils n'y sont jamais arrivés : le matcher recopiait leurs libellés dans
``extra`` et s'arrêtait là. La table de liaison ``anime_genres`` est donc
restée vide pour tout le catalogue — aucune fiche n'affichait de genre, et le
calcul d'affinité de ``TasteService``, qui pèse d'abord les genres, travaillait
sur des listes vides sans jamais s'en plaindre.

Le partage des rôles que ces mesures fixent : TMDB fournit le libellé
français, parce que c'est lui qui traduit ; notre référentiel fournit le slug
et le nom anglais, parce qu'eux ne doivent pas bouger.
"""

from __future__ import annotations

from anima.integrations.tmdb import _media_from_detail_node
from anima.integrations.tmdb_genres import ANIMATION_ID, TMDB_GENRES, slug_and_english


def test_les_identifiants_de_genre_survivent_a_la_lecture() -> None:
    node = {
        "id": 1,
        "name": "Une œuvre",
        # Libellés tels que TMDB les rend en fr-FR.
        "genres": [
            {"id": 16, "name": "Animation"},
            {"id": 10765, "name": "Science-Fiction & Fantastique"},
        ],
    }
    media = _media_from_detail_node(node)

    assert [g.tmdb_id for g in media.genres_meta] == [16, 10765]
    assert [g.name for g in media.genres_meta] == [
        "Animation",
        "Science-Fiction & Fantastique",
    ]
    # L'ancienne liste de noms reste alimentée : c'est elle qui sert au
    # filtre « Animation » du matcher.
    assert media.genres == ["Animation", "Science-Fiction & Fantastique"]


def test_un_genre_sans_identifiant_est_ignore() -> None:
    node = {"id": 1, "name": "Une œuvre", "genres": [{"name": "Animation"}]}
    assert _media_from_detail_node(node).genres_meta == []


def test_le_referentiel_donne_slug_et_anglais() -> None:
    assert slug_and_english(10765) == ("sci-fi-fantasy", "Sci-Fi & Fantasy")
    assert slug_and_english(ANIMATION_ID) == ("animation", "Animation")


def test_un_genre_inconnu_ne_recoit_pas_de_slug_invente() -> None:
    # Lui en fabriquer un le dupliquerait dès que le référentiel apprendrait
    # son vrai slug.
    assert slug_and_english(999_999) is None


def test_les_slugs_du_referentiel_sont_uniques() -> None:
    # Le slug est la clé d'unicité en base : deux identifiants TMDB qui le
    # partageraient écraseraient silencieusement le libellé l'un de l'autre.
    slugs = [slug for slug, _ in TMDB_GENRES.values()]
    assert len(slugs) == len(set(slugs))
