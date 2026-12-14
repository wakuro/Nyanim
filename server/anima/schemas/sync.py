"""Contrat d'échange du moteur de synchronisation.

Le client est **offline-first** : il écrit toujours dans sa base locale, connecté
ou non, et pousse ensuite ce qui a changé. Ces schémas décrivent ce qu'il envoie
et ce qu'il reçoit en retour.
"""

from __future__ import annotations

import uuid
from datetime import datetime
from typing import Annotated, Literal

from pydantic import BaseModel, ConfigDict, Field, field_validator

from anima.core.clock import ensure_aware
from anima.db.types import WatchStatus

SyncEntity = Literal["anime_state", "episode_progress", "watch_session"]


class _SyncBase(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)

    @field_validator("*", mode="after")
    @classmethod
    def _normalize_datetimes(cls, value: object) -> object:
        # Un client peut envoyer un datetime naïf. Le laisser passer
        # corromprait toutes les comparaisons LWW ultérieures : on force
        # l'UTC dès l'entrée plutôt que de s'en apercevoir en base.
        if isinstance(value, datetime):
            return ensure_aware(value)
        return value


# ── Entrée ─────────────────────────────────────────────────────────────────
class AnimeStateIn(_SyncBase):
    anime_id: uuid.UUID
    status: WatchStatus
    total_watch_time_seconds: Annotated[int, Field(ge=0, le=60 * 60 * 24 * 365)] = 0
    episodes_watched: Annotated[int, Field(ge=0, le=10_000)] = 0
    score: Annotated[int | None, Field(ge=0, le=100)] = None
    is_favorite: bool = False
    notes: Annotated[str | None, Field(max_length=2_000)] = None
    started_at: datetime | None = None
    completed_at: datetime | None = None
    is_deleted: bool = False
    #: Horodatage **client** de la modification. C'est l'arbitre du LWW.
    updated_at: datetime


class EpisodeProgressIn(_SyncBase):
    episode_id: uuid.UUID
    anime_id: uuid.UUID
    progress_seconds: Annotated[int, Field(ge=0, le=60 * 60 * 24)] = 0
    duration_seconds: Annotated[int | None, Field(ge=0, le=60 * 60 * 24)] = None
    is_completed: bool = False
    completed_at: datetime | None = None
    preferred_release_id: uuid.UUID | None = None
    preferred_audio_lang: Annotated[str | None, Field(max_length=8)] = None
    preferred_sub_lang: Annotated[str | None, Field(max_length=8)] = None
    is_deleted: bool = False
    updated_at: datetime


class WatchSessionIn(_SyncBase):
    """Segment réellement visionné, poussé une seule fois par appareil.

    ``client_session_id`` est la clé d'idempotence : c'est ce qui permet à un
    client de rejouer un lot après une coupure réseau sans inventer des heures
    de visionnage.
    """

    client_session_id: Annotated[str, Field(min_length=8, max_length=64)]
    anime_id: uuid.UUID
    episode_id: uuid.UUID | None = None
    started_at: datetime
    ended_at: datetime | None = None
    watched_seconds: Annotated[int, Field(ge=0, le=60 * 60 * 12)]
    from_position_seconds: Annotated[int, Field(ge=0)] = 0
    to_position_seconds: Annotated[int, Field(ge=0)] = 0
    release_id: uuid.UUID | None = None


class SyncStateRequest(_SyncBase):
    """Lot poussé par un appareil."""

    device_id: uuid.UUID
    #: Idempotence du lot. Absent = le lot n'est pas rejouable en sécurité.
    client_request_id: Annotated[str | None, Field(min_length=8, max_length=64)] = None
    #: Curseur opaque rendu par la synchronisation précédente. ``None`` = le
    #: client demande un rattrapage complet.
    last_sync_token: Annotated[int | None, Field(ge=0)] = None
    client_time: datetime | None = None

    anime_states: list[AnimeStateIn] = Field(default_factory=list)
    episode_progress: list[EpisodeProgressIn] = Field(default_factory=list)
    watch_sessions: list[WatchSessionIn] = Field(default_factory=list)

    def total_items(self) -> int:
        return len(self.anime_states) + len(self.episode_progress) + len(self.watch_sessions)


