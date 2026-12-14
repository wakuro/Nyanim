"""Modèles SQLAlchemy — importés ici pour qu'Alembic les découvre tous."""

from anima.db.base import Base
from anima.models.auth import RefreshToken, RevokedTokenFamily
from anima.models.catalog import (
    Anime,
    AnimeAlias,
    AnimeSeason,
    Character,
    CharacterVoiceActor,
    Episode,
    Genre,
    anime_genres,
)
from anima.models.ingestion import FeedSource, IngestionRun, ParserProfile, PendingMatch
from anima.models.override import UserAnimeOverride, UserEpisodeOverride
from anima.models.portable_sync import (
    PortableCursor,
    PortableRequestLog,
    PortableState,
    PortableWatchSession,
)
from anima.models.release import Release, TakedownRequest
from anima.models.sync import (
    SyncRequestLog,
    UserAnimeState,
    UserEpisodeProgress,
    UserSyncCursor,
    WatchSession,
)
from anima.models.taste import UserTasteAnime
from anima.models.user import User, UserDevice, UserPreferences

__all__ = [
    "Anime",
    "AnimeAlias",
    "AnimeSeason",
    "Base",
    "Character",
    "CharacterVoiceActor",
    "Episode",
    "FeedSource",
    "Genre",
    "IngestionRun",
    "ParserProfile",
    "PendingMatch",
    "PortableCursor",
    "PortableRequestLog",
    "PortableState",
    "PortableWatchSession",
    "RefreshToken",
    "Release",
    "RevokedTokenFamily",
    "SyncRequestLog",
    "TakedownRequest",
    "User",
    "UserAnimeOverride",
    "UserAnimeState",
    "UserDevice",
    "UserEpisodeOverride",
    "UserEpisodeProgress",
    "UserPreferences",
    "UserSyncCursor",
    "UserTasteAnime",
    "WatchSession",
    "anime_genres",
]
