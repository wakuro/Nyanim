"""Fabrique de l'application FastAPI.

Les ressources coûteuses — moteur SQLAlchemy, pool Redis, trousseau de clés —
sont créées **une fois** dans le ``lifespan`` et partagées par toutes les
requêtes du worker. Les instancier par requête multiplierait les connexions à
PgBouncer et lirait les clés RSA sur disque des milliers de fois par seconde.
"""

from __future__ import annotations

import secrets
import uuid
from collections.abc import AsyncIterator
from contextlib import asynccontextmanager

from arq import create_pool
from arq.connections import ArqRedis, RedisSettings
from fastapi import Depends, FastAPI, Request
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse
from fastapi.staticfiles import StaticFiles
from prometheus_fastapi_instrumentator import Instrumentator
from redis.asyncio import Redis

from anima.api.router import api_router, ws_router
from anima.core.config import Settings, get_settings
from anima.core.exceptions import AppError, PermissionDeniedError
from anima.core.logging import configure_logging, get_logger, request_id_var
from anima.core.security import KeyRing, TokenService
from anima.db.session import build_engine, build_session_factory
from anima.schemas.sync import SyncPushMessage
from anima.services.realtime import SyncBroadcaster

log = get_logger(__name__)


async def _build_arq_pool(settings: Settings) -> ArqRedis | None:
    """Ouvre la file arq, ou rend ``None`` si elle est injoignable.

    Un backend qui refuse de démarrer parce que la file est momentanément
    indisponible serait plus fragile que le problème qu'il signale : la
    lecture, la synchronisation et l'authentification n'en dépendent pas.
    Seules les routes qui enfilent une tâche s'en plaignent, et elles le font
    en clair.
    """
    try:
        return await create_pool(RedisSettings.from_dsn(str(settings.redis_url)))
    except Exception as exc:
        log.warning("worker.queue_unavailable", error=str(exc))
        return None


@asynccontextmanager
async def lifespan(app: FastAPI) -> AsyncIterator[None]:
    settings: Settings = get_settings()
    configure_logging(level=settings.log_level, json_output=settings.log_json)

    engine = build_engine(settings)
    redis = Redis.from_url(
        str(settings.redis_url),
        max_connections=settings.redis_max_connections,
        decode_responses=False,
    )
    keyring = KeyRing.from_settings(settings)
    # Un abonnement monopolise une connexion pendant toute la session. Le
    # séparer préserve les commandes HTTP, les publications et les baux.
    subscriptions = Redis.from_url(
        str(settings.redis_url),
        max_connections=settings.redis_max_connections,
        decode_responses=False,
    )
    broadcaster = SyncBroadcaster(redis, subscriptions=subscriptions)

    async def publish(message: SyncPushMessage) -> None:
        await broadcaster.publish(message)

    app.state.settings = settings
    app.state.engine = engine
    app.state.session_factory = build_session_factory(engine)
    app.state.redis = redis
    # File de tâches de fond. Les opérations longues — le rattrapage complet
    # d'un flux dure des minutes — n'ont rien à faire dans une requête HTTP :
    # elles y dépasseraient le délai de gunicorn en monopolisant un worker.
    app.state.arq_pool = await _build_arq_pool(settings)
    app.state.token_service = TokenService(settings, keyring)
    app.state.broadcaster = broadcaster
    app.state.sync_publisher = publish

    log.info(
        "app.started",
        environment=settings.environment,
        jwt_kid=keyring.active_kid,
    )
    try:
        yield
    finally:
        if (pool := getattr(app.state, "arq_pool", None)) is not None:
            await pool.aclose()
        await subscriptions.aclose()
        await redis.aclose()
        await engine.dispose()
        log.info("app.stopped")


