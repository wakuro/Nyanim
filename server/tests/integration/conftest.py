"""Fixtures des tests d'intégration.

Ces tests exigent un vrai Postgres : ils vérifient le comportement de
l'arbitrage LWW **sous concurrence**, ce qu'aucune simulation ne reproduit.
Sans base de test explicitement configurée, la suite est ignorée.

Portée des fixtures : le moteur est créé **par test**, pas par session.
asyncpg attache ses connexions à la boucle d'événements qui les a ouvertes ;
un moteur partagé entre plusieurs boucles produit des
« another operation is in progress » parfaitement déroutants. Le schéma, lui,
n'est construit qu'une fois — c'est la seule partie coûteuse.
"""

from __future__ import annotations

import asyncio
import os
from collections.abc import AsyncIterator

import pytest
import pytest_asyncio
from redis.asyncio import Redis
from sqlalchemy import text
from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker, create_async_engine

from anima.models import Base

DSN = os.getenv("TEST_DATABASE_URL")
REDIS_DSN = os.getenv("TEST_REDIS_URL")


async def _build_schema(dsn: str) -> None:
    engine = create_async_engine(dsn)
    try:
        async with engine.begin() as conn:
            await conn.execute(text("CREATE EXTENSION IF NOT EXISTS pg_trgm"))
            await conn.run_sync(Base.metadata.drop_all)
            await conn.run_sync(Base.metadata.create_all)
    finally:
        await engine.dispose()


@pytest.fixture(scope="session")
def database() -> str:
    """Construit le schéma une seule fois, dans sa propre boucle."""
    if not DSN:
        pytest.skip("Définissez TEST_DATABASE_URL vers une base de test jetable.")
    asyncio.run(_build_schema(DSN))
    return DSN


@pytest_asyncio.fixture
async def engine(database: str):  # type: ignore[no-untyped-def]
    engine = create_async_engine(database, echo=False)
    try:
        yield engine
    finally:
        await engine.dispose()


@pytest_asyncio.fixture
async def session_factory(engine) -> async_sessionmaker[AsyncSession]:  # type: ignore[no-untyped-def]
    return async_sessionmaker(engine, expire_on_commit=False)


@pytest_asyncio.fixture(autouse=True)
async def clean_tables(engine) -> None:  # type: ignore[no-untyped-def]
    """Table rase avant chaque test.

    Indispensable ici : ``AnimeAlias.normalized_title`` est unique **au niveau
    de la base**. Sans purge, le second test qui réinsère les mêmes alias
    échouerait — et il aurait raison, puisque c'est précisément cette
    contrainte qui empêche les fiches en double.

    ``TRUNCATE … CASCADE`` en une seule instruction : plus rapide que de
    supprimer table par table, et insensible à l'ordre des clés étrangères.
    """
    tables = ", ".join(f'"{t.name}"' for t in Base.metadata.sorted_tables)
    async with engine.begin() as conn:
        await conn.execute(text(f"TRUNCATE {tables} RESTART IDENTITY CASCADE"))


@pytest_asyncio.fixture
async def session(
    session_factory: async_sessionmaker[AsyncSession],
) -> AsyncIterator[AsyncSession]:
    async with session_factory() as session:
        yield session


@pytest_asyncio.fixture
async def redis() -> AsyncIterator[Redis]:
    """Connexion à la base Redis réservée aux tests de cache."""
    if not REDIS_DSN:
        pytest.skip("Définissez TEST_REDIS_URL vers une base Redis réservée aux tests.")
    client = Redis.from_url(REDIS_DSN, decode_responses=False)
    try:
        await client.flushdb()
        try:
            yield client
        finally:
            await client.flushdb()
    finally:
        await client.aclose()
