"""WebSocket de synchronisation temps réel.

Contrat avec le client
----------------------
1. Connexion sur ``/ws/sync?token=<access_token>``.
2. Le serveur répond ``{"type": "sync.ready", "revision": N}``.
3. Toute écriture d'un **autre** appareil du même compte arrive en
   ``{"type": "sync.delta", …}``.
4. Ping/pong applicatif pour détecter les connexions mortes.

Ce canal n'offre **aucune garantie de livraison**. À chaque (re)connexion, le
client doit appeler ``GET /api/sync/delta?since=<curseur>`` : c'est ce pull qui
assure la cohérence. Le WebSocket ne fait que supprimer l'attente entre deux
cycles — sans lui, mettre en pause sur iPhone et reprendre sur Mac imposerait
d'attendre le prochain sondage.

Pourquoi le jeton passe en paramètre d'URL
------------------------------------------
L'API WebSocket des navigateurs ne permet pas de fixer un en-tête
``Authorization``. Le jeton d'accès est court (15 min) et la connexion est en
TLS. Les paramètres sont retirés des journaux de négociation Uvicorn ; le
reverse proxy doit lui aussi journaliser le chemin sans la chaîne de requête.
"""

from __future__ import annotations

import asyncio
import contextlib
import uuid
from typing import Annotated

from fastapi import APIRouter, Query, WebSocket, WebSocketDisconnect
from redis.asyncio import Redis
from redis.exceptions import RedisError
from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker

from anima.core.clock import utcnow
from anima.core.config import Settings
from anima.core.exceptions import AuthenticationError
from anima.core.logging import get_logger
from anima.core.metrics import ws_active_connections
from anima.core.security import TokenPayload, TokenService, TokenType
from anima.models.user import User
from anima.schemas.sync import SyncPushMessage
from anima.services.auth_service import require_active_session
from anima.services.realtime import SyncBroadcaster
from anima.services.sync_service import SyncService

log = get_logger(__name__)

router = APIRouter(tags=["sync"])

# Codes de fermeture applicatifs (plage privée 4000-4999).
WS_CLOSE_UNAUTHORIZED = 4401
WS_CLOSE_TOO_MANY = 4429

# Un bail par connexion, avec l'horloge de Redis commune à tous les workers.
_CLAIM = """
local now = tonumber(redis.call('TIME')[1])
redis.call('ZREMRANGEBYSCORE', KEYS[1], '-inf', now)
if ARGV[4] == '1' then
    if not redis.call('ZSCORE', KEYS[1], ARGV[1]) then return 0 end
elseif redis.call('ZCARD', KEYS[1]) >= tonumber(ARGV[2]) then return 0 end
redis.call('ZADD', KEYS[1], now + tonumber(ARGV[3]), ARGV[1])
redis.call('EXPIRE', KEYS[1], ARGV[3])
return 1
"""


async def _claim(
    redis: Redis, key: str, member: str, limit: int, ttl: int, *, renew: bool = False
) -> bool:
    return bool(
        await redis.execute_command(  # type: ignore[no-untyped-call]
            "EVAL", _CLAIM, 1, key, member, limit, ttl, int(renew)
        )
    )