# ── Sortie ─────────────────────────────────────────────────────────────────
class AnimeStateOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    anime_id: uuid.UUID
    status: WatchStatus
    total_watch_time_seconds: int
    episodes_watched: int
    score: int | None
    is_favorite: bool
    notes: str | None
    started_at: datetime | None
    completed_at: datetime | None
    is_deleted: bool
    updated_at: datetime
    revision: int


class EpisodeProgressOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    episode_id: uuid.UUID
    anime_id: uuid.UUID
    progress_seconds: int
    duration_seconds: int | None
    is_completed: bool
    completed_at: datetime | None
    preferred_release_id: uuid.UUID | None
    preferred_audio_lang: str | None
    preferred_sub_lang: str | None
    is_deleted: bool
    updated_at: datetime
    revision: int


ConflictReason = Literal["stale_write", "sticky_completed", "counter_merged", "replayed"]


class SyncConflict(BaseModel):
    """Une écriture cliente que le serveur n'a pas retenue telle quelle.

    Le client doit appliquer ``server_value`` localement. On renvoie la valeur
    plutôt qu'un simple « refusé » pour que la réconciliation tienne en un
    seul aller-retour : sans elle, le client devrait refaire un GET.
    """

    entity: SyncEntity
    key: uuid.UUID
    reason: ConflictReason
    server_value: AnimeStateOut | EpisodeProgressOut


class SyncApplied(BaseModel):
    anime_states: list[uuid.UUID] = Field(default_factory=list)
    episode_progress: list[uuid.UUID] = Field(default_factory=list)
    watch_sessions_accepted: int = 0
    watch_sessions_duplicate: int = 0


class SyncServerChanges(BaseModel):
    """Ce que les *autres* appareils ont écrit depuis le dernier curseur."""

    anime_states: list[AnimeStateOut] = Field(default_factory=list)
    episode_progress: list[EpisodeProgressOut] = Field(default_factory=list)


class SyncStateResponse(BaseModel):
    #: Heure serveur : permet au client de mesurer sa propre dérive d'horloge.
    server_time: datetime
    #: Curseur à renvoyer au prochain appel.
    next_sync_token: int
    applied: SyncApplied
    conflicts: list[SyncConflict] = Field(default_factory=list)
    server_changes: SyncServerChanges = Field(default_factory=SyncServerChanges)
    #: Vrai si le delta a été tronqué : le client doit rappeler immédiatement
    #: avec le nouveau curseur plutôt que d'attendre le prochain cycle.
    has_more: bool = False
    #: Vrai si l'horloge de l'appareil était en avance et a été rabattue.
    #: Le client peut alors afficher un avertissement de réglage d'heure.
    clock_skew_detected: bool = False
    #: Vrai si ce lot avait déjà été traité (rejeu idempotent reconnu).
    replayed: bool = False


class SyncDeltaResponse(BaseModel):
    server_time: datetime
    next_sync_token: int
    changes: SyncServerChanges
    has_more: bool = False


# ── Message temps réel ─────────────────────────────────────────────────────
class SyncPushMessage(BaseModel):
    """Delta publié sur Redis puis poussé aux appareils par WebSocket.

    Le message porte ``origin_device_id`` pour que la passerelle n'en renvoie
    pas l'écho à l'appareil qui vient d'écrire — sinon celui-ci réappliquerait
    sa propre modification et pourrait entrer en boucle de synchronisation.
    """

    type: Literal["sync.delta"] = "sync.delta"
    user_id: uuid.UUID
    origin_device_id: uuid.UUID | None = None
    revision: int
    server_time: datetime
    changes: SyncServerChanges
