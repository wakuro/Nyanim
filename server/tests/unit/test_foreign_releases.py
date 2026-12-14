"""Hors du groupe de référence, seul le français entre au catalogue.

Le repli mondial est nécessaire — un groupe ne publie pas tout — mais Nyaa
rend alors des raws japonaises, des sous-titres anglais, espagnols, chinois.
Les ajouter au catalogue remplirait le sélecteur de source de pistes qu'on ne
comprend pas, pour un gain nul.

Le plancher est le VOSTFR, le plafond le MULTI. Entre les deux, tout ce qui
parle français convient.
"""

from __future__ import annotations

import pytest

from anima.workers.tasks.ingestion_tasks import _porte_du_francais

ACCEPTES = [
    "[Tsundere-Raws] Une Œuvre - 12 VOSTFR [CR 1080p].mkv",
    "Une Oeuvre S01E12 SUBFRENCH 1080p CR WEB-DL AAC2.0 x264-Groupe (VOSTFR)",
    "Une Oeuvre S01 MULTi 1080p NF WEB-DL DDP5.1 x264-Groupe (VF, VOSTFR)",
    "Une Oeuvre S01E12 FRENCH 1080p WEB x264-Groupe",
]

REFUSES = [
    # Aucun sous-titre : la piste est japonaise et rien ne la traduit.
    "[Group] Une Oeuvre - 12 RAW [1080p]",
    # Sous-titres anglais : lisible, mais pas ici.
    "[Erai-raws] Une Oeuvre - 12 [1080p][Multiple Subtitle][ENG]",
    "[SubsPlease] Une Oeuvre - 12 (1080p) [ABCD1234]",
    "[AnKSubs] Una Obra - 04 [1080p] (Sub. Espanol)",
]


@pytest.mark.parametrize("titre", ACCEPTES)
def test_ce_qui_parle_francais_entre(titre: str) -> None:
    assert _porte_du_francais(titre), titre


@pytest.mark.parametrize("titre", REFUSES)
def test_ce_qui_ne_parle_pas_francais_reste_dehors(titre: str) -> None:
    assert not _porte_du_francais(titre), titre


def test_un_titre_illisible_est_refuse_plutot_que_suppose() -> None:
    """Dans le doute, ne pas encombrer le sélecteur vaut mieux que d'y
    glisser une piste qu'on ne comprendra pas."""
    assert not _porte_du_francais("")
    assert not _porte_du_francais("[1080p][x264]")
