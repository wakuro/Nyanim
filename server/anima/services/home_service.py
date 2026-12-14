"""Page d'accueil : agrégation coûteuse, servie depuis le cache.

Cette route est appelée à chaque ouverture de l'application par tous les
utilisateurs. Elle est **identique pour tous les visiteurs anonymes** : une
seule entrée Redis les sert tous, avec un TTL d'une heure.

L'invalidation se fait par bump de version d'espace de noms plutôt que par
suppression de clés : le worker d'ingestion appelle ``bump_namespace('home')``
après une collecte, ce qui rend instantanément inatteignables toutes les
anciennes clés sans imposer un ``SCAN`` sur toute la base.
"""

from __future__ import annotations

import uuid
from datetime import timedelta

from sqlalchemy import and_, desc, func, select
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import load_only

from anima.core.clock import utcnow
from anima.core.config import Settings
from anima.core.logging import get_logger
from anima.db.types import AnimeStatus, ReleaseVisibility, SeasonName, TakedownStatus
from anima.models.catalog import Anime, Episode
from anima.models.release import Release
from anima.models.sync import WatchSession
from anima.schemas.catalog import HomeCard, HomeResponse, HomeSection
from anima.services.cache import CacheService
from anima.services.override_service import best_banner
from anima.services.taste_service import TasteProfile, TasteService

HOME_NAMESPACE = "home"

log = get_logger(__name__)


def current_season(year: int | None = None) -> tuple[int, SeasonName]:
    now = utcnow()
    month = now.month
    if month in (1, 2, 3):
        season = SeasonName.WINTER
    elif month in (4, 5, 6):
        season = SeasonName.SPRING
    elif month in (7, 8, 9):
        season = SeasonName.SUMMER
    else:
        season = SeasonName.FALL
    return year or now.year, season


