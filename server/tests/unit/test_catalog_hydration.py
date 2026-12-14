"""Complétion des fiches à la demande : quand la déclencher, et à quel prix.

Le point à protéger n'est pas qu'une fiche incomplète soit complétée — c'est
qu'elle ne le soit pas *à chaque ouverture*. Les conditions de déclenchement
(« moins d'épisodes que n'en annonce TMDB », « moins de la moitié ont un
lien ») restent vraies indéfiniment pour toute œuvre que personne n'a
intégralement publiée, c'est-à-dire la majorité du catalogue. Sans le délai
testé ici, chaque ouverture relancerait plusieurs dizaines de secondes de
travail pour le même résultat vide.
"""

from __future__ import annotations

import uuid
from datetime import timedelta
from typing import Any

import pytest

from anima.core.clock import utcnow
from anima.models.catalog import Anime, Episode
from anima.services.catalog_service import HYDRATE_COOLDOWN, CatalogService


def _anime(**kwargs: Any) -> Anime:
    return Anime(id=uuid.uuid4(), **kwargs)


def _episodes(count: int) -> list[Episode]:
    return [
        Episode(id=uuid.uuid4(), season_number=1, episode_number=i) for i in range(1, count + 1)
    ]


def _service(calls: list[tuple[Any, ...]] | None = None) -> CatalogService:
    async def enqueue(*args: Any) -> None:
        if calls is not None:
            calls.append(args)

    return CatalogService(None, enqueue=None if calls is None else enqueue)  # type: ignore[arg-type]


# ── Ce qui déclenche ───────────────────────────────────────────────────────
def test_une_fiche_sans_episode_est_a_completer() -> None:
    assert _service()._needs_hydration(_anime(tmdb_id=1), [], {})


def test_une_fiche_moins_fournie_que_tmdb_est_a_completer() -> None:
    anime = _anime(tmdb_id=1, number_of_episodes=24)
    episodes = _episodes(12)
    assert _service()._needs_hydration(anime, episodes, {e.id: [object()] for e in episodes})


def test_des_episodes_sans_lien_declenchent_aussi() -> None:
    """Avoir la fiche TMDB complète ne dit rien de la disponibilité."""
    anime = _anime(tmdb_id=1, number_of_episodes=12)
    episodes = _episodes(12)
    covered = {e.id: [object()] for e in episodes[:3]}
    assert _service()._needs_hydration(anime, episodes, covered)


def test_une_fiche_complete_ne_declenche_rien() -> None:
    anime = _anime(tmdb_id=1, number_of_episodes=12)
    episodes = _episodes(12)
    assert not _service()._needs_hydration(anime, episodes, {e.id: [object()] for e in episodes})


def test_quelques_episodes_sans_lien_ne_suffisent_pas() -> None:
    """Deux manquants sur douze : rien à gagner à ré-explorer."""
    anime = _anime(tmdb_id=1, number_of_episodes=12)
    episodes = _episodes(12)
    covered = {e.id: [object()] for e in episodes[:10]}
    assert not _service()._needs_hydration(anime, episodes, covered)


def test_une_oeuvre_sans_tmdb_reste_eligible_par_ses_liens() -> None:
    """Le manque de liens se constate sans TMDB."""
    assert _service()._needs_hydration(_anime(tmdb_id=None), [], {})


# ── Ce qui est réellement enfilé ───────────────────────────────────────────
@pytest.mark.asyncio
async def test_une_fiche_jamais_completee_est_enfilee() -> None:
    calls: list[tuple[Any, ...]] = []
    anime = _anime(tmdb_id=1, hydrated_at=None)
    await _service(calls)._request_hydration(anime)
    assert calls == [("hydrate_anime", anime.id)]


@pytest.mark.asyncio
async def test_une_fiche_completee_a_l_instant_n_est_pas_reenfilee() -> None:
    calls: list[tuple[Any, ...]] = []
    anime = _anime(tmdb_id=1, hydrated_at=utcnow() - timedelta(minutes=5))
    await _service(calls)._request_hydration(anime)
    assert calls == []


@pytest.mark.asyncio
async def test_le_delai_ecoule_rouvre_le_droit() -> None:
    calls: list[tuple[Any, ...]] = []
    anime = _anime(tmdb_id=1, hydrated_at=utcnow() - HYDRATE_COOLDOWN - timedelta(minutes=1))
    await _service(calls)._request_hydration(anime)
    assert calls == [("hydrate_anime", anime.id)]


@pytest.mark.asyncio
async def test_sans_file_la_fiche_est_servie_quand_meme() -> None:
    """Redis absent : on ne complète pas, on ne casse pas non plus."""
    await _service()._request_hydration(_anime(tmdb_id=1))


@pytest.mark.asyncio
async def test_une_file_en_panne_ne_remonte_pas_dans_la_reponse() -> None:
    async def enqueue(*_args: Any) -> None:
        raise ConnectionError("redis injoignable")

    service = CatalogService(None, enqueue=enqueue)  # type: ignore[arg-type]
    await service._request_hydration(_anime(tmdb_id=1))
