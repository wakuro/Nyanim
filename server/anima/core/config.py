"""Configuration applicative, chargée depuis l'environnement.

Point d'attention majeur : **deux** DSN Postgres sont nécessaires.

- ``database_url``        → passe par PgBouncer (6432), utilisé par l'API. C'est ce
                            qui permet à des milliers de clients mobiles d'ouvrir et
                            fermer des connexions sans épuiser Postgres.
- ``database_direct_url`` → attaque Postgres en direct (5432). Indispensable pour
                            Alembic (DDL + advisory locks) et pour Procrastinate qui
                            utilise ``LISTEN/NOTIFY``, incompatible avec le mode
                            transaction de PgBouncer.
"""

from __future__ import annotations

import json
from functools import lru_cache
from pathlib import Path
from typing import Annotated, Literal

from pydantic import Field, PostgresDsn, RedisDsn, field_validator
from pydantic_settings import BaseSettings, NoDecode, SettingsConfigDict

Environment = Literal["local", "dev", "staging", "prod"]


class Settings(BaseSettings):
    model_config = SettingsConfigDict(
        env_file=(".env", "../.env"),
        env_file_encoding="utf-8",
        extra="ignore",
        case_sensitive=False,
    )

    # ── Général ────────────────────────────────────────────────────────────
    environment: Environment = "local"
    debug: bool = False
    project_name: str = "Anima"
    api_v1_prefix: str = "/api"

    # ── Base de données ────────────────────────────────────────────────────
    database_url: PostgresDsn
    database_direct_url: PostgresDsn
    db_echo: bool = False
    db_statement_timeout_ms: int = 8_000
    db_command_timeout_s: float = 10.0

    # ── Redis ──────────────────────────────────────────────────────────────
    redis_url: RedisDsn
    redis_max_connections: int = 100

    # ── JWT / sécurité ─────────────────────────────────────────────────────
    jwt_private_key_path: Path = Path("./secrets/jwt_private.pem")
    jwt_public_key_path: Path = Path("./secrets/jwt_public.pem")
    jwt_key_id: str = "anima-k1"
    jwt_algorithm: Literal["RS256"] = "RS256"
    jwt_issuer: str = "anima.api"
    jwt_audience: str = "anima.client"
    access_token_ttl_seconds: int = 60 * 15  # 15 min
    refresh_token_ttl_seconds: int = 60 * 60 * 24 * 30  # 30 jours

    # ── Moteur de synchronisation ──────────────────────────────────────────
    sync_max_batch_items: int = 500
    #: Tolérance d'avance de l'horloge cliente. Au-delà, on rabat sur l'heure
    #: serveur : sans cela, un appareil réglé en 2030 gagnerait tous les
    #: conflits LWW, définitivement.
    sync_clock_skew_tolerance_seconds: int = 60
    sync_delta_page_size: int = 1_000

    # ── Cache ──────────────────────────────────────────────────────────────
    cache_home_ttl_seconds: int = 3_600
    cache_reco_ttl_seconds: int = 300
    cache_sources_ttl_seconds: int = 600
    #: Plus court que le cache de la page d'accueil : une date de diffusion
    #: qui traîne une heure de retard se voit, sur un planning.
    cache_simulcast_ttl_seconds: int = 900
    cache_ttl_jitter_ratio: float = 0.1
    cache_lock_timeout_seconds: int = 10

    # ── Rate limiting ──────────────────────────────────────────────────────
    ratelimit_enabled: bool = True
    ratelimit_anon_per_minute: int = 60
    ratelimit_user_per_minute: int = 240
    ratelimit_sync_per_minute: int = 60

    # ── Ingestion ──────────────────────────────────────────────────────────
    default_feed_url: str = "https://nyaa.si/?page=rss&u=Tsundere-Raws"
    feed_fetch_timeout_seconds: float = 20.0
    feed_max_response_bytes: int = 8 * 1024 * 1024
    feed_user_agent: str = "AnimaBot/0.1 (+https://anima.app)"
    #: Domaines autorisés pour les flux ajoutés par les utilisateurs.
    #: Garde-fou SSRF : sans allowlist, un flux « perso » pointant sur
    #: 169.254.169.254 ferait du serveur un proxy vers les métadonnées cloud.
    feed_allowed_hosts: Annotated[list[str], NoDecode] = Field(
        default_factory=lambda: ["nyaa.si", "www.nyaa.si"]
    )
    user_feed_quota: int = 5

    # ── Collecte paginée ───────────────────────────────────────────────────
    #: Pages lues au maximum par passe de rattrapage. 40 pages ≈ 3 000
    #: releases, ce qui couvre l'intégralité du compte de référence.
    scrape_max_pages: int = 40
    #: Pause entre deux pages. Lire quarante pages d'affilée sans attendre,
    #: c'est se faire bloquer — et le mériter.
    scrape_request_delay_seconds: float = 1.0

    # ── Intégrations ───────────────────────────────────────────────────────
    tmdb_api_url: str = "https://api.themoviedb.org/3"
    tmdb_api_key: str | None = None
    tmdb_match_threshold: float = 0.86
    #: Base des fichiers d'illustration TMDB. Sert à composer aussi bien la
    #: miniature du sélecteur d'images que l'original qu'on rapatrie.
    tmdb_image_url: str = "https://image.tmdb.org/t/p"

    # ── Illustrations rapatriées ───────────────────────────────────────────
    #: Où atterrissent les affiches choisies à la main. À monter en volume :
    #: le reste du conteneur est jetable, ces fichiers ne le sont pas.
    media_root: Path = Path("./data/media")
    #: Chemin public sous lequel elles sont servies. Relatif à dessein — la
    #: même base sert le développement et le NAS derrière son nom de domaine.
    media_url_prefix: str = "/media"
    # Gardé uniquement pour le Top 10 (trending). Tout l'enrichissement passe par TMDB.
    anilist_api_url: str = "https://graphql.anilist.co"

    # ── Lecture ────────────────────────────────────────────────────────────
    #: Passerelle BitTorrent → HTTP, jointe par le réseau interne pour
    #: préparer un flux.
    streamer_url: str = "http://streamer:8002"
    #: Ce que le **lecteur** doit appeler. L'adresse interne ne lui est pas
    #: joignable : c'est lui qui télécharge la vidéo, pas l'API. Vide, on
    #: retombe sur `streamer_url` — ce qui ne vaut qu'en développement.
    streamer_public_url: str | None = None
    #: Secret partagé qui signe le chemin de lecture. Sans lui, la passerelle
    #: serait un relais ouvert pour qui devine un `info_hash`.
    streamer_secret: str | None = None
    #: Durée de validité d'un lien de lecture. Assez long pour un épisode,
    #: assez court pour qu'un lien qui fuite ne serve pas éternellement.
    streamer_token_ttl_seconds: int = 6 * 3600

    # ── Observabilité ──────────────────────────────────────────────────────
    log_level: str = "INFO"
    log_json: bool = True
    metrics_enabled: bool = True
    #: Jeton exigé sur ``/metrics``. La route est montée sur l'application
    #: publique, donc relayée par la passerelle avec tout le reste : ouverte,
    #: elle livre la volumétrie, les latences et l'inventaire complet des
    #: routes — ``/api/admin/*`` compris, que le masquage de ``/docs`` en
    #: production visait justement à ne pas divulguer. Mesuré : elle répondait
    #: 200 en production. Vide, la route reste ouverte (développement).
    metrics_token: str | None = None

    # ── Confiance réseau ───────────────────────────────────────────────────
    #: Nombre de relais de confiance devant l'API. Nginx ajoute l'IP réelle en
    #: **fin** de ``X-Forwarded-For`` (``$proxy_add_x_forwarded_for``) : c'est
    #: donc le n-ième maillon **en partant de la fin** qui fait foi. Lire le
    #: premier, comme on le faisait, revenait à croire l'appelant sur parole.
    trusted_proxy_hops: int = 1

    # ── WebSocket ──────────────────────────────────────────────────────────
    ws_heartbeat_seconds: int = 30
    ws_max_connections_per_user: int = 8

    @field_validator("feed_allowed_hosts", mode="before")
    @classmethod
    def _split_hosts(cls, v: object) -> object:
        if isinstance(v, str) and v.lstrip().startswith(("[", '"')):
            v = json.loads(v)
        if isinstance(v, str):
            return [h.strip().lower() for h in v.split(",") if h.strip()]
        return v

    @property
    def is_prod(self) -> bool:
        return self.environment in ("staging", "prod")


@lru_cache(maxsize=1)
def get_settings() -> Settings:
    return Settings()  # type: ignore[call-arg]
