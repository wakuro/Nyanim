"""Contrat V2 : liste fermée de données indépendantes de la source de lecture."""

import uuid
from datetime import datetime
from typing import Annotated, Literal, Self

from pydantic import (
    BaseModel,
    ConfigDict,
    Field,
    StrictBool,
    StrictInt,
    field_validator,
    model_validator,
)

from anima.db.types import WatchStatus
from anima.schemas.sync import ConflictReason, _SyncBase

_UUID = r"[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}"
_INSTANCE = r"[0-9a-fA-F]{32}"
_OPAQUE = rf"(?:api:{_INSTANCE}:)?{_UUID}"
_ANIME = rf"(?:(?:anilist|tmdb:(?:tv|movie)):[1-9][0-9]*|legacy:{_UUID}|{_OPAQUE})"
AnimeKey = Annotated[str, Field(pattern=rf"^{_ANIME}$", max_length=128)]
EpisodeKey = Annotated[
    str, Field(pattern=rf"^(?:{_ANIME}:s[0-9]+:e[0-9]+|{_OPAQUE})$", max_length=192)
]
PluginKey = Annotated[str, Field(pattern=rf"^(?:nyaa|{_INSTANCE})$")]
Entity = Literal["anime_state", "episode_progress", "plugin"]


class _PortableInput(_SyncBase):
    model_config = ConfigDict(str_strip_whitespace=False)

    @field_validator(
        "updated_at",
        "started_at",
        "completed_at",
        "ended_at",
        "client_time",
        mode="before",
        check_fields=False,
    )
    @classmethod
    def _iso_dates(cls, value: object) -> object:
        # Le parseur datetime accepte aussi des secondes Unix (même en chaîne).
        if value is None or isinstance(value, datetime):
            return value
        if not isinstance(value, str) or len(value) < 10 or value[4] != "-":
            raise ValueError("Date ISO attendue.")
        return value


class PortableAnimeIn(_PortableInput):
    anime_id: AnimeKey
    status: WatchStatus
    # Un appareil peut renvoyer les compteurs historiques lors d'une édition.
    total_watch_time_seconds: StrictInt = Field(default=0, ge=0, le=2**53 - 1)
    episodes_watched: StrictInt = Field(default=0, ge=0, le=2**53 - 1)
    score: StrictInt | None = Field(default=None, ge=0, le=100)
    is_favorite: StrictBool = False
    notes: str | None = Field(default=None, max_length=2_000)
    started_at: datetime | None = None
    completed_at: datetime | None = None
    is_deleted: StrictBool = False
    updated_at: datetime


class _EpisodeRef(_PortableInput):
    anime_id: AnimeKey
    episode_id: EpisodeKey | None

    @model_validator(mode="after")
    def _check_episode(self) -> Self:
        episode = self.episode_id
        if episode and ":s" in episode and episode.rsplit(":s", 1)[0] != self.anime_id:
            raise ValueError("La clé de l'épisode ne correspond pas à l'œuvre.")
        if (
            episode
            and episode.startswith("api:")
            and self.anime_id.startswith("api:")
            and episode.split(":")[1] != self.anime_id.split(":")[1]
        ):
            raise ValueError("L'épisode et l'œuvre proviennent de deux instances distinctes.")
        return self


class PortableProgressIn(_EpisodeRef):
    episode_id: EpisodeKey
    progress_seconds: StrictInt = Field(default=0, ge=0, le=86_400)
    duration_seconds: StrictInt | None = Field(default=None, ge=0, le=86_400)
    is_completed: StrictBool = False
    completed_at: datetime | None = None
    is_deleted: StrictBool = False
    updated_at: datetime


class PortableSessionIn(_EpisodeRef):
    client_session_id: str = Field(min_length=8, max_length=64)
    episode_id: EpisodeKey | None = None
    started_at: datetime
    ended_at: datetime | None = None
    watched_seconds: StrictInt = Field(ge=0, le=43_200)
    from_position_seconds: StrictInt = Field(default=0, ge=0)
    to_position_seconds: StrictInt = Field(default=0, ge=0)


class PortablePluginIn(_PortableInput):
    id: PluginKey
    kind: Literal["nyaa", "api"]
    enabled: StrictBool
    priority: StrictInt
    uploader: str = Field(pattern=r"^[a-zA-Z0-9_-]*$", max_length=64)
    is_deleted: StrictBool
    updated_at: datetime

    @model_validator(mode="after")
    def _check_kind(self) -> Self:
        if (self.kind == "nyaa") != (self.id == "nyaa"):
            raise ValueError("Identifiant incompatible avec le type de plugin.")
        return self


class PortableStateRequest(_PortableInput):
    device_id: uuid.UUID
    client_request_id: str | None = Field(default=None, min_length=8, max_length=64)
    last_sync_token: StrictInt | None = Field(default=None, ge=0)
    client_time: datetime | None = None
    anime_states: list[PortableAnimeIn] = Field(default_factory=list)
    episode_progress: list[PortableProgressIn] = Field(default_factory=list)
    watch_sessions: list[PortableSessionIn] = Field(default_factory=list)
    plugins: list[PortablePluginIn] = Field(default_factory=list)

    def total_items(self) -> int:
        return (
            len(self.anime_states)
            + len(self.episode_progress)
            + len(self.watch_sessions)
            + len(self.plugins)
        )


# Comme en V1, tous les champs sont présents en sortie, même les valeurs nulles.
class PortableAnimeOut(PortableAnimeIn):
    total_watch_time_seconds: int
    episodes_watched: int
    score: int | None
    is_favorite: bool
    notes: str | None
    started_at: datetime | None
    completed_at: datetime | None
    is_deleted: bool
    revision: int


class PortableProgressOut(PortableProgressIn):
    progress_seconds: int
    duration_seconds: int | None
    is_completed: bool
    completed_at: datetime | None
    is_deleted: bool
    revision: int


class PortablePluginOut(PortablePluginIn):
    revision: int


class PortableChanges(BaseModel):
    anime_states: list[PortableAnimeOut] = Field(default_factory=list)
    episode_progress: list[PortableProgressOut] = Field(default_factory=list)
    plugins: list[PortablePluginOut] = Field(default_factory=list)


class PortableApplied(BaseModel):
    anime_states: list[AnimeKey] = Field(default_factory=list)
    episode_progress: list[EpisodeKey] = Field(default_factory=list)
    plugins: list[PluginKey] = Field(default_factory=list)
    watch_sessions_accepted: int = 0
    watch_sessions_duplicate: int = 0


class PortableConflict(BaseModel):
    entity: Entity
    key: str
    reason: ConflictReason
    server_value: PortableAnimeOut | PortableProgressOut | PortablePluginOut


class PortableStateResponse(BaseModel):
    server_time: datetime
    next_sync_token: int
    applied: PortableApplied
    conflicts: list[PortableConflict]
    server_changes: PortableChanges
    has_more: bool
    clock_skew_detected: bool
    replayed: bool


class PortableDeltaResponse(BaseModel):
    server_time: datetime
    next_sync_token: int
    changes: PortableChanges
    has_more: bool
