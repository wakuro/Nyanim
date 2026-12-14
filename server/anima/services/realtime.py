"""Diffusion temps réel des deltas de synchronisation, via Redis Pub/Sub.

Pourquoi Pub/Sub et pas un registre en mémoire
----------------------------------------------
En production, l'API tourne en plusieurs processus Gunicorn, potentiellement
sur plusieurs machines. L'iPhone d'un utilisateur peut donc être connecté au
worker n°3 pendant que son Mac écrit sur le worker n°7. Un dictionnaire de
connexions en mémoire ne verrait jamais l'autre moitié du parc : la
synchronisation temps réel fonctionnerait en développement et échouerait
silencieusement en production, une fois sur deux.

Redis sert ici de bus commun : chaque worker publie sur ``sync:user:{id}`` et
s'abonne pour ses propres connexions.

Le temps réel reste un **confort**, pas une garantie de livraison. Si un
message se perd — reconnexion, worker redémarré —, le delta-pull rattrape au
prochain cycle. C'est pour cela que rien, dans le protocole, ne dépend de la
réception d'un message WebSocket.
"""

from __future__ import annotations

import uuid
from collections.abc import AsyncIterator
from contextlib import asynccontextmanager

from redis.asyncio import Redis

from anima.core.logging import get_logger
from anima.core.metrics import ws_messages_published_total
from anima.schemas.sync import SyncPushMessage

log = get_logger(__name__)


def user_channel(user_id: uuid.UUID) -> str:
    return f"sync:user:{user_id}"


class SyncBroadcaster:
    def __init__(self, redis: Redis, *, subscriptions: Redis) -> None:
        self._redis = redis
        self._subscriptions = subscriptions

    async def publish(self, message: SyncPushMessage) -> None:
        await self._redis.publish(user_channel(message.user_id), message.model_dump_json())
        ws_messages_published_total.inc()

    @asynccontextmanager
    async def subscribe(self, user_id: uuid.UUID) -> AsyncIterator[AsyncIterator[str]]:
        """Abonnement au canal d'un utilisateur, refermé proprement à la sortie."""

        async def _iterator() -> AsyncIterator[str]:
            async for raw in pubsub.listen():
                if raw.get("type") != "message":
                    continue
                data = raw["data"]
                yield data.decode() if isinstance(data, bytes) else str(data)

        async with self._subscriptions.pubsub() as pubsub:
            await pubsub.subscribe(user_channel(user_id))
            yield _iterator()
