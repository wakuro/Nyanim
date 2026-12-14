"""Recommandations personnalisées.

Approche volontairement simple et explicable : on part des genres réellement
visionnés par l'utilisateur et on écarte ce qu'il a déjà vu. Un modèle de
filtrage collaboratif serait meilleur à grande échelle, mais il n'a rien à
recommander tant que la base d'usage est vide — et il ne sait pas expliquer
ses choix, alors que la réponse ici porte une raison affichable.
"""

from __future__ import annotations

import uuid
from datetime import timedelta

from sqlalchemy import and_, desc, func, or_, select
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import defer

from anima.core.clock import utcnow
from anima.core.config import Settings
from anima.db.types import AnimeStatus, WatchStatus
from anima.models.catalog import Anime, Genre, anime_genres
from anima.models.sync import UserAnimeState
from anima.schemas.catalog import AnimeCard, RecommendationsResponse
from anima.services.cache import CacheService
from anima.services.taste_service import TasteProfile, TasteService


class RecommendationService:
    def __init__(self, session: AsyncSession, cache: CacheService, settings: Settings) -> None:
        self._session = session
        self._cache = cache
        self._settings = settings

    async def for_user(self, user_id: uuid.UUID, *, limit: int = 20) -> RecommendationsResponse:
        key = f"reco:{user_id}"
        payload = await self._cache.get_or_set(
            key,
            lambda: self._build(user_id, limit),
            ttl=self._settings.cache_reco_ttl_seconds,
        )
        return RecommendationsResponse.model_validate(payload)

    async def _from_profile(self, profile: TasteProfile, limit: int) -> dict[str, object]:
        """Classe le catalogue par affinité, et dit pourquoi.

        Le tri se fait en Python parce que le score dépend d'un profil, pas
        d'une colonne : aucune expression SQL ne peut l'exprimer. La fenêtre
        est donc bornée par la popularité — assez large pour que le goût ait
        de quoi choisir, assez étroite pour ne pas trier le catalogue entier
        à chaque appel.
        """
        stmt = select(Anime).options(defer(Anime.extra))
        if profile.known_anime_ids:
            stmt = stmt.where(Anime.id.notin_(profile.known_anime_ids))
        stmt = stmt.order_by(desc(func.coalesce(Anime.external_popularity, 0))).limit(400)

        candidates = (await self._session.execute(stmt)).scalars().all()
        scored = [(profile.affinity(a), a) for a in candidates]
        # Affinité négative = proche de ce qui a été rejeté. On préfère une
        # liste plus courte à une suggestion qu'on sait mauvaise.
        keep = [a for score, a in sorted(scored, key=lambda p: -p[0]) if score > 0][:limit]

        reasons: list[str] = []
        for anime in keep[:3]:
            for reason in profile.reasons(anime):
                if reason not in reasons:
                    reasons.append(reason)

        rationale = (
            "D'après vos " + " et ".join(r.lower() for r in reasons[:2]) + "."
            if reasons
            else "D'après les œuvres que vous avez aimées."
        )
        return RecommendationsResponse(
            generated_at=utcnow(),
            items=[AnimeCard.model_validate(a) for a in keep],
            rationale=rationale,
        ).model_dump(mode="json")

    async def _build(self, user_id: uuid.UUID, limit: int) -> dict[str, object]:
        # Le profil de goût d'abord : il combine les œuvres explicitement
        # citées et l'historique, et pondère les deux. Il ne se contente pas
        # de compter les genres vus — il sait aussi ce qui a été **rejeté**,
        # information qu'un simple décompte ne peut pas représenter.
        profile = await TasteService(self._session).profile_for(user_id)
        if not profile.is_empty:
            return await self._from_profile(profile, limit)

        seen_stmt = select(UserAnimeState.anime_id).where(
            and_(UserAnimeState.user_id == user_id, UserAnimeState.is_deleted.is_(False))
        )
        seen_ids = list((await self._session.execute(seen_stmt)).scalars().all())

        genre_stmt = (
            select(Genre.id, Genre.name_fr, func.count().label("weight"))
            .join(anime_genres, anime_genres.c.genre_id == Genre.id)
            .join(UserAnimeState, UserAnimeState.anime_id == anime_genres.c.anime_id)
            .where(
                and_(
                    UserAnimeState.user_id == user_id,
                    UserAnimeState.status.in_([WatchStatus.WATCHING, WatchStatus.COMPLETED]),
                )
            )
            .group_by(Genre.id, Genre.name_fr)
            .order_by(desc("weight"))
            .limit(5)
        )
        top_genres = (await self._session.execute(genre_stmt)).all()

        if not top_genres:
            # Compte neuf : on propose les nouveautés de la saison plutôt
            # qu'une liste vide.
            recent = utcnow() - timedelta(days=120)
            stmt = (
                select(Anime)
                .where(
                    and_(
                        Anime.status == AnimeStatus.RELEASING,
                        or_(Anime.start_date.is_(None), Anime.start_date >= recent.date()),
                    )
                )
                .order_by(desc(func.coalesce(Anime.external_popularity, 0)))
                .limit(limit)
            )
            items = (await self._session.execute(stmt)).scalars().all()
            return RecommendationsResponse(
                generated_at=utcnow(),
                items=[AnimeCard.model_validate(a) for a in items],
                rationale="Les nouveautés du moment, pour commencer.",
            ).model_dump(mode="json")

        genre_ids = [row[0] for row in top_genres]
        genre_names = [row[1] for row in top_genres[:2]]

        stmt = (
            select(Anime)
            .join(anime_genres, anime_genres.c.anime_id == Anime.id)
            .where(anime_genres.c.genre_id.in_(genre_ids))
            .group_by(Anime.id)
            # Départage par le nombre de genres partagés : une œuvre qui coche
            # trois des genres préférés est un bien meilleur pari qu'une qui
            # n'en coche qu'un, même très populaire.
            .order_by(
                desc(func.count(anime_genres.c.genre_id)),
                desc(func.coalesce(Anime.average_score, 0)),
            )
            .limit(limit)
        )
        if seen_ids:
            # Condition ajoutée à part plutôt qu'en ligne : un `if` ternaire
            # produirait un littéral booléen que SQLAlchemy refuse comme
            # prédicat.
            stmt = stmt.where(Anime.id.notin_(seen_ids))
        items = (await self._session.execute(stmt)).scalars().all()
        return RecommendationsResponse(
            generated_at=utcnow(),
            items=[AnimeCard.model_validate(a) for a in items],
            rationale="D'après vos " + " et ".join(genre_names).lower() + ".",
        ).model_dump(mode="json")
