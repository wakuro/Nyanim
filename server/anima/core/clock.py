"""Horloge injectable.

Tout le moteur de synchronisation arbitre des conflits à partir d'horodatages.
Passer par une fonction unique — plutôt que d'appeler ``datetime.now`` un peu
partout — rend ces arbitrages déterministes et testables (freezegun n'a qu'un
seul point à figer).
"""

from __future__ import annotations

from datetime import UTC, datetime, timedelta


def utcnow() -> datetime:
    """Instant courant, toujours *aware* et en UTC."""
    return datetime.now(UTC)


def ensure_aware(value: datetime) -> datetime:
    """Force un datetime en UTC *aware*.

    Un client peut envoyer un horodatage naïf ; le stocker tel quel corromprait
    toutes les comparaisons LWW ultérieures.
    """
    if value.tzinfo is None:
        return value.replace(tzinfo=UTC)
    return value.astimezone(UTC)


def clamp_client_timestamp(
    client_ts: datetime,
    *,
    now: datetime | None = None,
    tolerance_seconds: int = 60,
) -> tuple[datetime, bool]:
    """Borne un horodatage client à ``now + tolerance``.

    Retourne ``(horodatage_retenu, a_ete_clampe)``. On ne fait jamais confiance
    à l'horloge d'un appareil : une date future gagnerait tous les conflits LWW
    de façon permanente et l'utilisateur ne pourrait plus jamais mettre à jour
    l'état depuis un autre appareil.
    """
    now = now or utcnow()
    client_ts = ensure_aware(client_ts)
    ceiling = now + timedelta(seconds=tolerance_seconds)
    if client_ts > ceiling:
        return now, True
    return client_ts, False
