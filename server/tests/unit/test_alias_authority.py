"""Le titre principal fait autorité sur les synonymes.

Ce qui s'est passé en production, dans l'ordre.

Judas et Trix closent chacune de leurs publications par « (Weekly) ». Le
parseur ne connaissait pas cette étiquette et la rangeait parmi les
synonymes ; les synonymes deviennent des alias ; une œuvre s'est donc appelée
« Weekly ».

À partir de là, toute publication portant la même étiquette — quelle que soit
la série — avait « weekly » parmi ses clés de rapprochement. Et comme la
recherche d'alias faisait un ``IN (...)`` suivi d'un ``first()``, la base
rendait la ligne qu'elle voulait : le synonyme parasite gagnait aussi souvent
que le vrai titre.

Six séries ont ainsi basculé sous une septième, avec quatre cent trente-neuf
publications.

Deux verrous, mesurés ici séparément parce qu'ils protègent à deux étages
différents : l'étiquette ne doit plus devenir un synonyme, et un synonyme ne
doit plus primer sur le titre principal.
"""

from __future__ import annotations

import uuid
from typing import Any

import pytest

from anima.ingestion.matcher import AnimeMatcher
from anima.ingestion.normalize import is_technical_tag, normalize_title
from anima.ingestion.parser import default_parser

TITRE_JUDAS = (
    "[Judas] Youjo Senki (Saga of Tanya the Evil) - S02E03 "
    "[1080p][HEVC x265 10bit][Multi-Subs] (Weekly)"
)


def test_la_cadence_de_publication_n_est_pas_un_titre() -> None:
    # La mention la plus partagée du flux : présente sur toutes les séries
    # d'un même groupe, donc la plus dangereuse en synonyme.
    assert is_technical_tag("Weekly")
    assert is_technical_tag("weekly")
    for autre in ("Daily", "Monthly", "Ongoing", "Airing", "Seasonal"):
        assert is_technical_tag(autre), autre


def test_l_etiquette_ne_rejoint_plus_les_synonymes() -> None:
    parsed = default_parser.parse(TITRE_JUDAS)

    assert parsed.work_title == "Youjo Senki"
    # Le vrai titre alternatif, lui, doit rester.
    assert "Saga of Tanya the Evil" in parsed.synonyms
    assert not any("weekly" in s.lower() for s in parsed.synonyms)


def test_le_titre_principal_ouvre_la_liste_des_cles() -> None:
    parsed = default_parser.parse(TITRE_JUDAS)
    assert parsed.match_candidates[0] == normalize_title("Youjo Senki")


class SessionAlias:
    """Rend des alias sans base : ceux qu'on lui donne, dans le désordre.

    Le désordre est le sujet même de la mesure — c'est ce que faisait la
    base, et ce sur quoi le rapprochement s'appuyait à tort.
    """

    def __init__(self, alias: dict[str, uuid.UUID]) -> None:
        self.alias = alias

    async def execute(self, stmt: Any) -> Any:
        alias = self.alias

        class Ligne:
            def __init__(self, nom: str, anime_id: uuid.UUID) -> None:
                self.normalized_title = nom
                self.anime_id = anime_id
                self.season_number = None

        class Resultat:
            def all(self) -> list[Ligne]:
                # Volontairement inversé : si le rapprochement se contentait
                # de la première ligne, il prendrait le synonyme.
                return [Ligne(n, a) for n, a in reversed(list(alias.items()))]

        return Resultat()


@pytest.mark.asyncio
async def test_un_synonyme_ne_prime_pas_sur_le_titre_principal() -> None:
    tanya = uuid.uuid4()
    victoria = uuid.uuid4()
    parsed = default_parser.parse(TITRE_JUDAS)

    matcher = AnimeMatcher.__new__(AnimeMatcher)
    matcher._session = SessionAlias(
        {
            normalize_title("Youjo Senki"): tanya,
            # L'alias parasite, tel qu'il existait en base.
            normalize_title("Saga of Tanya the Evil"): tanya,
            normalize_title("Weekly"): victoria,
        }
    )

    trouve = await matcher._lookup_alias(parsed)
    assert trouve is not None
    assert trouve[0] == tanya


@pytest.mark.asyncio
async def test_un_synonyme_decide_quand_le_titre_principal_est_inconnu() -> None:
    # Le titre principal reste prioritaire, pas exclusif : un synonyme sert
    # encore quand lui seul est connu.
    tanya = uuid.uuid4()
    parsed = default_parser.parse(TITRE_JUDAS)

    matcher = AnimeMatcher.__new__(AnimeMatcher)
    matcher._session = SessionAlias({normalize_title("Saga of Tanya the Evil"): tanya})

    trouve = await matcher._lookup_alias(parsed)
    assert trouve is not None
    assert trouve[0] == tanya
