"""L'heure de diffusion déduite des publications Nyaa.

Nyaa horodate à la minute, mais toujours **après** la diffusion : le temps
de l'encodage et de la mise en ligne. Les relevés d'une même œuvre se
répartissent donc quelques minutes après une heure ronde, et c'est cette
heure ronde que l'utilisateur attend de lire.
"""

from __future__ import annotations

from datetime import UTC, datetime, time

from anima.services.broadcast_clock import MIN_SAMPLES, estimate_broadcast_time


def _at(*heures_minutes: tuple[int, int]) -> list[datetime]:
    """Des publications sur des jours successifs, aux heures données."""
    return [
        datetime(2026, 9, jour, h, m, tzinfo=UTC)
        for jour, (h, m) in enumerate(heures_minutes, start=1)
    ]


def test_quelques_minutes_de_retard_se_lisent_a_l_heure_ronde() -> None:
    # Le cas décrit : 14 h 03, 14 h 07, 14 h 12 → « 14 h ».
    assert estimate_broadcast_time(_at((14, 3), (14, 7), (14, 12))) == time(14, 0)


def test_l_arrondi_va_vers_le_bas_jamais_au_plus_proche() -> None:
    """Le retard de Nyaa est à sens unique.

    Un épisode diffusé à 14 h ne peut pas paraître à 13 h 55 : 14 h 25 se lit
    donc 14 h, là où un arrondi au plus proche dirait 14 h 30 — une demi-heure
    d'avance annoncée sur une diffusion qui n'a pas eu lieu.
    """
    assert estimate_broadcast_time(_at((14, 25), (14, 20), (14, 28))) == time(14, 0)


def test_une_case_a_la_demie_est_reconnue() -> None:
    assert estimate_broadcast_time(_at((16, 33), (16, 35), (16, 41))) == time(16, 30)


def test_une_republication_tardive_ne_deplace_pas_l_heure() -> None:
    """La médiane tient là où une moyenne céderait.

    Un correctif posté six heures plus tard décalerait une moyenne de deux
    heures ; il ne déplace pas la médiane tant que le reste est groupé.
    """
    releves = _at((14, 2), (14, 5), (14, 9), (14, 4), (20, 30))
    assert estimate_broadcast_time(releves) == time(14, 0)


def test_minuit_ne_bascule_pas_a_midi() -> None:
    """Le cadran est circulaire.

    Des relevés à 23 h 50 et 00 h 10 encadrent minuit. Une médiane ordinaire
    répondrait midi — l'exact opposé de l'heure réelle.
    """
    releves = _at((23, 50), (0, 10), (23, 55), (0, 5))
    assert estimate_broadcast_time(releves) in {time(23, 30), time(0, 0)}


def test_sous_le_seuil_on_n_affirme_rien() -> None:
    # Deux points donnent une médiane, pas une habitude.
    assert estimate_broadcast_time(_at((14, 3), (14, 7))) is None
    assert len(_at((14, 3), (14, 7))) < MIN_SAMPLES


def test_aucun_releve_ne_donne_aucune_heure() -> None:
    assert estimate_broadcast_time([]) is None


def test_les_publications_hors_diffusion_sont_ecartees() -> None:
    """Un lot posté longtemps après coup ne dit rien de l'heure de passage."""
    diffusions = [datetime(2026, 9, jour, 0, 0, tzinfo=UTC) for jour in (1, 2, 3)]
    publications = [
        datetime(2026, 9, 1, 14, 4, tzinfo=UTC),
        datetime(2026, 9, 2, 14, 6, tzinfo=UTC),
        datetime(2026, 9, 3, 14, 2, tzinfo=UTC),
        # Rattrapage du mois suivant : à écarter.
        datetime(2026, 10, 20, 3, 0, tzinfo=UTC),
        datetime(2026, 10, 20, 3, 5, tzinfo=UTC),
    ]
    assert estimate_broadcast_time(publications, air_dates=diffusions) == time(14, 0)
