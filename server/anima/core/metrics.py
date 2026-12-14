"""Métriques Prometheus métier.

Les métriques d'infrastructure (connexions Postgres/PgBouncer, mémoire Redis)
viennent des exporters déclarés dans docker-compose.prod.yml. Ici, on n'expose
que ce que seule l'application peut savoir.
"""

from __future__ import annotations

from prometheus_client import Counter, Gauge, Histogram

sync_batches_total = Counter(
    "anima_sync_batches_total",
    "Lots de synchronisation traités.",
    ["result"],  # applied | replayed | rejected
)

sync_items_total = Counter(
    "anima_sync_items_total",
    "Éléments de synchronisation traités, par entité et par issue.",
    ["entity", "outcome"],  # outcome: applied | stale | unchanged
)

sync_clock_skew_total = Counter(
    "anima_sync_clock_skew_total",
    "Horodatages clients rabattus sur l'heure serveur (horloge en avance).",
)

sync_conflict_resolution_seconds = Histogram(
    "anima_sync_conflict_resolution_seconds",
    "Durée de résolution d'un lot de synchronisation.",
    buckets=(0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1.0, 2.5),
)

ws_active_connections = Gauge(
    "anima_ws_active_connections",
    "Connexions WebSocket de synchronisation actuellement ouvertes.",
)

ws_messages_published_total = Counter(
    "anima_ws_messages_published_total",
    "Deltas publiés sur Redis Pub/Sub à destination des appareils.",
)

cache_operations_total = Counter(
    "anima_cache_operations_total",
    "Opérations de cache.",
    ["key_prefix", "result"],  # hit | miss | stale_hit | lock_wait
)

ingestion_items_total = Counter(
    "anima_ingestion_items_total",
    "Items de flux traités.",
    ["feed", "outcome"],  # new | duplicate | pending_match | parse_error
)

ingestion_run_seconds = Histogram(
    "anima_ingestion_run_seconds",
    "Durée d'une passe d'ingestion complète.",
    buckets=(0.5, 1, 2.5, 5, 10, 30, 60, 120),
)

tmdb_requests_total = Counter(
    "anima_tmdb_requests_total",
    "Appels à TMDB pour le rapprochement des œuvres.",
    ["result"],
)

# Conservé uniquement pour le Top 10 (trending) — l'enrichissement passe par TMDB.
anilist_requests_total = Counter(
    "anima_anilist_requests_total",
    "Appels à AniList (Top 10 trending uniquement).",
    ["result"],
)
