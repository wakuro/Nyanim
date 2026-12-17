"""Schémas de gestion des flux et des préférences utilisateur."""

from __future__ import annotations

import uuid
from datetime import datetime
from typing import Annotated, Any, Literal

from pydantic import BaseModel, ConfigDict, Field, HttpUrl, field_validator

from anima.schemas.portable_sync import AnimeKey

# ── Préférences / onboarding ───────────────────────────────────────────────
LanguageChoice = Literal["vostfr", "vf"]
QualityChoice = Literal["2160p", "1080p", "720p", "480p"]
CodecChoice = Literal["h264", "h265", "av1", "vp9"]


class OnboardingRequest(BaseModel):
    """Les trois seules questions posées à la première connexion.

    Volontairement minimal : chaque écran supplémentaire fait abandonner des
    utilisateurs, et tous ces réglages restent modifiables ensuite. En
    l'absence de réponse, les valeurs par défaut sont 1080p VOSTFR.
    """

    model_config = ConfigDict(extra="forbid")

    preferred_langs: Annotated[list[LanguageChoice], Field(min_length=1, max_length=4)] = [
        "vostfr",
        "vf",
    ]
    preferred_resolutions: Annotated[list[QualityChoice], Field(min_length=1, max_length=4)] = [
        "1080p",
        "720p",
    ]
    data_saver: bool = False
    initial_likes: Annotated[list[AnimeKey], Field(min_length=3, max_length=5)] | None = None

    @field_validator("initial_likes")
    @classmethod
    def distinct_likes(cls, ids: list[str] | None) -> list[str] | None:
        if ids and len(set(ids)) != len(ids):
            raise ValueError("Choisissez des œuvres distinctes.")
        return ids


class PreferencesUpdate(BaseModel):
    """Paramètres avancés — tous les champs sont optionnels."""

    model_config = ConfigDict(extra="forbid")

    preferred_langs: Annotated[list[LanguageChoice] | None, Field(max_length=4)] = None
    preferred_resolutions: Annotated[list[QualityChoice] | None, Field(max_length=4)] = None
    preferred_codecs: Annotated[list[CodecChoice] | None, Field(max_length=4)] = None
    max_file_size_mb: Annotated[int | None, Field(ge=100, le=100_000)] = None
    min_seeders: Annotated[int | None, Field(ge=0, le=1_000)] = None
    data_saver: bool | None = None
    prefer_multi_audio: bool | None = None


class PreferencesOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    preferred_langs: list[str]
    preferred_resolutions: list[str]
    preferred_codecs: list[str]
    max_file_size_mb: int | None
    min_seeders: int
    data_saver: bool
    prefer_multi_audio: bool
    onboarding_completed: bool


class OnboardingStatus(PreferencesOut):
    initial_likes: list[AnimeKey]


# ── Flux ───────────────────────────────────────────────────────────────────
class FeedCreate(BaseModel):
    """Ajouter un flux : un nom, une adresse. Rien d'autre.

    Le profil d'analyse est déduit automatiquement ; l'administrateur n'a
    besoin d'en choisir un que s'il ajoute un releaser aux conventions de
    nommage inhabituelles.
    """

    model_config = ConfigDict(extra="forbid")

    name: Annotated[str, Field(min_length=2, max_length=128)]
    url: HttpUrl
    #: « Récupérer tout le catalogue » plutôt que les seules dernières
    #: publications. Le flux RSS d'un site plafonne à 75 entrées et ignore la
    #: pagination ; ce mode lit les pages de listing, qui paginent vraiment.
    #: Formulé sans jargon : l'administrateur coche une case, il n'a pas à
    #: savoir ce qu'est un flux RSS.
    full_catalog: bool = False
    parser_profile_id: uuid.UUID | None = None
    enabled: bool = True
    priority: Annotated[int, Field(ge=0, le=1_000)] = 100
    poll_interval_seconds: Annotated[int, Field(ge=300, le=86_400)] = 900


class FeedUpdate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    name: Annotated[str | None, Field(min_length=2, max_length=128)] = None
    url: HttpUrl | None = None
    full_catalog: bool | None = None
    parser_profile_id: uuid.UUID | None = None
    enabled: bool | None = None
    priority: Annotated[int | None, Field(ge=0, le=1_000)] = None
    poll_interval_seconds: Annotated[int | None, Field(ge=300, le=86_400)] = None


class FeedOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: uuid.UUID
    name: str
    url: str
    kind: str
    scope: str
    enabled: bool
    priority: int
    poll_interval_seconds: int
    last_polled_at: datetime | None
    last_success_at: datetime | None
    last_status: str
    last_error: str | None
    consecutive_failures: int
    stats: dict[str, Any] = Field(default_factory=dict)

    #: Voyant lisible affiché dans le panel, sans jargon.
    health_label: str = "Jamais collecté"
    #: Idem pour le mode de collecte.
    mode_label: str = "Dernières publications"
    #: Vrai si ce flux peut remonter tout le catalogue (bouton « Tout
    #: récupérer » actif dans le panel).
    supports_backfill: bool = False


class BackfillAccepted(BaseModel):
    """Réponse au bouton « Tout récupérer ».

    Le rattrapage tourne en tâche de fond : la réponse confirme le départ,
    elle n'attend pas la fin. Le message est rédigé pour être affiché tel
    quel dans le panel.
    """

    feed_id: uuid.UUID
    job_id: str | None
    message: str


class FeedPreviewRequest(BaseModel):
    """Test à blanc, **avant** enregistrement."""

    model_config = ConfigDict(extra="forbid")

    url: HttpUrl
    limit: Annotated[int, Field(ge=1, le=25)] = 10


class FeedPreviewRow(BaseModel):
    raw_title: str
    work_title: str
    season: int
    episode: int
    language: str
    resolution: str
    codec: str
    recognized: bool
    note: str = ""


class FeedPreviewResponse(BaseModel):
    """Ce que le flux produirait, en langage clair."""

    rows: list[FeedPreviewRow] = Field(default_factory=list)
    items_seen: int = 0
    works_detected: int = 0
    needs_review: int = 0
    #: Phrase de synthèse affichée au-dessus du tableau, par exemple :
    #: « 10 éléments lus, 4 œuvres reconnues, 1 à vérifier. »
    summary: str = ""


# ── Rapprochements en attente ──────────────────────────────────────────────
class PendingMatchOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: uuid.UUID
    raw_title: str
    normalized_title: str
    parsed: dict[str, Any] = Field(default_factory=dict)
    candidates: list[dict[str, Any]] = Field(default_factory=list)
    occurrences: int
    status: str
    created_at: datetime


class ResolveMatchRequest(BaseModel):
    """Résolution en un clic depuis le panel."""

    model_config = ConfigDict(extra="forbid")

    #: Soit une œuvre déjà présente au catalogue…
    anime_id: uuid.UUID | None = None
    #: …soit une entrée TMDB à importer.
    tmdb_id: int | None = None
    #: Soit un abandon explicite (hors-sujet, contenu non pertinent).
    ignore: bool = False
