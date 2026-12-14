"""Releases : les variantes téléchargeables d'un épisode.

Un épisode a typiquement 2 à 4 releases (mesuré sur le flux réel : 2 en
médiane, jusqu'à 4). Elles diffèrent sur cinq axes — langue, résolution,
codec vidéo, plateforme d'origine, codec audio — et ne doivent **jamais**
apparaître comme des épisodes ou des fiches distincts.
"""

from __future__ import annotations

import uuid
from datetime import datetime
from typing import TYPE_CHECKING

from sqlalchemy import (
    ARRAY,
    BigInteger,
    Boolean,
    CheckConstraint,
    DateTime,
    ForeignKey,
    Index,
    Integer,
    String,
    Text,
    text,
)
from sqlalchemy.dialects.postgresql import JSONB
from sqlalchemy.orm import Mapped, mapped_column, relationship

from anima.db.base import Base, TimestampMixin, UUIDPrimaryKeyMixin
from anima.db.types import (
    AudioCodec,
    LanguageKind,
    ReleaseVisibility,
    Resolution,
    SourcePlatform,
    TakedownStatus,
    VideoCodec,
    pg_enum,
)

if TYPE_CHECKING:
    from anima.models.catalog import Episode
    from anima.models.ingestion import FeedSource
    from anima.models.user import User


