"""Les épisodes annoncés mais pas encore diffusés.

TMDB décrit une saison entière dès son annonce. La fiche affichait donc des
épisodes à venir, qu'aucune source ne porte et que l'utilisateur ne peut ni
lire ni attendre autrement qu'en revenant voir.
"""

from __future__ import annotations

import uuid
from datetime import timedelta

from anima.core.clock import utcnow
from anima.models.catalog import Episode
from anima.services.catalog_service import _is_out


def _episode(jours: int | None) -> Episode:
    """Un épisode diffusé il y a ``jours`` jours ; négatif pour l'avenir."""
    air = None if jours is None else utcnow().date() - timedelta(days=jours)
    return Episode(id=uuid.uuid4(), season_number=1, episode_number=1, air_date=air)


def test_un_episode_deja_diffuse_s_affiche() -> None:
    assert _is_out(_episode(3), {})


def test_un_episode_diffuse_aujourd_hui_s_affiche() -> None:
    assert _is_out(_episode(0), {})


def test_un_episode_a_venir_est_masque() -> None:
    assert not _is_out(_episode(-7), {})


def test_une_source_existante_l_emporte_sur_la_date() -> None:
    """Une date TMDB erronée ne doit pas cacher un épisode disponible."""
    episode = _episode(-7)
    assert _is_out(episode, {episode.id: [object()]})  # type: ignore[dict-item]


def test_une_date_absente_n_est_pas_une_date_future() -> None:
    # Beaucoup d'œuvres anciennes n'en portent aucune : les écarter viderait
    # leur fiche entière.
    assert _is_out(_episode(None), {})
