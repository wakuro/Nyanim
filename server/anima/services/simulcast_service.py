"""Planning des œuvres en diffusion.

Sert ``GET /api/simulcast`` : une liste triée par prochaine diffusion, avec
une **heure exacte** plutôt qu'une date. Avant cette route, le client ne
pouvait reconstruire un calendrier qu'à partir des œuvres déjà ouvertes une
fois dans son cache local — jamais du catalogue entier, et jamais avec plus
de précision qu'un jour.

Cache dédié, plus court que celui de la page d'accueil (15 min contre 1 h) :
une date de diffusion qui traîne du retard se voit immédiatement sur un
planning, alors que le Top 10 du mois tolère très bien d'être figé une heure.
"""

from __future__ import annotations

import uuid
from collections import defaultdict
from datetime import datetime, time, timedelta

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from anima.core.clock import utcnow
from anima.core.config import Settings
from anima.db.types import AnimeStatus
from anima.models.catalog import Anime, Episode
from anima.models.release import Release
from anima.schemas.catalog import AnimeCard, SimulcastEntry, SimulcastResponse
from anima.services.broadcast_clock import estimate_broadcast_time
from anima.services.cache import CacheService

SIMULCAST_NAMESPACE = "simulcast"

#: Profondeur des relevés. Une grille change de case entre deux saisons :
#: remonter plus loin ferait cohabiter l'ancienne habitude et la nouvelle,
#: et la médiane trancherait entre deux vérités successives.
LOOKBACK = timedelta(days=120)


class SimulcastService:
    def __init__(self, session: AsyncSession, cache: CacheService, settings: Settings) -> None:
        self._session = session
        self._cache = cache
        self._settings = settings

    async def get_simulcast(self) -> SimulcastResponse:
        key = await self._cache.versioned_key(SIMULCAST_NAMESPACE, "anonymous")
        payload = await self._cache.get_or_set(
            key, self._build_payload, ttl=self._settings.cache_simulcast_ttl_seconds
        )
        return SimulcastResponse.model_validate(payload)

    async def _build_payload(self) -> dict[str, object]:
        # ``next_airing_at IS NOT NULL`` exclut les œuvres RELEASING dont
        # TMDB n'a pas (encore, ou plus — pause de production) de date :
        # les lister sans date romprait le tri et n'aiderait personne.
        # Pas de JSONB d'illustrations ni de chargement des genres par œuvre.
        stmt = (
            select(*(getattr(Anime, field) for field in AnimeCard.model_fields))
            .where(Anime.status == AnimeStatus.RELEASING, Anime.next_airing_at.is_not(None))
            .order_by(Anime.next_airing_at.asc())
        )
        animes = (await self._session.execute(stmt)).all()
        heures = await self._broadcast_times([a.id for a in animes])

        schedule: list[SimulcastEntry] = []
        for anime in animes:
            airs_at = anime.next_airing_at
            if airs_at is None:  # pragma: no cover - écarté par la requête
                continue
            heure = heures.get(anime.id)
            if heure is not None:
                # TMDB ne donne qu'une date ; l'heure qu'il y accole est une
                # convention, pas une observation. Celle déduite des sorties
                # passées la remplace.
                airs_at = airs_at.replace(hour=heure.hour, minute=heure.minute, second=0)
            schedule.append(
                SimulcastEntry(
                    anime=AnimeCard.model_validate(anime),
                    airs_at=airs_at,
                    episode_number=anime.next_airing_episode,
                    time_is_estimated=heure is not None,
                )
            )
        schedule.sort(key=lambda entry: entry.airs_at)

        return SimulcastResponse(
            generated_at=utcnow(),
            items=[entry.anime for entry in schedule],
            schedule=schedule,
        ).model_dump(mode="json")

    async def _broadcast_times(self, anime_ids: list[uuid.UUID]) -> dict[uuid.UUID, time]:
        """L'heure de passage observée, par œuvre.

        Une seule requête pour tout le planning : interroger œuvre par œuvre
        ferait une centaine d'allers-retours pour une page qui doit s'ouvrir
        d'un coup.
        """
        if not anime_ids:
            return {}

        stmt = (
            select(Episode.anime_id, Release.published_at)
            .join(Release, Release.episode_id == Episode.id)
            .where(
                Episode.anime_id.in_(anime_ids),
                Release.published_at.is_not(None),
                Release.published_at >= utcnow() - LOOKBACK,
            )
        )
        releves: dict[uuid.UUID, list[datetime]] = defaultdict(list)
        for anime_id, published_at in (await self._session.execute(stmt)).all():
            releves[anime_id].append(published_at)

        heures: dict[uuid.UUID, time] = {}
        for anime_id, stamps in releves.items():
            if (heure := estimate_broadcast_time(stamps)) is not None:
                heures[anime_id] = heure
        return heures
