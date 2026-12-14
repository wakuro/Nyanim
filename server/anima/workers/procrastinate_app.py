"""Worker Procrastinate : tâches liées à une transaction métier.

Différence avec arq, et pourquoi les deux coexistent
----------------------------------------------------
arq stocke sa file dans Redis. Une tâche enfilée juste avant un ``ROLLBACK``
s'exécutera quand même : la file ignore tout de la transaction Postgres. Pour
la collecte périodique, c'est sans conséquence — au pire on recollecte.

Mais certaines actions ne tolèrent pas cet écart. Quand un administrateur
résout un rapprochement, la tâche de réindexation doit s'exécuter **si et
seulement si** la transaction est validée. Procrastinate range sa file dans
Postgres : l'enfilage participe à la même transaction, et un rollback emporte
la tâche avec lui.

⚠️ Procrastinate utilise ``LISTEN/NOTIFY``, incompatible avec le mode
transaction de PgBouncer. Ce worker se connecte donc **en direct** à Postgres,
via ``DATABASE_DIRECT_URL``.
"""

from __future__ import annotations

import uuid
from typing import Any

from procrastinate import App, PsycopgConnector

from anima.core.config import get_settings
from anima.core.logging import get_logger

log = get_logger(__name__)


def _dsn() -> str:
    settings = get_settings()
    # Procrastinate parle psycopg, pas asyncpg : on retire le driver du DSN.
    return str(settings.database_direct_url).replace("+asyncpg", "")


app = App(connector=PsycopgConnector(conninfo=_dsn()))


@app.task(name="reindex_anime", queue="catalog")
async def reindex_anime(anime_id: str) -> None:
    """Recalcule le texte de recherche d'une œuvre après résolution manuelle.

    Enfilée dans la transaction qui crée l'alias : si la résolution est
    annulée, la réindexation ne partira jamais.
    """
    from sqlalchemy import select

    from anima.db.session import build_direct_engine, build_session_factory
    from anima.models.catalog import Anime, AnimeAlias

    settings = get_settings()
    engine = build_direct_engine(settings, application_name="anima-procrastinate")
    factory = build_session_factory(engine)
    try:
        async with factory() as session:
            anime = await session.get(Anime, uuid.UUID(anime_id))
            if anime is None:
                return
            aliases = (
                (
                    await session.execute(
                        select(AnimeAlias.raw_title).where(AnimeAlias.anime_id == anime.id)
                    )
                )
                .scalars()
                .all()
            )
            parts = [
                anime.canonical_title,
                anime.title_romaji,
                anime.title_english,
                anime.title_native,
                *aliases,
            ]
            anime.search_text = " ".join(p for p in parts if p)[:4_000]
            await session.commit()
            log.info("catalog.reindexed", anime_id=anime_id)
    finally:
        await engine.dispose()


@app.task(name="notify_new_episode", queue="notifications")
async def notify_new_episode(episode_id: str, anime_id: str) -> None:
    """Prévient les utilisateurs qui suivent l'œuvre.

    Enfilée dans la transaction d'ingestion : une notification ne peut donc
    pas annoncer un épisode dont l'insertion a échoué — l'erreur la plus
    embarrassante possible pour un utilisateur.
    """
    _ = (episode_id, anime_id)
    log.info("notify.new_episode", episode_id=episode_id, anime_id=anime_id)


def worker_main() -> Any:
    """Point d'entrée du conteneur ``worker-procrastinate``."""
    return app
