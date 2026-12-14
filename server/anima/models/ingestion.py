"""Ingestion : flux, profils de parsing, rapprochements en attente, exécutions.

Principe directeur : **les règles d'extraction sont des données, pas du code.**
Un nouveau releaser avec une autre convention de nommage doit se configurer
depuis le panel d'administration, pas se déployer.
"""

from __future__ import annotations

import uuid
from datetime import datetime
from typing import TYPE_CHECKING

from sqlalchemy import (
    Boolean,
    DateTime,
    ForeignKey,
    Index,
    Integer,
    SmallInteger,
    String,
    Text,
    UniqueConstraint,
    text,
)
from sqlalchemy.dialects.postgresql import JSONB
from sqlalchemy.orm import Mapped, mapped_column, relationship

from anima.db.base import Base, TimestampMixin, UUIDPrimaryKeyMixin
from anima.db.types import FeedKind, FeedScope, FeedStatus, MatchStatus, pg_enum

if TYPE_CHECKING:
    from anima.models.release import Release
    from anima.models.user import User


class ParserProfile(UUIDPrimaryKeyMixin, TimestampMixin, Base):
    """Jeu de règles d'extraction pour une convention de nommage donnée.

    ``rules`` est un document JSON validé par
    ``anima.schemas.ingestion.ParserRules``. Le profil ``nyaa-tsundere-raws``
    est livré en dur (``is_builtin``) et sert de défaut ; il est duplicable
    depuis le panel pour servir de point de départ à un autre releaser.
    """

    __tablename__ = "parser_profiles"

    slug: Mapped[str] = mapped_column(String(64), nullable=False, unique=True)
    name: Mapped[str] = mapped_column(String(128), nullable=False)
    description: Mapped[str | None] = mapped_column(Text)
    is_builtin: Mapped[bool] = mapped_column(Boolean, nullable=False, default=False)
    rules: Mapped[dict[str, object]] = mapped_column(
        JSONB, nullable=False, server_default=text("'{}'::jsonb")
    )

    feeds: Mapped[list[FeedSource]] = relationship(back_populates="parser_profile")


class FeedSource(UUIDPrimaryKeyMixin, TimestampMixin, Base):
    """Un flux à collecter.

    Deux portées coexistent :

    - ``GLOBAL`` — géré par l'administration, alimente le catalogue public ;
    - ``USER``   — ajouté par un utilisateur dans ses paramètres avancés. Ses
      releases sont marquées ``OWNER_ONLY`` et restent invisibles pour les
      autres comptes.

    Les champs ``last_*`` existent pour que le panel puisse afficher un état
    en langage clair (« le site ne répond pas ») sans qu'on ait à lire des
    journaux serveur.
    """

    __tablename__ = "feed_sources"
    __table_args__ = (
        UniqueConstraint(
            "scope",
            "owner_user_id",
            "url",
            name="uq_feed_sources_scope_owner_user_id_url",
        ),
        Index("ix_feed_sources_enabled_priority", "enabled", text("priority DESC")),
        Index("ix_feed_sources_owner_user_id_scope", "owner_user_id", "scope"),
    )

    name: Mapped[str] = mapped_column(String(128), nullable=False)
    url: Mapped[str] = mapped_column(Text, nullable=False)
    kind: Mapped[FeedKind] = mapped_column(
        pg_enum(FeedKind, "feed_kind"), nullable=False, default=FeedKind.NYAA_RSS
    )
    scope: Mapped[FeedScope] = mapped_column(
        pg_enum(FeedScope, "feed_scope"), nullable=False, default=FeedScope.GLOBAL
    )
    owner_user_id: Mapped[uuid.UUID | None] = mapped_column(
        ForeignKey("users.id", ondelete="CASCADE"), index=True
    )
    parser_profile_id: Mapped[uuid.UUID | None] = mapped_column(
        ForeignKey("parser_profiles.id", ondelete="SET NULL")
    )

    enabled: Mapped[bool] = mapped_column(Boolean, nullable=False, default=True)
    priority: Mapped[int] = mapped_column(SmallInteger, nullable=False, default=100)
    poll_interval_seconds: Mapped[int] = mapped_column(Integer, nullable=False, default=900)

    # ── État visible dans le panel ─────────────────────────────────────────
    last_polled_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    last_success_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    last_status: Mapped[FeedStatus] = mapped_column(
        pg_enum(FeedStatus, "feed_status"), nullable=False, default=FeedStatus.NEVER_RUN
    )
    #: Message en français, destiné à un lecteur non technique.
    last_error: Mapped[str | None] = mapped_column(Text)
    consecutive_failures: Mapped[int] = mapped_column(Integer, nullable=False, default=0)

    #: En-têtes de cache conditionnel : évite de retélécharger un flux
    #: inchangé toutes les 15 minutes.
    etag: Mapped[str | None] = mapped_column(String(256))
    last_modified: Mapped[str | None] = mapped_column(String(64))

    stats: Mapped[dict[str, object]] = mapped_column(
        JSONB, nullable=False, server_default=text("'{}'::jsonb")
    )

    owner: Mapped[User | None] = relationship(back_populates="feed_sources")
    parser_profile: Mapped[ParserProfile | None] = relationship(back_populates="feeds")
    releases: Mapped[list[Release]] = relationship(back_populates="feed_source")
    runs: Mapped[list[IngestionRun]] = relationship(
        back_populates="feed_source", cascade="all, delete-orphan"
    )

    @property
    def is_healthy(self) -> bool:
        return self.last_status is FeedStatus.OK and self.consecutive_failures == 0


