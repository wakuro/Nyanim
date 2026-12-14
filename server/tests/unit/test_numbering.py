"""Lire les deux numérotations d'un même groupe.

Tsundere-Raws a changé de convention en cours de route. Sur les 1430
publications que nous avons de lui, 1252 portent « SxxExx » et 121 la forme
ancienne « Titre - 36 », sans mention de saison.

La seconde est ambiguë par nature : « - 36 » peut désigner le trente-sixième
épisode d'une saison, ou le trente-sixième de la série entière. Le titre ne
tranche pas. Ce qui tranche, c'est la taille de la première saison : un
nombre qui la dépasse ne peut pas en être un épisode.

En deçà, on garde la lecture littérale. C'est le point important : renverser
la lecture par défaut ferait plus de dégâts que le cas qu'on cherche à
réparer.
"""

from __future__ import annotations

import uuid
from typing import Any

import pytest

from anima.ingestion.parser import default_parser
from anima.ingestion.pipeline import IngestionPipeline

# Quatre saisons de 24, 24, 24 et 24 épisodes : décalages 0, 24, 48, 72.
SAISONS = [(1, 24, 0), (2, 24, 24), (3, 24, 48), (4, 24, 72)]


class SessionSonde:
    """Rend les saisons d'une œuvre sans base de données.

    Deux requêtes seulement traversent ``_resolve_numbering`` : la taille de
    la saison 1, et la liste des décalages par ordre décroissant.
    """

    def __init__(self, saisons: list[tuple[int, int, int]]) -> None:
        self.saisons = saisons

    async def execute(self, stmt: Any) -> Any:
        texte = str(stmt)
        sonde = self

        class Resultat:
            def scalar_one_or_none(self) -> Any:
                # La taille de la saison interrogee, lue dans la requete.
                import re

                trouve = re.search(r"season_number = (\d+)", texte)
                voulue = int(trouve.group(1)) if trouve else 1
                for numero, taille, _ in sonde.saisons:
                    if numero == voulue:
                        return taille
                return None

            def all(self) -> list[tuple[int, int]]:
                # Les décalages, du plus grand au plus petit.
                return sorted(
                    ((n, o) for n, _, o in sonde.saisons),
                    key=lambda couple: couple[1],
                    reverse=True,
                )

        assert "anime_seasons" in texte
        return Resultat()


def _pipeline(saisons: list[tuple[int, int, int]] | None = None) -> IngestionPipeline:
    pipeline = IngestionPipeline.__new__(IngestionPipeline)
    pipeline._session = SessionSonde(saisons if saisons is not None else SAISONS)  # type: ignore[attr-defined]
    return pipeline


async def _ranger(titre: str, saisons: list[tuple[int, int, int]] | None = None) -> tuple[int, int]:
    parsed = default_parser.parse(titre)
    return await _pipeline(saisons)._resolve_numbering(uuid.uuid4(), parsed)


@pytest.mark.asyncio
async def test_le_format_actuel_est_lu_tel_quel() -> None:
    # 1252 des 1430 publications du groupe portent cette forme.
    assert await _ranger(
        "That Time I Got Reincarnated as a Slime S02E12 VOSTFR 1080p WEB "
        "x264 AAC -Tsundere-Raws (CR)"
    ) == (2, 12)


@pytest.mark.asyncio
async def test_un_numero_absolu_retrouve_sa_saison() -> None:
    # Le cas qui rangeait 36 épisodes en saison 1 : le trente-sixième
    # diffusé est le douzième de la saison 2.
    assert await _ranger(
        "[Tsundere-Raws] Tensei Shitara Slime Datta Ken - 36 VOSTFR [CR 1080p].mkv"
    ) == (2, 12)