class Release(UUIDPrimaryKeyMixin, TimestampMixin, Base):
    __tablename__ = "releases"
    __table_args__ = (
        # Clé d'idempotence de toute l'ingestion : re-scraper cent fois le
        # même flux ne peut pas créer de doublon.
        CheckConstraint("char_length(info_hash) = 40", name="info_hash_len"),
        Index(
            "ix_releases_episode_id_resolution_codec",
            "episode_id",
            "resolution",
            "video_codec",
            "language_kind",
        ),
        Index("ix_releases_episode_id_seeders", "episode_id", text("seeders DESC")),
        Index("ix_releases_published_at", text("published_at DESC NULLS LAST")),
        Index("ix_releases_visibility_takedown", "visibility", "takedown_status"),
    )

    episode_id: Mapped[uuid.UUID] = mapped_column(
        ForeignKey("episodes.id", ondelete="CASCADE"), nullable=False, index=True
    )
    feed_source_id: Mapped[uuid.UUID | None] = mapped_column(
        ForeignKey("feed_sources.id", ondelete="SET NULL"), index=True
    )
    #: Propriétaire, si la release provient d'un flux personnel. Une release
    #: issue d'un flux perso ne doit jamais polluer le catalogue public.
    owner_user_id: Mapped[uuid.UUID | None] = mapped_column(
        ForeignKey("users.id", ondelete="CASCADE"), index=True
    )

    # ── Identité du torrent ────────────────────────────────────────────────
    info_hash: Mapped[str] = mapped_column(String(40), nullable=False, unique=True)
    magnet_uri: Mapped[str] = mapped_column(Text, nullable=False)
    torrent_url: Mapped[str | None] = mapped_column(Text)
    external_id: Mapped[str | None] = mapped_column(String(64), index=True)
    raw_title: Mapped[str] = mapped_column(Text, nullable=False)
    release_group: Mapped[str | None] = mapped_column(String(64), index=True)

    # ── Axes de variation ──────────────────────────────────────────────────
    language_kind: Mapped[LanguageKind] = mapped_column(
        pg_enum(LanguageKind, "language_kind"), nullable=False, default=LanguageKind.UNKNOWN
    )
    #: Pistes audio réellement présentes dans le conteneur. Sur un MULTI, on
    #: y trouve ``['fr', 'ja']`` : le lecteur peut alors basculer en français
    #: sans retélécharger quoi que ce soit.
    audio_langs: Mapped[list[str]] = mapped_column(
        ARRAY(Text), nullable=False, server_default=text("ARRAY[]::text[]")
    )
    sub_langs: Mapped[list[str]] = mapped_column(
        ARRAY(Text), nullable=False, server_default=text("ARRAY[]::text[]")
    )
    resolution: Mapped[Resolution] = mapped_column(
        pg_enum(Resolution, "resolution"), nullable=False, default=Resolution.UNKNOWN
    )
    video_codec: Mapped[VideoCodec] = mapped_column(
        pg_enum(VideoCodec, "video_codec"), nullable=False, default=VideoCodec.UNKNOWN
    )
    audio_codec: Mapped[AudioCodec] = mapped_column(
        pg_enum(AudioCodec, "audio_codec"), nullable=False, default=AudioCodec.UNKNOWN
    )
    source_platform: Mapped[SourcePlatform] = mapped_column(
        pg_enum(SourcePlatform, "source_platform"), nullable=False, default=SourcePlatform.UNKNOWN
    )
    flags: Mapped[list[str]] = mapped_column(
        ARRAY(Text), nullable=False, server_default=text("ARRAY[]::text[]")
    )

    # ── Santé du swarm ─────────────────────────────────────────────────────
    # En P2P, ces trois nombres pèsent autant que la résolution : une release
    # AV1 à 26 seeders se lit moins bien qu'une x264 à 82, à qualité perçue
    # équivalente.
    size_bytes: Mapped[int] = mapped_column(BigInteger, nullable=False, default=0)
    seeders: Mapped[int] = mapped_column(Integer, nullable=False, default=0)
    leechers: Mapped[int] = mapped_column(Integer, nullable=False, default=0)
    completed_downloads: Mapped[int] = mapped_column(Integer, nullable=False, default=0)
    swarm_checked_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))

    # ── Publication & modération ───────────────────────────────────────────
    published_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    is_trusted: Mapped[bool] = mapped_column(Boolean, nullable=False, default=False)
    is_remake: Mapped[bool] = mapped_column(Boolean, nullable=False, default=False)
    visibility: Mapped[ReleaseVisibility] = mapped_column(
        pg_enum(ReleaseVisibility, "release_visibility"),
        nullable=False,
        default=ReleaseVisibility.PUBLIC,
    )
    #: Le retrait d'une entrée doit être une opération de données, jamais un
    #: correctif de code déployé dans l'urgence.
    takedown_status: Mapped[TakedownStatus] = mapped_column(
        pg_enum(TakedownStatus, "takedown_status"), nullable=False, default=TakedownStatus.ACTIVE
    )

    parsed: Mapped[dict[str, object]] = mapped_column(
        JSONB, nullable=False, server_default=text("'{}'::jsonb")
    )

    episode: Mapped[Episode] = relationship(back_populates="releases")
    feed_source: Mapped[FeedSource | None] = relationship(back_populates="releases")
    owner: Mapped[User | None] = relationship()

    # ── Aides de lecture ───────────────────────────────────────────────────
    @property
    def has_french_audio(self) -> bool:
        return "fr" in self.audio_langs

    @property
    def has_french_subs(self) -> bool:
        return "fr" in self.sub_langs

    @property
    def supports_inline_language_switch(self) -> bool:
        """Vrai si changer de langue ne demande pas un autre torrent."""
        return len(self.audio_langs) > 1

    @property
    def swarm_health(self) -> str:
        """Libellé lisible de la santé du swarm, pour l'UI du lecteur."""
        if self.seeders >= 50:
            return "excellent"
        if self.seeders >= 15:
            return "good"
        if self.seeders >= 5:
            return "fair"
        return "poor"


class TakedownRequest(UUIDPrimaryKeyMixin, TimestampMixin, Base):
    """Demande de retrait, traitée comme une donnée du système."""

    __tablename__ = "takedown_requests"

    info_hash: Mapped[str | None] = mapped_column(String(40), index=True)
    anime_id: Mapped[uuid.UUID | None] = mapped_column(
        ForeignKey("animes.id", ondelete="CASCADE"), index=True
    )
    requester: Mapped[str] = mapped_column(Text, nullable=False)
    reason: Mapped[str] = mapped_column(Text, nullable=False)
    status: Mapped[str] = mapped_column(String(16), nullable=False, default="open")
    handled_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    handled_by_id: Mapped[uuid.UUID | None] = mapped_column(
        ForeignKey("users.id", ondelete="SET NULL")
    )
    notes: Mapped[str | None] = mapped_column(Text)
