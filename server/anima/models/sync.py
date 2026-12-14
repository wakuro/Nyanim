"""État utilisateur synchronisé entre appareils.

Trois horodatages, trois rôles distincts
----------------------------------------
C'est la subtilité centrale de ce module, et la source d'erreur la plus
fréquente dans ce genre de système :

``updated_at``        Horodatage **client** (clampé). C'est l'**arbitre** du
                      Last-Write-Wins. Il n'a délibérément pas de ``onupdate``,
                      sinon Postgres l'écraserait à chaque écriture et la
                      comparaison entre appareils perdrait tout son sens.

``server_updated_at`` Heure serveur de la dernière écriture. Diagnostic et
                      audit uniquement.

``revision``          Compteur **monotone par utilisateur**, attribué au moment
                      de l'écriture. C'est lui — et jamais ``updated_at`` — qui
                      sert de curseur au delta-pull.

Pourquoi le curseur ne peut pas être ``updated_at``
---------------------------------------------------
Un appareil hors-ligne depuis deux heures pousse des états portant des
horodatages **passés**. Si l'autre appareil interrogeait
``WHERE updated_at > dernier_sync``, il ne verrait jamais ces lignes : elles
sont plus anciennes que son curseur, alors qu'elles viennent d'être écrites.
Il manquerait silencieusement des données — exactement le bug que ce système
existe pour empêcher. ``revision`` suit l'ordre d'**écriture**, pas l'ordre
des horloges, et ne peut donc rien manquer.
"""

from __future__ import annotations

import uuid
from datetime import datetime
from typing import TYPE_CHECKING

from sqlalchemy import (
    BigInteger,
    Boolean,
    CheckConstraint,
    DateTime,
    ForeignKey,
    Index,
    Integer,
    SmallInteger,
    String,
    Text,
    UniqueConstraint,
)
from sqlalchemy.orm import Mapped, mapped_column, relationship

from anima.db.base import Base, SyncTimestampMixin, TimestampMixin, UUIDPrimaryKeyMixin
from anima.db.types import WatchStatus, pg_enum

if TYPE_CHECKING:
    from anima.models.catalog import Anime, Episode
    from anima.models.user import User


class UserSyncCursor(TimestampMixin, Base):
    """Compteur de révision monotone, une ligne par utilisateur.

    Sert deux objectifs d'un coup :

    1. **Ordonner les écritures.** Chaque lot de synchronisation verrouille
       cette ligne (``SELECT … FOR UPDATE``) et incrémente ``revision``. Les
       lots d'un même utilisateur sont donc sérialisés, et les révisions
       attribuées sont strictement croissantes — sans quoi deux transactions
       concurrentes pourraient valider dans le désordre et un delta-pull
       « sauterait » une ligne déjà comptée comme lue.
    2. **Donner un curseur opaque au client** (``next_sync_token``), qu'il
       renvoie tel quel sans rien avoir à interpréter.

    La contention est négligeable : le verrou ne concerne qu'un utilisateur et
    ses quelques appareils, pour la durée d'une transaction courte.
    """

    __tablename__ = "user_sync_cursors"

    user_id: Mapped[uuid.UUID] = mapped_column(
        ForeignKey("users.id", ondelete="CASCADE"), primary_key=True
    )
    revision: Mapped[int] = mapped_column(BigInteger, nullable=False, default=0)
    last_sync_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))


