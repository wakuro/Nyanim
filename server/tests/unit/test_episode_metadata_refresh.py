"""Un épisode déjà connu doit pouvoir gagner un résumé, jamais en perdre un.

TMDB publie le titre d'un épisode des semaines avant sa diffusion, mais son
résumé et son image seulement autour de la date de sortie. Une saison
n'était pourtant importée qu'une fois, à la découverte de l'œuvre : les
épisodes à venir y entraient en « Épisode 22 », sans résumé ni vignette, et
le restaient — y compris le jour de leur diffusion, précisément quand on
cherche à les regarder. Trois mille épisodes déjà diffusés étaient dans ce
cas.

Revenir sur une saison implique de réécrire des lignes existantes. D'où le
soin apporté ici : le second passage doit **compléter** le premier, jamais
l'écraser d'un vide.
"""

from __future__ import annotations

import uuid
from typing import Any

import pytest
from sqlalchemy.dialects import postgresql

from anima.ingestion.matcher import AnimeMatcher


class _SessionSonde:
    """Retient l'ordre SQL au lieu de l'exécuter."""

    def __init__(self) -> None:
        self.statements: list[Any] = []

    async def execute(self, statement: Any, *args: Any, **kwargs: Any) -> None:
        self.statements.append(statement)


class _EpisodeTmdb:
    def __init__(self, **kwargs: Any) -> None:
        self.episode_number = kwargs.get("episode_number", 1)
        self.name = kwargs.get("name")
        self.overview = kwargs.get("overview")
        self.still_path = kwargs.get("still_path")
        self.air_date = kwargs.get("air_date")
        self.vote_average = kwargs.get("vote_average")
        self.vote_count = kwargs.get("vote_count")


def _matcher(session: _SessionSonde) -> AnimeMatcher:
    return AnimeMatcher(session, None, None)  # type: ignore[arg-type]


async def _sql(episode: _EpisodeTmdb) -> str:
    session = _SessionSonde()
    await _matcher(session).upsert_tmdb_episode(uuid.uuid4(), 4, episode)
    statement = session.statements[-1]
    return str(statement.compile(dialect=postgresql.dialect()))


@pytest.mark.asyncio
async def test_un_second_passage_ne_peut_pas_effacer_un_resume() -> None:
    # Le cœur du correctif : sans `coalesce`, un passage de TMDB muet sur le
    # résumé remplaçait par NULL celui qu'un passage précédent avait obtenu.
    sql = await _sql(_EpisodeTmdb(episode_number=21, name="Chronoa la Brave"))

    assert "ON CONFLICT" in sql
    for colonne in ("synopsis", "still_image_url", "title", "air_date"):
        assert f"coalesce(excluded.{colonne}, episodes.{colonne})" in sql.lower(), (
            f"{colonne} peut encore être effacée par un vide"
        )


@pytest.mark.asyncio
async def test_le_resume_arrive_quand_tmdb_le_publie() -> None:
    # Le jour de la diffusion, TMDB complète la fiche : c'est ce passage-là
    # qui doit désormais avoir lieu.
    session = _SessionSonde()
    await _matcher(session).upsert_tmdb_episode(
        uuid.uuid4(),
        4,
        _EpisodeTmdb(
            episode_number=21,
            name="Chronoa la Brave – Partie 2",
            overview="Rimuru affronte…",
            still_path="/image.jpg",
            air_date="2026-09-04",
        ),
    )

    valeurs = session.statements[-1].compile().params
    assert valeurs["synopsis"] == "Rimuru affronte…"
    assert valeurs["still_image_url"] == "https://image.tmdb.org/t/p/original/image.jpg"
    assert str(valeurs["air_date"]) == "2026-09-04"


@pytest.mark.asyncio
async def test_une_date_illisible_ne_fait_pas_echouer_la_saison() -> None:
    # TMDB rend parfois une chaîne vide ou tronquée. Refuser la ligne entière
    # priverait toute la saison de ses résumés pour un champ accessoire.
    session = _SessionSonde()
    await _matcher(session).upsert_tmdb_episode(
        uuid.uuid4(), 4, _EpisodeTmdb(episode_number=22, air_date="pas une date")
    )
    assert session.statements[-1].compile().params["air_date"] is None
