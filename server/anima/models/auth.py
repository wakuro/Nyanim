"""Jetons de rafraîchissement, avec rotation et détection de rejeu."""

from __future__ import annotations

import uuid
from datetime import datetime
from typing import TYPE_CHECKING

from sqlalchemy import Boolean, DateTime, ForeignKey, Index, String, Text
from sqlalchemy.orm import Mapped, mapped_column, relationship

from anima.db.base import Base, TimestampMixin, UUIDPrimaryKeyMixin

if TYPE_CHECKING:
    from anima.models.user import User, UserDevice


class RefreshToken(UUIDPrimaryKeyMixin, TimestampMixin, Base):
    """Un maillon d'une chaîne de rafraîchissement.

    Modèle de rotation avec détection de rejeu
    ------------------------------------------
    Chaque usage d'un refresh token en émet un nouveau et marque l'ancien
    comme consommé. Tous les maillons d'un même appareil partagent un
    ``family_id``.

    Si un jeton **déjà consommé** est présenté à nouveau, deux explications
    seulement : soit le client a rejoué une requête, soit un attaquant a volé
    le jeton. On ne peut pas les distinguer, donc on traite le cas comme un
    vol et on révoque **toute la famille** — l'attaquant et la victime sont
    déconnectés, la victime se reconnecte, l'attaquant n'a plus rien. Sans
    cette règle, un jeton volé reste exploitable indéfiniment par rotation
    silencieuse.
    """

    __tablename__ = "refresh_tokens"
    __table_args__ = (
        Index("ix_refresh_tokens_family_id_created_at", "family_id", "created_at"),
        Index("ix_refresh_tokens_user_id_expires_at", "user_id", "expires_at"),
    )

    user_id: Mapped[uuid.UUID] = mapped_column(
        ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True
    )
    device_id: Mapped[uuid.UUID | None] = mapped_column(
        ForeignKey("user_devices.id", ondelete="CASCADE"), index=True
    )

    #: Empreinte SHA-256 du jeton. Le jeton en clair n'est jamais stocké :
    #: une fuite de cette table ne permettrait pas de rejouer les sessions.
    token_hash: Mapped[str] = mapped_column(String(64), nullable=False, unique=True)
    #: Identifiant de lignée, partagé par toute la chaîne d'un appareil.
    family_id: Mapped[uuid.UUID] = mapped_column(nullable=False)
    jti: Mapped[uuid.UUID] = mapped_column(nullable=False, unique=True)

    expires_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), nullable=False)
    consumed_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    revoked_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    revoked_reason: Mapped[str | None] = mapped_column(String(64))
    #: Maillon suivant, pour reconstituer la chaîne lors d'un audit.
    replaced_by_id: Mapped[uuid.UUID | None] = mapped_column(
        ForeignKey("refresh_tokens.id", ondelete="SET NULL")
    )

    user_agent: Mapped[str | None] = mapped_column(Text)
    ip_address: Mapped[str | None] = mapped_column(String(45))

    user: Mapped[User] = relationship(back_populates="refresh_tokens")
    device: Mapped[UserDevice | None] = relationship()

    @property
    def is_usable(self) -> bool:
        return self.consumed_at is None and self.revoked_at is None


class RevokedTokenFamily(UUIDPrimaryKeyMixin, TimestampMixin, Base):
    """Trace d'audit des familles révoquées pour rejeu détecté."""

    __tablename__ = "revoked_token_families"

    family_id: Mapped[uuid.UUID] = mapped_column(nullable=False, unique=True)
    user_id: Mapped[uuid.UUID] = mapped_column(
        ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True
    )
    reason: Mapped[str] = mapped_column(String(64), nullable=False)
    detected_reuse: Mapped[bool] = mapped_column(Boolean, nullable=False, default=False)