class UserAnimeState(UUIDPrimaryKeyMixin, SyncTimestampMixin, Base):
    """État d'une œuvre dans la bibliothèque d'un utilisateur."""

    __tablename__ = "user_anime_states"
    __table_args__ = (
        # Arme l'UPSERT conditionnel : sans cet index unique, pas de
        # ON CONFLICT, donc pas de résolution LWW atomique.
        UniqueConstraint("user_id", "anime_id", name="uq_user_anime_states_user_id_anime_id"),
        # Index du delta-pull. Il sert *toutes* les reprises de synchro.
        Index("ix_user_anime_states_user_id_revision", "user_id", "revision"),
        CheckConstraint("total_watch_time_seconds >= 0", name="watch_time_positive"),
        CheckConstraint("score IS NULL OR (score >= 0 AND score <= 100)", name="score_range"),
    )

    user_id: Mapped[uuid.UUID] = mapped_column(
        ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True
    )
    anime_id: Mapped[uuid.UUID] = mapped_column(
        ForeignKey("animes.id", ondelete="CASCADE"), nullable=False, index=True
    )

    status: Mapped[WatchStatus] = mapped_column(
        pg_enum(WatchStatus, "watch_status"), nullable=False, default=WatchStatus.PLAN_TO_WATCH
    )
    #: Cumul de visionnage. **Ne se réconcilie pas en LWW** : c'est un
    #: compteur, pas un état. Le service applique ``GREATEST(existant, reçu)``
    #: — sinon le dernier appareil à écrire effacerait les heures accumulées
    #: par l'autre, et la gamification deviendrait fausse. La vérité exacte
    #: est reconstruite à partir de :class:`WatchSession`.
    total_watch_time_seconds: Mapped[int] = mapped_column(Integer, nullable=False, default=0)
    episodes_watched: Mapped[int] = mapped_column(SmallInteger, nullable=False, default=0)
    score: Mapped[int | None] = mapped_column(SmallInteger)
    is_favorite: Mapped[bool] = mapped_column(Boolean, nullable=False, default=False)
    notes: Mapped[str | None] = mapped_column(Text)

    started_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    completed_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))

    #: Révision d'écriture — curseur du delta-pull (voir docstring du module).
    revision: Mapped[int] = mapped_column(BigInteger, nullable=False, default=0)
    #: Appareil émetteur, pour ne pas lui renvoyer l'écho de sa propre écriture.
    last_device_id: Mapped[uuid.UUID | None] = mapped_column(
        ForeignKey("user_devices.id", ondelete="SET NULL")
    )
    is_deleted: Mapped[bool] = mapped_column(Boolean, nullable=False, default=False)

    user: Mapped[User] = relationship(back_populates="anime_states")
    anime: Mapped[Anime] = relationship(back_populates="user_states")


class UserEpisodeProgress(UUIDPrimaryKeyMixin, SyncTimestampMixin, Base):
    """Position de lecture exacte sur un épisode."""

    __tablename__ = "user_episode_progress"
    __table_args__ = (
        UniqueConstraint(
            "user_id", "episode_id", name="uq_user_episode_progress_user_id_episode_id"
        ),
        Index("ix_user_episode_progress_user_id_revision", "user_id", "revision"),
        Index("ix_user_episode_progress_user_id_updated_at", "user_id", "updated_at"),
        CheckConstraint("progress_seconds >= 0", name="progress_positive"),
    )

    user_id: Mapped[uuid.UUID] = mapped_column(
        ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True
    )
    episode_id: Mapped[uuid.UUID] = mapped_column(
        ForeignKey("episodes.id", ondelete="CASCADE"), nullable=False, index=True
    )
    #: Dénormalisé volontairement : « reprendre la lecture » doit pouvoir se
    #: résoudre sans jointure sur ``episodes``.
    anime_id: Mapped[uuid.UUID] = mapped_column(
        ForeignKey("animes.id", ondelete="CASCADE"), nullable=False, index=True
    )

    #: La seconde exacte où l'utilisateur s'est arrêté.
    progress_seconds: Mapped[int] = mapped_column(Integer, nullable=False, default=0)
    duration_seconds: Mapped[int | None] = mapped_column(Integer)
    #: Drapeau **collant** : une fois vrai, une synchronisation ne le remet
    #: jamais à faux. Un épisode terminé sur un appareil l'est partout ; le
    #: contraire produirait des « déterminaisons » fantômes très visibles.
    is_completed: Mapped[bool] = mapped_column(Boolean, nullable=False, default=False)
    completed_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))

    #: Source choisie manuellement dans le lecteur. Synchronisée comme le
    #: reste : changer de source sur macOS doit se retrouver sur iPhone.
    preferred_release_id: Mapped[uuid.UUID | None] = mapped_column(
        ForeignKey("releases.id", ondelete="SET NULL")
    )
    #: Piste audio choisie sur une release MULTI (« fr » / « ja »).
    preferred_audio_lang: Mapped[str | None] = mapped_column(String(8))
    preferred_sub_lang: Mapped[str | None] = mapped_column(String(8))

    revision: Mapped[int] = mapped_column(BigInteger, nullable=False, default=0)
    last_device_id: Mapped[uuid.UUID | None] = mapped_column(
        ForeignKey("user_devices.id", ondelete="SET NULL")
    )
    is_deleted: Mapped[bool] = mapped_column(Boolean, nullable=False, default=False)

    user: Mapped[User] = relationship(back_populates="episode_progress")
    episode: Mapped[Episode] = relationship()

    @property
    def completion_ratio(self) -> float | None:
        if not self.duration_seconds:
            return None
        return min(1.0, self.progress_seconds / self.duration_seconds)