@pytest.mark.asyncio
async def test_le_dernier_episode_d_une_saison_ne_deborde_pas() -> None:
    # 24 est le dernier de la saison 1, 25 le premier de la saison 2 : c'est
    # la frontière, donc l'endroit où une erreur de comparaison se verrait.
    assert await _ranger("[Tsundere-Raws] Une Oeuvre - 24 VOSTFR [CR 1080p].mkv") == (1, 24)
    assert await _ranger("[Tsundere-Raws] Une Oeuvre - 25 VOSTFR [CR 1080p].mkv") == (2, 1)


@pytest.mark.asyncio
async def test_un_numero_qui_tient_dans_la_saison_reste_litteral() -> None:
    # Rien ne dit que « - 09 » soit absolu, et la lecture littérale est
    # juste dans l'immense majorité des cas.
    assert await _ranger("[Tsundere-Raws] Une Oeuvre - 09 VOSTFR [CR 1080p].mkv") == (1, 9)


@pytest.mark.asyncio
async def test_une_saison_ecrite_dans_le_titre_fait_autorite() -> None:
    # Même si le numéro dépasse la taille de la saison 1 : le groupe a écrit
    # la saison, il n'y a rien à déduire.
    assert await _ranger("Une Oeuvre S03E30 VOSTFR 1080p WEB x264 AAC -Tsundere-Raws") == (3, 30)


@pytest.mark.asyncio
async def test_sans_taille_de_saison_connue_on_ne_devine_pas() -> None:
    # TMDB ne connaît pas toujours le découpage : inventer une saison
    # rangerait l'épisode au hasard, ce qui est pire que de le laisser là.
    assert await _ranger(
        "[Tsundere-Raws] Une Oeuvre - 36 VOSTFR [CR 1080p].mkv", saisons=[]
    ) == (1, 36)


@pytest.mark.asyncio
async def test_une_saison_annoncee_avec_un_numero_absolu() -> None:
    """Le cas qui a rendu la fiche illisible en production.

    « Slime Season 4 - 86 » annonce la saison *et* numérote en absolu. La
    règle précédente disait « une saison écrite fait autorité, rien à
    deviner » — et laissait donc un épisode 86 dans une saison de 24, sans
    titre ni vignette, puisque TMDB n'en décrit aucun.

    La conversion retombe sur la saison 4, celle-là même que le titre
    annonce : c'est le titre qui valide sa propre lecture.
    """
    assert await _ranger(
        "[Doomdos] - That Time I Got Reincarnated as a Slime Season 4 - 86 "
        "[1080p][HEVC x265]"
    ) == (4, 14)


@pytest.mark.asyncio
async def test_une_saison_1_annoncee_ne_bloque_pas_la_conversion() -> None:
    """« S01 » n'est pas une revendication.

    Certains groupes écrivent systématiquement la saison 1 sans suivre le
    découpage : « One Piece S01E717 » désigne le 717e épisode diffusé. Prendre
    ce marqueur au sérieux créait un épisode 717 dans une saison qui en
    compte soixante et un — sans titre ni vignette, alors que le même épisode
    publié par un autre groupe sous « One Piece - 717 » se rangeait, lui,
    correctement.
    """
    assert await _ranger("[NanakoRaws] One Piece S01E086 (FujiTV 1080p HEVC AAC)") == (4, 14)


@pytest.mark.asyncio
async def test_une_conversion_incoherente_ne_deplace_rien() -> None:
    # Si le numéro absolu retombe sur une autre saison que celle annoncée,
    # l'incohérence vient d'ailleurs : on préfère ne rien toucher.
    assert await _ranger("Une Oeuvre Season 2 - 86 VOSTFR 1080p WEB x264") == (2, 86)


@pytest.mark.asyncio
async def test_le_marqueur_ep_explicite_reste_traite() -> None:
    # « EP1211 » annonce lui-même sa numérotation absolue ; il n'a jamais eu
    # besoin de l'inférence, et ne doit pas la subir.
    assert await _ranger("Detective Conan EP0036 VOSTFR 1080p WEB x264 AAC") == (2, 12)
