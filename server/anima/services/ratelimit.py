"""Limitation de débit à fenêtre glissante, en Lua.

Pourquoi un script Lua et pas trois commandes Redis
---------------------------------------------------
Un compteur naïf (``INCR`` puis ``EXPIRE``) laisse une fenêtre où deux
requêtes concurrentes lisent la même valeur et passent toutes les deux : sous
charge, la limite est systématiquement dépassée. Pire, un ``EXPIRE`` qui
n'arrive jamais à cause d'un crash entre les deux commandes fige le compteur
pour toujours.

Redis exécute un script Lua de façon **atomique**. Lecture, purge, décision et
écriture se font en une seule opération indivisible, et le script ne fait qu'un
aller-retour réseau au lieu de trois.

Fenêtre glissante plutôt que fenêtre fixe : avec des seaux d'une minute, un
client peut émettre son quota à 12:00:59 puis à nouveau à 12:01:00, soit le
double du débit autorisé sur une seconde. Le journal horodaté ci-dessous évite
cet effet de bord.
"""

from __future__ import annotations

import uuid
from dataclasses import dataclass

from redis.asyncio import Redis

from anima.core.clock import utcnow
from anima.core.exceptions import RateLimitedError

# KEYS[1] = clé du compartiment
# ARGV[1] = horodatage courant (ms), ARGV[2] = fenêtre (ms),
# ARGV[3] = quota,               ARGV[4] = identifiant unique de la requête
_SLIDING_WINDOW_LUA = """
local key    = KEYS[1]
local now    = tonumber(ARGV[1])
local window = tonumber(ARGV[2])
local limit  = tonumber(ARGV[3])
local member = ARGV[4]

-- Purge tout ce qui est sorti de la fenêtre.
redis.call('ZREMRANGEBYSCORE', key, 0, now - window)

local used = redis.call('ZCARD', key)
if used >= limit then
    local oldest = redis.call('ZRANGE', key, 0, 0, 'WITHSCORES')
    local retry = window
    if oldest[2] then
        retry = math.ceil((tonumber(oldest[2]) + window - now))
    end
    return {0, used, retry}
end

redis.call('ZADD', key, now, member)
-- L'expiration est reposée à chaque passage : une clé inactive disparaît
-- d'elle-même, sans tâche de nettoyage.
redis.call('PEXPIRE', key, window)
return {1, used + 1, 0}
"""


@dataclass(frozen=True, slots=True)
class RateLimitVerdict:
    allowed: bool
    used: int
    limit: int
    retry_after_ms: int

    @property
    def remaining(self) -> int:
        return max(0, self.limit - self.used)


class RateLimiter:
    def __init__(self, redis: Redis) -> None:
        self._redis = redis
        self._script = redis.register_script(_SLIDING_WINDOW_LUA)

    async def check(
        self,
        bucket: str,
        *,
        limit: int,
        window_seconds: int = 60,
        cost_id: str | None = None,
    ) -> RateLimitVerdict:
        now_ms = int(utcnow().timestamp() * 1000)
        # Membre unique par requête. `id(self)` ne l'était pas : le limiteur
        # est construit à chaque requête, et CPython réattribue volontiers
        # l'adresse d'un objet qui vient d'être libéré. Deux requêtes dans la
        # même milliseconde produisaient alors le même membre, et `ZADD` se
        # contentait de réécrire le score — la rafale ne comptait que pour une.
        member = cost_id or f"{now_ms}-{uuid.uuid4().hex}"
        raw = await self._script(
            keys=[f"ratelimit:{bucket}"],
            args=[now_ms, window_seconds * 1000, limit, member],
        )
        allowed, used, retry = (int(raw[0]), int(raw[1]), int(raw[2]))
        return RateLimitVerdict(allowed=bool(allowed), used=used, limit=limit, retry_after_ms=retry)

    async def enforce(
        self, bucket: str, *, limit: int, window_seconds: int = 60
    ) -> RateLimitVerdict:
        verdict = await self.check(bucket, limit=limit, window_seconds=window_seconds)
        if not verdict.allowed:
            raise RateLimitedError(
                "Trop de requêtes. Réessayez dans "
                f"{max(1, verdict.retry_after_ms // 1000)} seconde(s).",
                retry_after=max(1, verdict.retry_after_ms // 1000),
            )
        return verdict