class WatchSession(UUIDPrimaryKeyMixin, TimestampMixin, Base):
    """Journal append-only des sessions de visionnage.

    Pourquoi cette table existe
    ---------------------------
    ``UserAnimeState.total_watch_time_seconds`` est une valeur agrégée, donc
    approximative dès qu'on synchronise plusieurs appareils : deux appareils
    ne peuvent pas fusionner correctement un compteur en se contentant de
    comparer des horodatages.

    Ici, chaque appareil pousse ses segments réellement visionnés. L'unicité
    de ``(user_id, client_session_id)`` rend le rejeu inoffensif : une
    synchronisation répétée après une coupure réseau n'invente pas d'heures.
    Un agrégat périodique recalcule alors le total exact, et le compteur
    approché n'est plus qu'un affichage optimiste entre deux recalculs.
    """

    __tablename__ = "watch_sessions"
    __table_args__ = (
        UniqueConstraint(
            "user_id",
            "client_session_id",
            name="uq_watch_sessions_user_id_client_session_id",
        ),
        Index("ix_watch_sessions_user_id_started_at", "user_id", "started_at"),
        Index("ix_watch_sessions_anime_id_started_at", "anime_id", "started_at"),
        CheckConstraint("watched_seconds >= 0", name="watched_positive"),
    )

    user_id: Mapped[uuid.UUID] = mapped_column(
        ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True
    )
    anime_id: Mapped[uuid.UUID] = mapped_column(
        ForeignKey("animes.id", ondelete="CASCADE"), nullable=False
    )
    episode_id: Mapped[uuid.UUID | None] = mapped_column(
        ForeignKey("episodes.id", ondelete="SET NULL"), index=True
    )
    device_id: Mapped[uuid.UUID | None] = mapped_column(
        ForeignKey("user_devices.id", ondelete="SET NULL")
    )
    #: Identifiant généré par le client — la clé d'idempotence du rejeu.
    client_session_id: Mapped[str] = mapped_column(String(64), nullable=False)

    started_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), nullable=False)
    ended_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    watched_seconds: Mapped[int] = mapped_column(Integer, nullable=False, default=0)
    from_position_seconds: Mapped[int] = mapped_column(Integer, nullable=False, default=0)
    to_position_seconds: Mapped[int] = mapped_column(Integer, nullable=False, default=0)
    release_id: Mapped[uuid.UUID | None] = mapped_column(
        ForeignKey("releases.id", ondelete="SET NULL")
    )


class SyncRequestLog(TimestampMixin, Base):
    """Idempotence des lots de synchronisation.

    Un client mobile qui perd le réseau juste après avoir émis un lot ne sait
    pas si le serveur l'a reçu ; il rejoue. Sans cette table, le rejeu
    reprendrait tout le travail et pourrait dupliquer des sessions de
    visionnage. Ici, le second appel reconnaît le ``client_request_id`` et
    renvoie la réponse d'origine.
    """

    __tablename__ = "sync_request_logs"
    __table_args__ = (Index("ix_sync_request_logs_created_at", "created_at"),)

    user_id: Mapped[uuid.UUID] = mapped_column(
        ForeignKey("users.id", ondelete="CASCADE"), primary_key=True
    )
    client_request_id: Mapped[str] = mapped_column(String(64), primary_key=True)
    revision: Mapped[int] = mapped_column(BigInteger, nullable=False)
    applied_count: Mapped[int] = mapped_column(Integer, nullable=False, default=0)
    conflict_count: Mapped[int] = mapped_column(Integer, nullable=False, default=0)