@router.websocket("/ws/sync")
async def sync_socket(
    websocket: WebSocket,
    token: Annotated[str | None, Query()] = None,
    since: Annotated[int | None, Query(ge=0)] = None,
) -> None:
    app = websocket.app
    settings: Settings = app.state.settings
    tokens: TokenService = app.state.token_service
    redis: Redis = app.state.redis
    session_factory: async_sessionmaker[AsyncSession] = app.state.session_factory

    if not token:
        await websocket.close(code=WS_CLOSE_UNAUTHORIZED, reason="Jeton manquant")
        return

    try:
        payload = tokens.decode(token, expected_type=TokenType.ACCESS)
        await require_active_session(redis, payload)
    except AuthenticationError:
        await websocket.close(code=WS_CLOSE_UNAUTHORIZED, reason="Jeton invalide")
        return

    user_id = payload.subject
    device_id = payload.device_id

    # Plafond par compte : sans lui, un client bogué qui reconnecte en boucle
    # épuiserait les descripteurs de fichiers du worker pour tout le monde.
    key = f"ws:slots:{user_id}"
    member = uuid.uuid4().hex
    interval = max(1, settings.ws_heartbeat_seconds)
    lease = (redis, key, member, settings.ws_max_connections_per_user, max(90, interval * 3))
    if not await _claim(*lease):
        await websocket.close(code=WS_CLOSE_TOO_MANY, reason="Trop de connexions")
        return

    ws_active_connections.inc()
    try:
        await websocket.accept()
        broadcaster: SyncBroadcaster = app.state.broadcaster
        async with session_factory() as session:
            user = await session.get(User, user_id)
            if user is None or not user.is_active:
                await websocket.close(code=WS_CLOSE_UNAUTHORIZED, reason="Compte inactif")
                return

            service = SyncService(session, settings)
            # Rattrapage immédiat : entre la dernière déconnexion et
            # maintenant, d'autres appareils ont pu écrire. Sans ce delta
            # d'ouverture, ces changements n'arriveraient qu'au prochain
            # sondage HTTP et la reprise de lecture serait fausse.
            delta = await service.fetch_delta(
                user_id=user_id, since_revision=since, exclude_device_id=device_id
            )

        await websocket.send_json(
            {
                "type": "sync.ready",
                "server_time": utcnow().isoformat(),
                "revision": delta.next_sync_token,
                "changes": delta.changes.model_dump(mode="json"),
            }
        )

        async with broadcaster.subscribe(user_id) as stream:
            pump = asyncio.create_task(_pump(websocket, stream, payload))
            heartbeat = asyncio.create_task(_heartbeat(websocket, interval, lease, payload))
            reader = asyncio.create_task(_read_client(websocket))
            tasks = {pump, heartbeat, reader}
            try:
                done, _ = await asyncio.wait(tasks, return_when=asyncio.FIRST_COMPLETED)
                for task in done:
                    task.result()
            finally:
                for task in tasks:
                    task.cancel()
                await asyncio.gather(*tasks, return_exceptions=True)

    except AuthenticationError:
        await websocket.close(code=WS_CLOSE_UNAUTHORIZED, reason="Session terminée")
    except WebSocketDisconnect:
        pass
    except Exception as exc:
        log.warning("ws.sync_error", user_id=str(user_id), error=str(exc))
    finally:
        ws_active_connections.dec()
        with contextlib.suppress(RuntimeError, WebSocketDisconnect):
            await websocket.close()
        try:
            await redis.zrem(key, member)
        except RedisError:
            # L'expiration du bail reste la garantie en cas de panne Redis.
            log.warning("ws.release_failed", user_id=str(user_id))


async def _check_access(redis: Redis, payload: TokenPayload) -> None:
    if utcnow().timestamp() >= payload.expires_at:
        raise AuthenticationError("Jeton expiré.")
    await require_active_session(redis, payload)


async def _pump(websocket: WebSocket, stream: object, payload: TokenPayload) -> None:
    """Relaie les deltas Redis vers le client, sans lui renvoyer son écho."""
    async for raw in stream:  # type: ignore[attr-defined]
        try:
            message = SyncPushMessage.model_validate_json(raw)
        except ValueError:
            continue
        # L'appareil émetteur a déjà l'information : la lui renvoyer le
        # ferait réappliquer sa propre écriture, avec un risque de boucle.
        if payload.device_id is not None and message.origin_device_id == payload.device_id:
            continue
        await _check_access(websocket.app.state.redis, payload)
        await websocket.send_text(message.model_dump_json())


async def _heartbeat(
    websocket: WebSocket,
    interval: int,
    lease: tuple[Redis, str, str, int, int],
    payload: TokenPayload,
) -> None:
    """Ping applicatif.

    Renouvelle le bail du worker. La détection des connexions mortes repose
    sur le ping/pong du transport WebSocket : les anciens clients ne répondent
    pas tous au ping JSON.
    """
    while True:
        await asyncio.sleep(interval)
        await _check_access(lease[0], payload)
        if not await _claim(*lease, renew=True):
            return
        await websocket.send_json({"type": "ping", "at": utcnow().isoformat()})


async def _read_client(websocket: WebSocket) -> None:
    """Consomme les pong et les trames inconnues jusqu'à la déconnexion.

    Aucune commande entrante : inutile de décoder du JSON ou d'imposer du
    texte. L'abonnement est déterminé par le compte authentifié.
    """
    while True:
        event = await websocket.receive()
        if event["type"] == "websocket.disconnect":
            raise WebSocketDisconnect(event["code"])
