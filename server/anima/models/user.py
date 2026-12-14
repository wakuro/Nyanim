"""Utilisateurs, appareils et préférences."""

from __future__ import annotations

import uuid
from datetime import datetime
from typing import TYPE_CHECKING

from sqlalchemy import (
    ARRAY,
    Boolean,
    DateTime,
    ForeignKey,
    Index,
    Integer,
    String,
    Text,
    UniqueConstraint,
    text,
)
from sqlalchemy.dialects.postgresql import JSONB
from sqlalchemy.orm import Mapped, mapped_column, relationship

from anima.db.base import Base, TimestampMixin, UUIDPrimaryKeyMixin
from anima.db.types import UserRole, pg_enum

if TYPE_CHECKING:
    from anima.models.auth import RefreshToken
    from anima.models.ingestion import FeedSource
    from anima.models.sync import UserAnimeState, UserEpisodeProgress


class User(UUIDPrimaryKeyMixin, TimestampMixin, Base):
    __tablename__ = "users"

    email: Mapped[str] = mapped_column(String(320), nullable=False, unique=True)
    #: Forme repliée de l'email (minuscules) : garantit qu'on ne crée pas deux
    #: comptes pour « Bob@x.com » et « bob@x.com ».
    email_normalized: Mapped[str] = mapped_column(String(320), nullable=False, unique=True)
    password_hash: Mapped[str] = mapped_column(Text, nullable=False)
    display_name: Mapped[str | None] = mapped_column(String(64))
    avatar_url: Mapped[str | None] = mapped_column(Text)

    role: Mapped[UserRole] = mapped_column(
        pg_enum(UserRole, "user_role"), nullable=False, default=UserRole.USER
    )
    is_active: Mapped[bool] = mapped_column(Boolean, nullable=False, default=True)
    is_email_verified: Mapped[bool] = mapped_column(Boolean, nullable=False, default=False)
    last_login_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))

    #: Optionnel : les comptes créés avant l'introduction des préférences
    #: n'en ont pas. La dépendance `get_user_preferences` les matérialise
    #: alors à la volée.
    preferences: Mapped[UserPreferences | None] = relationship(
        back_populates="user", uselist=False, cascade="all, delete-orphan", lazy="selectin"
    )
    devices: Mapped[list[UserDevice]] = relationship(
        back_populates="user", cascade="all, delete-orphan"
    )
    refresh_tokens: Mapped[list[RefreshToken]] = relationship(
        back_populates="user", cascade="all, delete-orphan"
    )
    anime_states: Mapped[list[UserAnimeState]] = relationship(
        back_populates="user", cascade="all, delete-orphan"
    )
    episode_progress: Mapped[list[UserEpisodeProgress]] = relationship(
        back_populates="user", cascade="all, delete-orphan"
    )
    feed_sources: Mapped[list[FeedSource]] = relationship(
        back_populates="owner", cascade="all, delete-orphan"
    )

    @property
    def is_admin(self) -> bool:
        return self.role is UserRole.ADMIN


class UserDevice(UUIDPrimaryKeyMixin, TimestampMixin, Base):
    """Appareil enregistré.

    Le moteur de synchronisation en a besoin pour deux raisons : ne pas
    renvoyer à un appareil l'écho de sa propre écriture, et pouvoir révoquer
    une lignée de jetons appareil par appareil.
    """

    __tablename__ = "user_devices"
    __table_args__ = (
        UniqueConstraint("user_id", "install_id", name="uq_user_devices_user_id_install_id"),
        Index("ix_user_devices_user_id_last_seen_at", "user_id", "last_seen_at"),
    )

    user_id: Mapped[uuid.UUID] = mapped_column(
        ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True
    )
    #: Identifiant stable généré par le client à la première installation.
    install_id: Mapped[str] = mapped_column(String(128), nullable=False)
    platform: Mapped[str] = mapped_column(String(16), nullable=False, default="unknown")
    model_name: Mapped[str | None] = mapped_column(String(128))
    app_version: Mapped[str | None] = mapped_column(String(32))
    last_seen_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    #: Dernière synchronisation confirmée — sert de repli si le client perd
    #: son curseur local.
    last_sync_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    is_revoked: Mapped[bool] = mapped_column(Boolean, nullable=False, default=False)

    user: Mapped[User] = relationship(back_populates="devices")


class UserPreferences(UUIDPrimaryKeyMixin, TimestampMixin, Base):
    """Préférences de lecture — le cœur de la sélection automatique de source.

    Les listes sont **ordonnées** : ``["vostfr", "vf"]`` ne veut pas dire la
    même chose que ``["vf", "vostfr"]``. Le sélecteur de source lit cet ordre
    comme une préférence décroissante.
    """

    __tablename__ = "user_preferences"

    user_id: Mapped[uuid.UUID] = mapped_column(
        ForeignKey("users.id", ondelete="CASCADE"), nullable=False, unique=True
    )

    preferred_langs: Mapped[list[str]] = mapped_column(
        ARRAY(Text), nullable=False, server_default=text("ARRAY['vostfr','vf']::text[]")
    )
    preferred_resolutions: Mapped[list[str]] = mapped_column(
        ARRAY(Text), nullable=False, server_default=text("ARRAY['1080p','720p']::text[]")
    )
    preferred_codecs: Mapped[list[str]] = mapped_column(
        ARRAY(Text), nullable=False, server_default=text("ARRAY['h264','h265','av1']::text[]")
    )
    max_file_size_mb: Mapped[int | None] = mapped_column(Integer)
    #: Plancher de santé du swarm. En P2P, une source magnifique sans seeders
    #: ne se lit pas : ce seuil déclasse une release mieux notée mais morte.
    min_seeders: Mapped[int] = mapped_column(Integer, nullable=False, default=5)
    data_saver: Mapped[bool] = mapped_column(Boolean, nullable=False, default=False)
    prefer_multi_audio: Mapped[bool] = mapped_column(Boolean, nullable=False, default=True)

    onboarding_completed: Mapped[bool] = mapped_column(Boolean, nullable=False, default=False)
    onboarding_completed_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))

    ui: Mapped[dict[str, object]] = mapped_column(
        JSONB, nullable=False, server_default=text("'{}'::jsonb")
    )

    user: Mapped[User] = relationship(back_populates="preferences")

    def selection_fingerprint(self) -> str:
        """Empreinte des critères influençant le choix de source.

        Sert de composant de clé de cache : des milliers d'utilisateurs
        partagent les mêmes réglages (1080p VOSTFR par défaut), donc une seule
        entrée Redis les sert tous.
        """
        parts = [
            ",".join(self.preferred_langs),
            ",".join(self.preferred_resolutions),
            ",".join(self.preferred_codecs),
            str(self.max_file_size_mb or 0),
            str(self.min_seeders),
            "1" if self.data_saver else "0",
            "1" if self.prefer_multi_audio else "0",
        ]
        return "|".join(parts)
