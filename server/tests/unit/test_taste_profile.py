"""Affinité d'une œuvre avec un profil de goût.

Ces tests portent sur les décisions du barème, pas sur des valeurs
arbitraires : ce qui compte est l'**ordre** produit, puisque c'est lui seul
que l'utilisateur perçoit dans une liste.
"""

from __future__ import annotations

import uuid
from types import SimpleNamespace

from anima.services.taste_service import TasteProfile

ACTION = uuid.uuid4()
SURNATUREL = uuid.uuid4()
ROMANCE = uuid.uuid4()
TRANCHE_DE_VIE = uuid.uuid4()


def anime(*genre_ids: uuid.UUID, score: float | None = None, studios: list[str] | None = None):
    """Juste ce que lit `affinity` — pas besoin d'un modèle complet."""
    return SimpleNamespace(
        genres=[SimpleNamespace(id=g, name_fr=str(g)) for g in genre_ids],
        studios=studios or [],
        average_score=score,
    )


def profile(**genre_weights: float) -> TasteProfile:
    mapping = {
        ACTION: genre_weights.get("action", 0.0),
        SURNATUREL: genre_weights.get("surnaturel", 0.0),
        ROMANCE: genre_weights.get("romance", 0.0),
        TRANCHE_DE_VIE: genre_weights.get("tranche_de_vie", 0.0),
    }
    return TasteProfile(
        genre_weights=mapping,
        genre_names={
            ACTION: "Action",
            SURNATUREL: "Surnaturel",
            ROMANCE: "Romance",
            TRANCHE_DE_VIE: "Tranche de vie",
        },
    )


def test_un_genre_aime_bat_un_genre_inconnu():
    p = profile(action=1.0)
    assert p.affinity(anime(ACTION)) > p.affinity(anime(ROMANCE))


def test_un_genre_rejete_passe_sous_zero():
    """Le seuil compte : les sections ne gardent que les scores positifs."""
    p = profile(romance=-1.0)
    assert p.affinity(anime(ROMANCE)) < 0


def test_cocher_deux_genres_aimes_vaut_mieux_qu_un_seul():
    p = profile(action=1.0, surnaturel=1.0)
    assert p.affinity(anime(ACTION, SURNATUREL)) > p.affinity(anime(ACTION))


def test_l_etiquetage_abondant_ne_suffit_pas_a_gagner():
    """La division par la racine du nombre de genres sert exactement à ça.

    Une œuvre qui coche un genre aimé et quatre genres neutres ne doit pas
    dépasser celle qui ne coche que le genre aimé — sinon il suffirait
    d'étiqueter largement pour remonter dans toutes les listes.
    """
    p = profile(action=1.0)
    cible = anime(ACTION)
    bavarde = anime(ACTION, ROMANCE, TRANCHE_DE_VIE, SURNATUREL)
    assert p.affinity(cible) > p.affinity(bavarde)


def test_le_rejet_l_emporte_sur_l_attirance_a_poids_egal():
    """Un mélange aimé/rejeté doit rester en dessous du pur aimé."""
    p = profile(action=1.0, romance=-1.0)
    assert p.affinity(anime(ACTION, ROMANCE)) < p.affinity(anime(ACTION))


def test_la_note_publique_departage_sans_decider():
    """Elle sépare deux œuvres d'affinité égale…"""
    p = profile(action=1.0)
    assert p.affinity(anime(ACTION, score=9.0)) > p.affinity(anime(ACTION, score=5.0))


def test_un_succes_hors_gout_ne_depasse_pas_une_oeuvre_pertinente():
    """…mais ne fait jamais passer un hors-sujet devant un bon candidat."""
    p = profile(action=1.0)
    pertinent = anime(ACTION, score=5.0)
    populaire_hors_sujet = anime(ROMANCE, score=10.0)
    assert p.affinity(pertinent) > p.affinity(populaire_hors_sujet)


def test_profil_vide_ne_classe_rien():
    assert TasteProfile().is_empty
    assert TasteProfile().affinity(anime(ACTION)) == 0.0


def test_les_raisons_ne_citent_que_les_genres_aimes():
    p = profile(action=1.0, romance=-1.0)
    raisons = p.reasons(anime(ACTION, ROMANCE))
    assert raisons == ["Action"]


def test_une_oeuvre_sans_genre_ne_plante_pas():
    p = profile(action=1.0)
    assert p.affinity(anime()) == 0.0