class IngestionRun(UUIDPrimaryKeyMixin, TimestampMixin, Base):
    """Trace d'une passe de collecte, pour l'affichage « dernière collecte »."""

    __tablename__ = "ingestion_runs"
    __table_args__ = (
        Index(
            "ix_ingestion_runs_feed_source_id_started_at", "feed_source_id", text("started_at DESC")
        ),
    )

    feed_source_id: Mapped[uuid.UUID] = mapped_column(
        ForeignKey("feed_sources.id", ondelete="CASCADE"), nullable=False
    )
    started_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), nullable=False)
    finished_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    status: Mapped[FeedStatus] = mapped_column(
        pg_enum(FeedStatus, "feed_status"), nullable=False, default=FeedStatus.OK
    )
    items_seen: Mapped[int] = mapped_column(Integer, nullable=False, default=0)
    items_new: Mapped[int] = mapped_column(Integer, nullable=False, default=0)
    items_duplicate: Mapped[int] = mapped_column(Integer, nullable=False, default=0)
    items_pending: Mapped[int] = mapped_column(Integer, nullable=False, default=0)
    items_failed: Mapped[int] = mapped_column(Integer, nullable=False, default=0)
    error: Mapped[str | None] = mapped_column(Text)

    feed_source: Mapped[FeedSource] = relationship(back_populates="runs")


class PendingMatch(UUIDPrimaryKeyMixin, TimestampMixin, Base):
    """Un titre que le rapprochement automatique n'a pas su trancher.

    Rien n'est jeté et rien ne crée de doublon silencieux : le cas atterrit
    dans une file que l'administration résout en un clic, ce qui crée l'alias
    correspondant. Le même titre ne se représentera jamais.
    """

    __tablename__ = "pending_matches"
    __table_args__ = (
        UniqueConstraint("normalized_title", name="uq_pending_matches_normalized_title"),
        Index("ix_pending_matches_status_created_at", "status", "created_at"),
    )

    raw_title: Mapped[str] = mapped_column(Text, nullable=False)
    normalized_title: Mapped[str] = mapped_column(Text, nullable=False)
    feed_source_id: Mapped[uuid.UUID | None] = mapped_column(
        ForeignKey("feed_sources.id", ondelete="SET NULL"), index=True
    )
    #: Résultat du parsing (saison, épisode, langue, qualité…), affiché tel
    #: quel dans le panel pour que la décision soit prise en connaissance de
    #: cause.
    parsed: Mapped[dict[str, object]] = mapped_column(
        JSONB, nullable=False, server_default=text("'{}'::jsonb")
    )
    #: Propositions classées : ``[{anime_id?, tmdb_id, title, score}, …]``.
    candidates: Mapped[list[dict[str, object]]] = mapped_column(
        JSONB, nullable=False, server_default=text("'[]'::jsonb")
    )
    occurrences: Mapped[int] = mapped_column(Integer, nullable=False, default=1)
    status: Mapped[MatchStatus] = mapped_column(
        pg_enum(MatchStatus, "match_status"), nullable=False, default=MatchStatus.PENDING
    )
    resolved_anime_id: Mapped[uuid.UUID | None] = mapped_column(
        ForeignKey("animes.id", ondelete="SET NULL")
    )
    resolved_by_id: Mapped[uuid.UUID | None] = mapped_column(
        ForeignKey("users.id", ondelete="SET NULL")
    )
    resolved_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
