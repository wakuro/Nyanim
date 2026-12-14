"""État V2 : compte comme seule clé étrangère, curseur et rejeux propres à V2."""

import uuid
from datetime import datetime
from typing import Any

from sqlalchemy import BigInteger, DateTime, ForeignKey, Index, String
from sqlalchemy.dialects.postgresql import JSONB
from sqlalchemy.orm import Mapped, mapped_column

from anima.db.base import Base


class _AccountRow:
    user_id: Mapped[uuid.UUID] = mapped_column(
        ForeignKey("users.id", ondelete="CASCADE"), primary_key=True, sort_order=-1
    )


class PortableCursor(_AccountRow, Base):
    __tablename__ = "portable_cursors"

    revision: Mapped[int] = mapped_column(BigInteger)


class PortableRequestLog(_AccountRow, Base):
    __tablename__ = "portable_request_logs"

    client_request_id: Mapped[str] = mapped_column(String(64), primary_key=True)
    revision: Mapped[int] = mapped_column(BigInteger)


class PortableState(_AccountRow, Base):
    """Une seule ligne par clé, y compris après suppression. Payload validé par le DTO V2."""

    __tablename__ = "portable_states"
    __table_args__ = (Index("ix_portable_states_user_id_revision", "user_id", "revision"),)

    entity: Mapped[str] = mapped_column(String(24), primary_key=True)
    key: Mapped[str] = mapped_column(String(192), primary_key=True)
    reset_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    revision: Mapped[int] = mapped_column(BigInteger)
    payload: Mapped[dict[str, Any]] = mapped_column(JSONB)


class PortableWatchSession(_AccountRow, Base):
    __tablename__ = "portable_watch_sessions"

    client_session_id: Mapped[str] = mapped_column(String(64), primary_key=True)
    payload: Mapped[dict[str, Any]] = mapped_column(JSONB)
