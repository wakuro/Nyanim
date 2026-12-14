"""Moteur et sessions SQLAlchemy, compatibles PgBouncer en mode transaction.

⚠️ Le point qui casse en production si on l'oublie
--------------------------------------------------
PgBouncer en mode ``transaction`` multiplexe plusieurs clients sur une même
connexion serveur. asyncpg, lui, crée par défaut des *prepared statements*
nommés côté serveur. Les deux ensemble produisent, sous charge :

    asyncpg.exceptions.DuplicatePreparedStatementError:
    prepared statement "__asyncpg_stmt_1__" already exists

D'où les trois réglages ci-dessous, non négociables :

1. ``poolclass=NullPool``       — PgBouncer *est* le pool. Empiler un pool
                                  SQLAlchemy par-dessus multiplierait les
                                  connexions au lieu de les économiser.
2. ``statement_cache_size=0``   — désactive le cache de requêtes asyncpg.
3. ``prepared_statement_cache_size=0`` — idem côté SQLAlchemy/asyncpg.

Le moteur « direct » contourne PgBouncer : il est réservé à Alembic (DDL,
advisory locks) et à Procrastinate (``LISTEN/NOTIFY``, incompatible avec le
mode transaction).
"""

from __future__ import annotations

from collections.abc import AsyncIterator
from contextlib import asynccontextmanager

from sqlalchemy.ext.asyncio import (
    AsyncEngine,
    AsyncSession,
    async_sessionmaker,
    create_async_engine,
)
from sqlalchemy.pool import NullPool

from anima.core.config import Settings


def build_engine(settings: Settings) -> AsyncEngine:
    """Moteur applicatif — passe par PgBouncer."""
    return create_async_engine(
        str(settings.database_url),
        echo=settings.db_echo,
        poolclass=NullPool,
        connect_args={
            "statement_cache_size": 0,
            "prepared_statement_cache_size": 0,
            "command_timeout": settings.db_command_timeout_s,
            "server_settings": {
                "application_name": "anima-api",
                "jit": "off",
                "statement_timeout": str(settings.db_statement_timeout_ms),
            },
        },
    )


def build_direct_engine(
    settings: Settings, *, application_name: str = "anima-direct"
) -> AsyncEngine:
    """Moteur direct — contourne PgBouncer (Alembic, Procrastinate, LISTEN/NOTIFY)."""
    return create_async_engine(
        str(settings.database_direct_url),
        echo=settings.db_echo,
        pool_size=5,
        max_overflow=5,
        pool_pre_ping=True,
        connect_args={"server_settings": {"application_name": application_name}},
    )


def build_session_factory(engine: AsyncEngine) -> async_sessionmaker[AsyncSession]:
    return async_sessionmaker(
        bind=engine,
        expire_on_commit=False,  # les objets restent lisibles après commit
        autoflush=False,
        class_=AsyncSession,
    )


@asynccontextmanager
async def session_scope(
    factory: async_sessionmaker[AsyncSession],
) -> AsyncIterator[AsyncSession]:
    """Session transactionnelle : commit à la sortie, rollback sur exception."""
    async with factory() as session:
        try:
            yield session
            await session.commit()
        except Exception:
            await session.rollback()
            raise
