"""Socle SQLAlchemy 2.0 : base déclarative, mixins et conventions."""

from __future__ import annotations

import uuid
from datetime import datetime
from typing import Any

import uuid_utils
from sqlalchemy import DateTime, MetaData, func
from sqlalchemy.orm import DeclarativeBase, Mapped, mapped_column

# Conventions de nommage explicites : sans elles, Alembic génère des noms de
# contraintes différents selon les versions et les migrations deviennent
# irrémédiablement divergentes entre environnements.
NAMING_CONVENTION = {
    "ix": "ix_%(table_name)s_%(column_0_N_name)s",
    "uq": "uq_%(table_name)s_%(column_0_N_name)s",
    "ck": "ck_%(table_name)s_%(constraint_name)s",
    "fk": "fk_%(table_name)s_%(column_0_name)s_%(referred_table_name)s",
    "pk": "pk_%(table_name)s",
}


def uuid7() -> uuid.UUID:
    """UUID v7 : aléatoire mais **ordonné dans le temps**.

    Les UUID v4 sont catastrophiques comme clés primaires à grande échelle :
    chaque insertion tombe à un endroit aléatoire de l'index B-tree, ce qui
    fragmente les pages et fait chuter le taux de succès du cache. Un v7 porte
    l'horodatage en tête, donc les insertions restent quasi séquentielles.
    """
    return uuid.UUID(str(uuid_utils.uuid7()))


class Base(DeclarativeBase):
    metadata = MetaData(naming_convention=NAMING_CONVENTION)

    def __repr__(self) -> str:
        pk = getattr(self, "id", None)
        return f"<{type(self).__name__} id={pk}>"


class UUIDPrimaryKeyMixin:
    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid7, sort_order=-100)


class TimestampMixin:
    """``created_at`` / ``updated_at`` en TIMESTAMPTZ strict.

    ``server_default``/``onupdate`` sont volontairement côté serveur : c'est
    l'horloge de Postgres qui fait foi, jamais celle du processus Python — a
    fortiori jamais celle du client.
    """

    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), server_default=func.now(), nullable=False, sort_order=100
    )
    updated_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True),
        server_default=func.now(),
        onupdate=func.now(),
        nullable=False,
        sort_order=101,
    )


class SyncTimestampMixin:
    """Horodatage pour les entités **arbitrées en Last-Write-Wins**.

    Différence essentielle avec :class:`TimestampMixin` : ici ``updated_at``
    n'a **pas** de ``onupdate``. La valeur est fixée explicitement par le
    moteur de synchronisation à partir de l'horodatage client (clampé), car
    c'est cette valeur qui sert d'arbitre entre appareils. Un ``onupdate``
    l'écraserait à chaque écriture et détruirait la comparaison LWW.
    """

    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), server_default=func.now(), nullable=False, sort_order=100
    )
    updated_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), nullable=False, index=True, sort_order=101
    )
    #: Heure serveur de la dernière écriture — sert au delta-pull et au
    #: diagnostic, sans jamais interférer avec l'arbitrage LWW.
    server_updated_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True),
        server_default=func.now(),
        onupdate=func.now(),
        nullable=False,
        sort_order=102,
    )


def as_dict(instance: Base) -> dict[str, Any]:
    return {c.name: getattr(instance, c.name) for c in instance.__table__.columns}
