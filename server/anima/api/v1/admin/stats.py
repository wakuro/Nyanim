"""Panel d'administration : état de santé du catalogue."""

from __future__ import annotations

from fastapi import APIRouter
from pydantic import BaseModel
from sqlalchemy import func, select

from anima.api.deps import AdminUser, SessionDep
from anima.db.types import MatchStatus, ReleaseVisibility
from anima.models.catalog import Anime, Episode
from anima.models.ingestion import FeedSource, PendingMatch
from anima.models.release import Release
from anima.models.user import User

router = APIRouter(prefix="/stats", tags=["admin"])


class CatalogStats(BaseModel):
    animes: int
    episodes: int
    releases: int
    users: int
    feeds_enabled: int
    pending_matches: int
    #: Variantes par épisode. Autour de 2, c'est le signe que le regroupement
    #: fonctionne ; proche de 1, c'est qu'il crée des épisodes en double.
    avg_sources_per_episode: float


@router.get("", response_model=CatalogStats)
async def catalog_stats(admin: AdminUser, session: SessionDep) -> CatalogStats:
    _ = admin

    async def count(model: type, *conditions: object) -> int:
        stmt = select(func.count()).select_from(model)
        for condition in conditions:
            stmt = stmt.where(condition)  # type: ignore[arg-type]
        return int(await session.scalar(stmt) or 0)

    episodes = await count(Episode)
    releases = await count(Release, Release.visibility == ReleaseVisibility.PUBLIC)

    return CatalogStats(
        animes=await count(Anime),
        episodes=episodes,
        releases=releases,
        users=await count(User),
        feeds_enabled=await count(FeedSource, FeedSource.enabled.is_(True)),
        pending_matches=await count(PendingMatch, PendingMatch.status == MatchStatus.PENDING),
        avg_sources_per_episode=round(releases / episodes, 2) if episodes else 0.0,
    )