class HomeService:
    def __init__(self, session: AsyncSession, cache: CacheService, settings: Settings) -> None:
        self._session = session
        self._cache = cache
        self._settings = settings

    async def get_home(self) -> HomeResponse:
        key = await self._cache.versioned_key(HOME_NAMESPACE, "anonymous-uhd")
        payload = await self._cache.get_or_set(
            key,
            self._build_payload,
            ttl=self._settings.cache_home_ttl_seconds,
        )
        return HomeResponse.model_validate(payload)

    async def personalized(self, user_id: uuid.UUID) -> HomeResponse:
        """Conserve les classements communs et ajoute les suggestions du compte."""
        base = await self.get_home()
        profile = await TasteService(self._session).profile_for(user_id)
        if profile.is_empty:
            return base

        for_you = await self._for_you(profile)
        if not for_you:
            return base
        recommendations = HomeSection(key="for_you", title="Pour vous", items=for_you)
        await self._complete_durations([recommendations])
        return base.model_copy(update={"sections": [recommendations, *base.sections]})

    @staticmethod
    def _card(anime: Anime) -> HomeCard:
        card = HomeCard.model_validate(anime)
        card.banner_image_url, card.banner_uhd = best_banner(anime)
        card.synopsis = anime.synopsis_fr or anime.synopsis_en
        card.duration_minutes = next((t for t in anime.episode_run_time if t > 0), None)
        return card

    async def _complete_durations(self, sections: list[HomeSection]) -> None:
        missing = [
            c
            for section in sections
            for c in section.items
            if c.banner_uhd and not c.duration_minutes
        ]
        if not missing:
            return
        # La médiane évite de prendre un double épisode pour la durée habituelle.
        rows = await self._session.execute(
            select(
                Episode.anime_id, func.percentile_disc(0.5).within_group(Episode.duration_seconds)
            )
            .where(
                Episode.anime_id.in_({c.id for c in missing}),
                Episode.duration_seconds > 0,
                Episode.season_number > 0,
            )
            .group_by(Episode.anime_id)
        )
        minutes = {key: max(1, (seconds + 30) // 60) for key, seconds in rows}
        for card in missing:
            card.duration_minutes = minutes.get(card.id)

    async def _for_you(self, profile: TasteProfile, limit: int = 12) -> list[HomeCard]:
        """Les œuvres les plus proches du goût, jamais déjà connues.

        Restreint à celles qui ont un bandeau : cette section alimente le
        carrousel géant, qui se peint dessus. Une entrée sans bandeau y
        laisserait un trou.
        """
        stmt = (
            select(Anime)
            .options(load_only(Anime.id, Anime.studios, Anime.average_score))
            .where(Anime.banner_image_url.isnot(None))
        )
        if profile.known_anime_ids:
            stmt = stmt.where(Anime.id.notin_(profile.known_anime_ids))
        # Le score se calcule en Python — il dépend d'un profil, pas d'une
        # colonne. On borne donc la fenêtre par la popularité pour ne pas
        # trier le catalogue entier à chaque appel.
        stmt = stmt.order_by(desc(func.coalesce(Anime.external_popularity, 0)), Anime.id).limit(300)

        candidates = (await self._session.execute(stmt)).scalars().all()
        # Une affinité négative signifie « ressemble à ce qui a été rejeté » :
        # mieux vaut une section plus courte qu'une mauvaise suggestion.
        scored = [(profile.affinity(a), a) for a in candidates]
        keep = [a for score, a in sorted(scored, key=lambda p: -p[0]) if score > 0][:limit]
        if not keep:
            return []
        # Les centaines de variantes TMDB ne servent qu'aux cartes retenues.
        ids = [a.id for a in keep]
        full = await self._session.scalars(select(Anime).where(Anime.id.in_(ids)))
        by_id = {a.id: a for a in full}
        return [self._card(by_id[key]) for key in ids if key in by_id]

    async def _build_payload(self) -> dict[str, object]:
        year, season = current_season()
        sections = [
            HomeSection(
                key="top_month",
                title="Top 10 du mois",
                items=await self._top_of_month(),
            ),
            HomeSection(
                key="current_season",
                title="Animés de la saison",
                items=await self._current_season(year, season),
            ),
            HomeSection(
                key="latest_episodes",
                title="Derniers épisodes ajoutés",
                items=await self._latest_episodes(),
            ),
        ]
        await self._complete_durations(sections)
        return HomeResponse(
            generated_at=utcnow(),
            season_year=year,
            season_name=season.value,
            sections=sections,
        ).model_dump(mode="json")

    # ─────────────────────────────────────────────────────────────────────
    async def _top_of_month(self, limit: int = 10) -> list[HomeCard]:
        """Classement fonde sur le visionnage reel des 30 derniers jours.

        On compte des ``WatchSession`` plutot qu un score externe : c est ce
        que *nos* utilisateurs regardent. Pour ne jamais renvoyer une section
        a 1 vignette (cas actuel avec peu d historique), on complete avec le
        fallback score puis, si necessaire, le trending AniList (seul usage
        residuel d AniList).
        """
        since = utcnow() - timedelta(days=30)
        stmt = (
            select(Anime, func.count(WatchSession.id).label("plays"))
            .join(WatchSession, WatchSession.anime_id == Anime.id)
            .where(WatchSession.started_at >= since)
            .group_by(Anime.id)
            .order_by(desc("plays"), Anime.id)
            .limit(limit)
        )
        rows = (await self._session.execute(stmt)).all()
        watch_cards = [self._card(row[0]) for row in rows]
        watch_ids = {c.id for c in watch_cards}
        if len(watch_cards) >= limit:
            return watch_cards[:limit]

        need = limit - len(watch_cards)
        fallback_base = select(Anime).where(Anime.average_score.is_not(None))
        if watch_ids:
            fallback_base = fallback_base.where(Anime.id.notin_(watch_ids))
        fallback_stmt = fallback_base.order_by(desc(Anime.average_score), Anime.id).limit(need)
        fallback_rows = (await self._session.execute(fallback_stmt)).scalars().all()
        fallback_cards = [self._card(a) for a in fallback_rows[:need]]
        combined = watch_cards + fallback_cards
        if len(combined) >= limit:
            return combined[:limit]

        # Filet de secu : trending AniList (Top 10) quand le catalogue est vide
        try:
            from anima.integrations.anilist import AniListClient

            client = AniListClient(self._settings.anilist_api_url)
            trending = await client.trending(per_page=need * 2)
            for media in trending:
                if len(combined) >= limit:
                    break
                # Resolution locale par titre (ou mal_id/tmdb si mapping futur)
                title = media.title_romaji or media.title_english or ""
                if not title:
                    continue
                existing = (
                    (
                        await self._session.execute(
                            select(Anime)
                            .where(Anime.canonical_title.ilike(f"%{title[:40]}%"))
                            .limit(1)
                        )
                    )
                    .scalars()
                    .first()
                )
                if existing and str(existing.id) not in {str(c.id) for c in combined}:
                    combined.append(self._card(existing))
        except Exception as exc:
            log.warning("home.trending_anilist_failed", error=str(exc))
        return combined[:limit]

    async def _current_season(
        self, year: int, season: SeasonName, limit: int = 24
    ) -> list[HomeCard]:
        stmt = (
            select(Anime)
            .where(
                and_(
                    Anime.season_year == year,
                    Anime.season_name == season,
                    Anime.status != AnimeStatus.CANCELLED,
                )
            )
            .order_by(desc(func.coalesce(Anime.external_popularity, 0)), Anime.id)
            .limit(limit)
        )
        return [self._card(a) for a in (await self._session.execute(stmt)).scalars().all()]

    async def _latest_episodes(self, limit: int = 20) -> list[HomeCard]:
        """Œuvres dont un épisode public vient d'arriver.

        Le ``DISTINCT`` sur l'œuvre est essentiel : sans lui, un épisode
        publié en quatre variantes occuperait quatre vignettes d'affilée.
        """
        stmt = (
            select(Anime)
            .join(Episode, Episode.anime_id == Anime.id)
            .join(Release, Release.episode_id == Episode.id)
            .where(
                and_(
                    Release.visibility == ReleaseVisibility.PUBLIC,
                    Release.takedown_status == TakedownStatus.ACTIVE,
                )
            )
            .group_by(Anime.id)
            .order_by(desc(func.max(Release.published_at)).nulls_last(), Anime.id)
            .limit(limit)
        )
        return [self._card(a) for a in (await self._session.execute(stmt)).scalars().all()]
