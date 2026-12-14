"""Cache Redis en mode *cache-aside*, avec protection contre l'avalanche.

Le problème qu'on évite
-----------------------
La route ``/api/home`` est identique pour tous les visiteurs anonymes et
coûteuse à calculer. Sans précaution, l'expiration de sa clé provoque un
*cache stampede* : les milliers de requêtes en vol constatent le vide au même
instant et recalculent **toutes** en parallèle. La base tombe précisément au
moment de plus forte charge — le cache aggrave alors la panne au lieu de la
prévenir.

Trois mécanismes complémentaires :

1. **Verrou de recalcul** — un seul appelant recalcule ; les autres attendent
   brièvement puis relisent.
2. **Service de la valeur périmée** (*stale-while-revalidate*) — pendant le
   recalcul, on continue à servir l'ancienne valeur. Une page d'accueil vieille
   de quelques secondes vaut infiniment mieux qu'une erreur 500.
3. **Gigue sur le TTL** — sans elle, tout ce qui a été mis en cache pendant un
   pic expire au même instant et recrée le pic à chaque cycle.
"""

from __future__ import annotations

import asyncio
import json
import random
import uuid
from collections.abc import Awaitable, Callable
from typing import Any, TypeVar

from redis.asyncio import Redis

from anima.core.config import Settings
from anima.core.logging import get_logger
from anima.core.metrics import cache_operations_total

log = get_logger(__name__)

T = TypeVar("T")

#: Marge pendant laquelle une valeur expirée reste servable.
STALE_GRACE_SECONDS = 120

# Publier et libérer dans la même opération : après expiration ou invalidation,
# un calcul tardif n'a plus autorité sur les données du nouveau propriétaire.
_FINISH = """
if redis.call('GET', KEYS[1]) ~= ARGV[1] then return 0 end
if #ARGV > 1 then
    redis.call('SET', KEYS[2], ARGV[2], 'EX', ARGV[3])
    redis.call('SET', KEYS[3], ARGV[2], 'EX', ARGV[4])
end
return redis.call('DEL', KEYS[1])
"""


class CacheService:
    def __init__(self, redis: Redis, settings: Settings) -> None:
        self._redis = redis
        self._settings = settings

    # ─────────────────────────────────────────────────────────────────────
    def _jittered(self, ttl: int) -> int:
        """TTL bruité, pour désynchroniser les expirations."""
        ratio = self._settings.cache_ttl_jitter_ratio
        return max(1, int(ttl * (1 + random.uniform(-ratio, ratio))))  # noqa: S311

    @staticmethod
    def _prefix(key: str) -> str:
        return key.split(":", 1)[0]

    # ─────────────────────────────────────────────────────────────────────
    async def get_json(self, key: str) -> Any | None:
        raw = await self._redis.get(key)
        if raw is None:
            cache_operations_total.labels(key_prefix=self._prefix(key), result="miss").inc()
            return None
        cache_operations_total.labels(key_prefix=self._prefix(key), result="hit").inc()
        return json.loads(raw)

    async def set_json(self, key: str, value: Any, *, ttl: int) -> None:
        payload = json.dumps(value, default=str, separators=(",", ":"))
        pipe = self._redis.pipeline()
        duration = self._jittered(ttl)
        pipe.set(key, payload, ex=duration)
        # Copie de secours, conservée plus longtemps que la valeur nominale :
        # c'est elle qui est servie pendant qu'un recalcul est en cours.
        pipe.set(f"{key}:stale", payload, ex=duration + STALE_GRACE_SECONDS)
        await pipe.execute()

    async def get_or_set(
        self,
        key: str,
        factory: Callable[[], Awaitable[T]],
        *,
        ttl: int,
        lock_timeout: int | None = None,
    ) -> T:
        """Lit la clé, ou la calcule une seule fois pour tous les appelants."""
        cached = await self.get_json(key)
        if cached is not None:
            return cached  # type: ignore[no-any-return]

        lock_key = f"{key}:lock"
        timeout = lock_timeout or self._settings.cache_lock_timeout_seconds
        owner = uuid.uuid4().hex
        acquired = await self._redis.set(lock_key, owner, nx=True, ex=timeout)

        if not acquired:
            # Quelqu'un d'autre recalcule déjà. On sert le périmé plutôt que
            # de faire la queue : l'utilisateur préfère une donnée d'il y a
            # trente secondes à une attente.
            stale = await self._redis.get(f"{key}:stale")
            if stale is not None:
                cache_operations_total.labels(
                    key_prefix=self._prefix(key), result="stale_hit"
                ).inc()
                return json.loads(stale)  # type: ignore[no-any-return]

            # Pas même de valeur périmée (démarrage à froid) : on patiente
            # brièvement, puis on recalcule quand même plutôt que d'échouer.
            cache_operations_total.labels(key_prefix=self._prefix(key), result="lock_wait").inc()
            for _ in range(int(timeout * 10)):
                await asyncio.sleep(0.1)
                if (retry := await self.get_json(key)) is not None:
                    return retry  # type: ignore[no-any-return]
                if await self._redis.set(lock_key, owner, nx=True, ex=timeout):
                    break
            else:
                # Attente bornée : répondre sans publier sous le bail d'un tiers.
                return await factory()

        publication: tuple[str, int, int] | tuple[()] = ()
        try:
            # Un autre producteur a pu terminer entre GET et SET NX.
            if (retry := await self.get_json(key)) is not None:
                return retry  # type: ignore[no-any-return]
            value = await factory()
            duration = self._jittered(ttl)
            payload = json.dumps(value, default=str, separators=(",", ":"))
            publication = (payload, duration, duration + STALE_GRACE_SECONDS)
            return value
        finally:
            await self._redis.execute_command(  # type: ignore[no-untyped-call]
                "EVAL", _FINISH, 3, lock_key, key, f"{key}:stale", owner, *publication
            )

    # ─────────────────────────────────────────────────────────────────────
    async def invalidate(self, *keys: str) -> None:
        if not keys:
            return
        await self._redis.delete(
            *keys, *[f"{k}:{suffix}" for k in keys for suffix in ("stale", "lock")]
        )

    async def bump_namespace(self, namespace: str) -> int:
        """Invalide en masse en incrémentant la version d'un espace de noms.

        ``DEL`` par motif impose un ``SCAN`` sur toute la base — coûteux et
        bloquant. Incrémenter un compteur de version rend au contraire toutes
        les anciennes clés inatteignables instantanément, et Redis les évince
        de lui-même à expiration.
        """
        return int(await self._redis.incr(f"cacheversion:{namespace}"))

    async def namespace_version(self, namespace: str) -> int:
        """Version courante, ``0`` tant que l'espace n'a jamais été purgé.

        ``0`` et non ``1`` : Redis initialise un compteur absent à ``0`` avant
        de l'incrémenter (``INCR`` sur une clé manquante rend ``1``). Un repli
        à ``1`` ici créait une ambiguïté silencieuse — le tout premier
        ``bump_namespace`` sur un espace de noms neuf laissait la version
        inchangée (``1`` avant, ``1`` après ``INCR`` depuis zéro), et
        l'invalidation qu'il était censé déclencher ne se produisait jamais.
        """
        value = await self._redis.get(f"cacheversion:{namespace}")
        return int(value) if value else 0

    async def versioned_key(self, namespace: str, *parts: str) -> str:
        version = await self.namespace_version(namespace)
        return ":".join([namespace, f"v{version}", *parts])