def create_app() -> FastAPI:
    settings = get_settings()

    app = FastAPI(
        title="Nyanim API",
        version="0.1.0",
        description=(
            "Métadonnées et synchronisation multi-appareils pour une application "
            "de streaming d'anime en pair-à-pair. Le serveur ne stocke ni ne "
            "diffuse aucune vidéo."
        ),
        lifespan=lifespan,
        # La documentation interactive n'a rien à faire en production : elle
        # expose la surface complète de l'API, y compris les routes
        # d'administration.
        docs_url=None if settings.is_prod else "/docs",
        redoc_url=None if settings.is_prod else "/redoc",
        openapi_url=None if settings.is_prod else "/openapi.json",
    )

    app.add_middleware(
        CORSMiddleware,
        # Les clients sont natifs (Flutter) : ils n'appliquent pas la politique
        # d'origine croisée. On n'ouvre donc que ce qu'il faut à un éventuel
        # panel web.
        allow_origins=["http://localhost:3000"] if not settings.is_prod else [],
        allow_credentials=True,
        allow_methods=["*"],
        allow_headers=["*"],
    )

    @app.middleware("http")
    async def request_context(request: Request, call_next):  # type: ignore[no-untyped-def]
        request_id = request.headers.get("x-request-id") or str(uuid.uuid4())
        token = request_id_var.set(request_id)
        try:
            response = await call_next(request)
        finally:
            request_id_var.reset(token)
        response.headers["X-Request-ID"] = request_id
        return response

    @app.exception_handler(AppError)
    async def app_error_handler(request: Request, exc: AppError) -> JSONResponse:
        """Erreurs métier au format RFC 7807.

        Un format unique pour toutes les erreurs évite au client Flutter
        d'avoir à distinguer plusieurs formes de réponses d'échec.
        """
        response = JSONResponse(
            status_code=exc.status_code,
            content=exc.to_problem(instance=str(request.url.path)),
            media_type="application/problem+json",
        )
        if retry_after := exc.extra.get("retry_after"):
            response.headers["Retry-After"] = str(retry_after)
        return response

    @app.get("/health", tags=["ops"], include_in_schema=False)
    async def health() -> dict[str, str]:
        return {"status": "ok"}

    @app.get("/ready", tags=["ops"], include_in_schema=False)
    async def ready(request: Request) -> dict[str, str]:
        """Sonde de disponibilité : vérifie réellement les dépendances.

        Une sonde qui répond « ok » sans toucher Postgres ni Redis laisserait
        l'orchestrateur router du trafic vers un conteneur incapable de
        servir la moindre requête.
        """
        from sqlalchemy import text

        async with request.app.state.session_factory() as session:
            await session.execute(text("SELECT 1"))
        await request.app.state.redis.ping()
        return {"status": "ready"}

    app.include_router(api_router, prefix=settings.api_v1_prefix)
    app.include_router(ws_router)

    # Illustrations rapatriées. Montées même si le dossier est vide : le
    # créer ici plutôt qu'au premier téléchargement évite qu'une image
    # choisie tombe en 404 parce que Starlette a mémorisé un chemin absent.
    settings.media_root.mkdir(parents=True, exist_ok=True)
    app.mount(
        settings.media_url_prefix,
        StaticFiles(directory=settings.media_root),
        name="media",
    )

    if settings.metrics_enabled:

        def guard_metrics(request: Request) -> None:
            """Refuse ``/metrics`` sans le jeton attendu.

            La route est montée sur l'application publique : la passerelle la
            relaie comme le reste. Ouverte — et elle l'était, mesuré à 200 en
            production — elle livre la volumétrie, les latences et
            l'inventaire complet des routes, dont ``/api/admin/*``, que le
            masquage de ``/docs`` visait justement à ne pas divulguer.
            """
            expected = settings.metrics_token
            if not expected:
                return  # développement : pas de jeton configuré
            header = request.headers.get("authorization", "")
            presented = header.removeprefix("Bearer ").strip()
            # Comparaison sur des octets : `compare_digest` refuse deux `str`
            # dès qu'ils contiennent du non-ASCII, et lèverait alors une 500
            # au lieu de refuser proprement un jeton accentué.
            if not secrets.compare_digest(presented.encode(), expected.encode()):
                raise PermissionDeniedError("Accès aux métriques refusé.")

        Instrumentator(
            should_group_status_codes=True,
            excluded_handlers=["/health", "/ready", "/metrics"],
        ).instrument(app).expose(
            app,
            endpoint="/metrics",
            include_in_schema=False,
            dependencies=[Depends(guard_metrics)],
        )

    return app


app = create_app()
