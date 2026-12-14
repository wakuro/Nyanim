"""Worker arq : tâches périodiques d'ingestion et d'agrégation.

Pourquoi arq ici
----------------
Toutes ces tâches sont **idempotentes et rejouables** : re-collecter un flux
ne peut pas créer de doublon, recalculer un agrégat donne le même résultat.
Elles n'ont donc besoin d'aucune garantie transactionnelle avec Postgres, et
la file Redis — déjà présente pour le cache — suffit largement. Les tâches
qui, elles, doivent être enfilées dans la même transaction qu'une écriture
métier passent par Procrastinate (voir :mod:`anima.workers.procrastinate_app`).
"""

from __future__ import annotations

from typing import Any

from arq import cron, func
from arq.connections import RedisSettings

from anima.core.config import get_settings
from anima.core.logging import configure_logging, get_logger
from anima.workers.tasks.ingestion_tasks import (
    backfill_feed,
    collect_due_feeds,
    hydrate_anime,
    hydrate_episode_sources,
    nightly_full_backfill,
    prune_expired,
    reconcile_watch_time,
    refresh_episode_metadata,
    refresh_popularity,
    resync_releasing_anime,
)

log = get_logger(__name__)


async def startup(ctx: dict[str, Any]) -> None:
    settings = get_settings()
    configure_logging(level=settings.log_level, json_output=settings.log_json)
    from redis.asyncio import Redis

    ctx["settings"] = settings
    ctx["redis"] = Redis.from_url(str(settings.redis_url), decode_responses=False)
    log.info("worker.started", kind="arq")


async def shutdown(ctx: dict[str, Any]) -> None:
    if redis := ctx.get("redis"):
        await redis.aclose()
    log.info("worker.stopped", kind="arq")


def _redis_settings() -> RedisSettings:
    return RedisSettings.from_dsn(str(get_settings().redis_url))


class WorkerSettings:
    """Configuration lue par la commande ``arq``."""

    functions = [
        collect_due_feeds,
        # Déclenchée à la demande depuis le panel, jamais par cron : elle lit
        # des dizaines de pages et ne doit pas concurrencer la collecte.
        backfill_feed,
        # Enfilée par l'ouverture d'une fiche incomplète, jamais par cron :
        # elle ne concerne que l'œuvre qu'un utilisateur regarde à l'instant.
        hydrate_anime,
        func(hydrate_episode_sources, keep_result=300),
        nightly_full_backfill,
        resync_releasing_anime,
        refresh_episode_metadata,
        refresh_popularity,
        reconcile_watch_time,
        prune_expired,
    ]

    cron_jobs = [
        # Le flux de référence publie plusieurs fois par jour ; un quart
        # d'heure suffit, et les requêtes conditionnelles (ETag) font que la
        # plupart de ces passages ne transfèrent aucune donnée.
        cron(collect_due_feeds, minute={0, 15, 30, 45}, run_at_startup=True),
        # Cartographie exhaustive : toutes les nuits à 02h00, 40 pages du
        # flux global même s'il n'est pas dû — ça attrape les séries dont
        # aucun épisode récent n'était dans le RSS et pré-remplit leurs
        # métadonnées TMDB pour que la recherche réponde instantanément.
        cron(nightly_full_backfill, hour=2, minute=0),
        # Sans cette tâche, ``next_airing_at`` resterait figé à la date lue à
        # la découverte de l'œuvre — jamais mise à jour une fois cataloguée.
        cron(resync_releasing_anime, minute={0, 30}, run_at_startup=True),
        # TMDB ne publie résumé et image qu'autour de la diffusion, alors
        # qu'une saison n'était importée qu'une fois, à la découverte de
        # l'œuvre : l'épisode du jour n'avait donc jamais de résumé.
        cron(refresh_episode_metadata, minute=23),
        # Alimente le « Top 10 du mois » de la page d'accueil.
        cron(refresh_popularity, minute=7),
        # Remet les compteurs de gamification en accord avec le journal réel.
        cron(reconcile_watch_time, hour=3, minute=20),
        # Purge : sans elle, les tables de jetons et de journaux de synchro
        # croissent sans fin.
        cron(prune_expired, hour=4, minute=0),
    ]

    on_startup = startup
    on_shutdown = shutdown
    redis_settings = _redis_settings()
    max_jobs = 8
    job_timeout = 600
    # Une tâche qui échoue est réessayée, mais pas indéfiniment : au-delà,
    # c'est un défaut à corriger, pas un aléa réseau.
    max_tries = 3
    keep_result = 3600
