"""Synchronisation V2 : toutes les écritures d'un compte partagent le même verrou."""

import uuid
from collections import Counter
from datetime import datetime

from sqlalchemy import select, tuple_, update
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.ext.asyncio import AsyncSession

from anima.core.clock import clamp_client_timestamp, utcnow
from anima.core.config import Settings
from anima.core.exceptions import ValidationError
from anima.db.types import WatchStatus
from anima.models.portable_sync import (
    PortableCursor,
    PortableRequestLog,
    PortableState,
    PortableWatchSession,
)
from anima.models.user import UserDevice
from anima.schemas.portable_sync import (
    Entity,
    PortableAnimeIn,
    PortableAnimeOut,
    PortableApplied,
    PortableChanges,
    PortableConflict,
    PortableDeltaResponse,
    PortablePluginIn,
    PortablePluginOut,
    PortableProgressIn,
    PortableProgressOut,
    PortableSessionIn,
    PortableStateRequest,
    PortableStateResponse,
)

Item = PortableAnimeIn | PortableProgressIn | PortablePluginIn
Value = PortableAnimeOut | PortableProgressOut | PortablePluginOut
Key = tuple[Entity, str]


def _value(row: PortableState) -> Value:
    data = {**row.payload, "revision": row.revision}
    if row.entity == "anime_state":
        return PortableAnimeOut.model_validate(data)
    if row.entity == "episode_progress":
        return PortableProgressOut.model_validate(data)
    return PortablePluginOut.model_validate(data)


def _merge(client: Item, server: Value, reset_at: datetime | None = None) -> Item:
    """À égalité le serveur gagne. Les compteurs et l'achèvement échappent au LWW."""
    winner = client if client.updated_at > server.updated_at else server
    if isinstance(client, PortableAnimeIn) and isinstance(server, PortableAnimeOut):
        return winner.model_copy(
            update={
                "total_watch_time_seconds": max(
                    client.total_watch_time_seconds, server.total_watch_time_seconds
                ),
                # La progression est l'autorité pour les transitions vu/non vu.
                "episodes_watched": server.episodes_watched,
            }
        )
    if isinstance(client, PortableProgressIn) and isinstance(server, PortableProgressOut):
        # Une remise à zéro explicite sépare deux visionnages. Ne pas rétablir
        # l'achèvement antérieur lorsqu'un appareil hors ligne se reconnecte.
        if winner.is_deleted:
            return winner.model_copy(update={"is_completed": False, "completed_at": None})
        if (
            server.is_deleted
            or client.is_deleted
            or (reset_at is not None and min(client.updated_at, server.updated_at) <= reset_at)
        ):
            return winner
        return winner.model_copy(
            update={
                "is_completed": client.is_completed or server.is_completed,
                "completed_at": server.completed_at or client.completed_at,
                "duration_seconds": (
                    client.duration_seconds
                    if winner is client and client.duration_seconds is not None
                    else server.duration_seconds
                ),
            }
        )
    return winner


class PortableSyncService:
    def __init__(self, session: AsyncSession, settings: Settings) -> None:
        self._session = session
        self._settings = settings

    async def apply_batch(
        self, user_id: uuid.UUID, payload: PortableStateRequest
    ) -> PortableStateResponse:
        if payload.total_items() > self._settings.sync_max_batch_items:
            raise ValidationError("Lot trop volumineux. Découpez la synchronisation.")

        # Le verrou couvre la recherche du rejeu, la fusion et la construction du delta.
        # Deux appareils d'un compte ne peuvent ni lire un état périmé ni valider en désordre.
        await self._session.execute(
            insert(PortableCursor).values(user_id=user_id, revision=0).on_conflict_do_nothing()
        )
        cursor = await self._session.get(
            PortableCursor, user_id, with_for_update=True, populate_existing=True
        )
        assert cursor is not None
        now = utcnow()
        request_id = payload.client_request_id
        original = (
            await self._session.get(PortableRequestLog, (user_id, request_id))
            if request_id
            else None
        )
        since = payload.last_sync_token
        if original is not None:
            if since is not None and since >= original.revision:
                since = None
        else:
            if since is not None and since > cursor.revision:
                since = None
            cursor.revision += 1
            if request_id:
                self._session.add(
                    PortableRequestLog(
                        user_id=user_id, client_request_id=request_id, revision=cursor.revision
                    )
                )

        items, resets, activity, skew = self._items(payload, now)
        applied = PortableApplied()
        seconds: Counter[str] = Counter()
        if original is None and payload.watch_sessions:
            seconds = await self._sessions(user_id, payload.watch_sessions, applied)
        conflicts = await self._apply_items(
            user_id,
            items,
            cursor.revision,
            applied,
            seconds,
            resets,
            activity,
            replay=original is not None,
        )
        if original is None:
            await self._session.execute(
                update(UserDevice)
                .where(UserDevice.user_id == user_id, UserDevice.id == payload.device_id)
                .values(last_seen_at=now, last_sync_at=now)
            )
            await self._session.flush()

        delta = await self._page(user_id, since, cursor.revision)
        response = PortableStateResponse(
            server_time=now,
            next_sync_token=delta.next_sync_token,
            applied=applied,
            conflicts=conflicts,
            server_changes=delta.changes,
            has_more=delta.has_more,
            clock_skew_detected=skew,
            replayed=original is not None,
        )
        await self._session.commit()
        return response

    async def _sessions(
        self, user_id: uuid.UUID, sessions: list[PortableSessionIn], applied: PortableApplied
    ) -> Counter[str]:
        # Le verrou de compte sérialise aussi deux sauvegardes du même lecteur.
        latest: dict[str, PortableSessionIn] = {}
        for item in sessions:
            prev = latest.get(item.client_session_id)
            if prev is None or item.watched_seconds > prev.watched_seconds:
                latest[item.client_session_id] = item
        stmt = select(PortableWatchSession).where(
            PortableWatchSession.user_id == user_id,
            PortableWatchSession.client_session_id.in_(latest.keys()),
        )
        existing = {s.client_session_id: s for s in await self._session.scalars(stmt)}
        seconds: Counter[str] = Counter()
        for key, item in latest.items():
            row = existing.get(key)
            if row is not None and (
                row.payload["anime_id"] != item.anime_id
                or row.payload.get("episode_id") != item.episode_id
            ):
                continue
            delta = item.watched_seconds - (row.payload["watched_seconds"] if row else 0)
            if row is not None and delta <= 0:
                continue
            if row is None:
                row = PortableWatchSession(user_id=user_id, client_session_id=key)
                self._session.add(row)
            row.payload = item.model_dump(mode="json", exclude={"client_session_id"})
            if delta > 0:
                seconds[item.anime_id] += delta
            applied.watch_sessions_accepted += 1
        applied.watch_sessions_duplicate = len(sessions) - applied.watch_sessions_accepted
        return seconds

    def _items(
        self, payload: PortableStateRequest, now: datetime
    ) -> tuple[dict[Key, Item], dict[Key, datetime], dict[str, datetime], bool]:
        latest: dict[Key, Item] = {}
        resets: dict[Key, datetime] = {}
        activity: dict[str, datetime] = {}
        skew = False
        for session in payload.watch_sessions:
            started, clamped = clamp_client_timestamp(
                session.started_at,
                now=now,
                tolerance_seconds=self._settings.sync_clock_skew_tolerance_seconds,
            )
            skew |= clamped
            activity[session.anime_id] = max(activity.get(session.anime_id, started), started)
        items: list[tuple[Key, Item]] = [
            *((("anime_state", s.anime_id), s) for s in payload.anime_states),
            *((("episode_progress", p.episode_id), p) for p in payload.episode_progress),
            *((("plugin", plugin.id), plugin) for plugin in payload.plugins),
        ]
        for key, item in items:
            timestamp, clamped = clamp_client_timestamp(
                item.updated_at,
                now=now,
                tolerance_seconds=self._settings.sync_clock_skew_tolerance_seconds,
            )
            skew |= clamped
            if isinstance(item, PortableProgressIn):
                activity[item.anime_id] = max(activity.get(item.anime_id, timestamp), timestamp)
                if item.is_deleted:
                    # Même lot : « non vu » puis reprise, sans perdre la frontière.
                    resets[key] = max(resets.get(key, timestamp), timestamp)
                    item = item.model_copy(update={"is_completed": False, "completed_at": None})
            if key not in latest or timestamp >= latest[key].updated_at:
                latest[key] = item.model_copy(update={"updated_at": timestamp})
        return latest, resets, activity, skew

    async def _apply_items(
        self,
        user_id: uuid.UUID,
        items: dict[Key, Item],
        revision: int,
        applied: PortableApplied,
        seconds: Counter[str],
        resets: dict[Key, datetime],
        activity: dict[str, datetime],
        *,
        replay: bool,
    ) -> list[PortableConflict]:
        if not items and not seconds:
            return []
        works = set(seconds) | {
            p.anime_id for p in items.values() if isinstance(p, PortableProgressIn)
        }
        stmt = (
            select(PortableState)
            .where(
                PortableState.user_id == user_id,
                tuple_(PortableState.entity, PortableState.key).in_(
                    [*items, *(("anime_state", k) for k in works)]
                ),
            )
            .execution_options(populate_existing=True)
        )
        existing = {(r.entity, r.key): r for r in await self._session.scalars(stmt)}
        if not replay:
            # Déduire les transitions réelles après arbitrage, y compris « non vu ».
            counts: Counter[str] = Counter()
            for progress_key, progress in items.items():
                if not isinstance(progress, PortableProgressIn):
                    continue
                before = existing.get(progress_key)
                prior = _value(before) if before else None
                if before and prior:
                    reset = resets.get(progress_key)
                    if reset and reset > prior.updated_at:
                        before.reset_at = reset
                    after = _merge(progress, prior, before.reset_at)
                else:
                    after = progress
                assert isinstance(after, PortableProgressIn)
                seen = (
                    isinstance(prior, PortableProgressIn)
                    and prior.is_completed
                    and not prior.is_deleted
                )
                counts[progress.anime_id] += int(after.is_completed and not after.is_deleted) - int(
                    seen
                )
            for work in works:
                state_key: Key = ("anime_state", work)
                current = existing.get(state_key)
                incoming = items.get(state_key)
                if not seconds[work] and not counts[work] and incoming is None:
                    continue
                prev = _value(current) if current else None
                assert prev is None or isinstance(prev, PortableAnimeOut)
                assert incoming is None or isinstance(incoming, PortableAnimeIn)
                state = (
                    incoming
                    or prev
                    or PortableAnimeIn(
                        # L'heure de réception ne doit pas écraser un favori hors ligne.
                        anime_id=work,
                        status=WatchStatus.WATCHING,
                        updated_at=activity[work],
                    )
                )
                total = max(
                    state.total_watch_time_seconds,
                    (prev.total_watch_time_seconds if prev else 0) + seconds[work],
                )
                count = max(0, (prev.episodes_watched if prev else 0) + counts[work])
                if not prev:
                    count = max(count, state.episodes_watched)
                updates = {"total_watch_time_seconds": total, "episodes_watched": count}
                if (
                    current is not None
                    and prev is not None
                    and (total != prev.total_watch_time_seconds or count != prev.episodes_watched)
                ):
                    current.payload = {**current.payload, **updates}
                    current.revision = revision
                if incoming is not None or current is None:
                    items[state_key] = state.model_copy(update=updates)
        accepted = {
            "anime_state": applied.anime_states,
            "episode_progress": applied.episode_progress,
            "plugin": applied.plugins,
        }
        conflicts = []
        for (entity, key), item in sorted(items.items()):
            row = existing.get((entity, key))
            if replay:
                # La réponse perdue pouvait contenir un conflit antérieur au curseur.
                if row is not None:
                    conflicts.append(
                        PortableConflict(
                            entity=entity, key=key, reason="replayed", server_value=_value(row)
                        )
                    )
                continue
            if row is None:
                self._session.add(
                    PortableState(
                        user_id=user_id,
                        entity=entity,
                        key=key,
                        reset_at=resets.get((entity, key)),
                        revision=revision,
                        payload=item.model_dump(mode="json"),
                    )
                )
                accepted[entity].append(key)
                continue

            server = _value(row)
            merged = _merge(item, server, row.reset_at)
            data = merged.model_dump(mode="json", exclude={"revision"})
            changed = data != server.model_dump(mode="json", exclude={"revision"})
            if changed:
                row.payload = data
                row.revision = revision
            if item.updated_at > server.updated_at:
                accepted[entity].append(key)
            else:
                conflicts.append(
                    PortableConflict(
                        entity=entity,
                        key=key,
                        reason="counter_merged" if changed else "stale_write",
                        server_value=_value(row),
                    )
                )
        return conflicts

    async def fetch_delta(self, user_id: uuid.UUID, since: int | None) -> PortableDeltaResponse:
        revision = await self._session.scalar(
            select(PortableCursor.revision)
            .where(PortableCursor.user_id == user_id)
            .with_for_update(read=True)
        )
        return await self._page(user_id, since, revision or 0)

    async def _page(
        self, user_id: uuid.UUID, since: int | None, revision: int
    ) -> PortableDeltaResponse:
        if since is None or since > revision:
            since = 0
        # Une page peut dépasser la cible : ne jamais couper un lot entre deux pages.
        candidates = select(PortableState.revision).where(
            PortableState.user_id == user_id,
            PortableState.revision > since,
            PortableState.revision <= revision,
        )
        size = max(1, self._settings.sync_delta_page_size)
        boundary = await self._session.scalar(
            candidates.order_by(PortableState.revision).offset(size - 1).limit(1)
        )
        has_more = (
            boundary is not None
            and boundary < revision
            and bool(
                await self._session.scalar(
                    candidates.where(PortableState.revision > boundary).limit(1)
                )
            )
        )
        token = boundary if boundary is not None and has_more else revision
        stmt = (
            select(PortableState)
            .where(
                PortableState.user_id == user_id,
                PortableState.revision > since,
                PortableState.revision <= token,
            )
            .order_by(PortableState.revision, PortableState.entity, PortableState.key)
        )
        changes = PortableChanges()
        for row in await self._session.scalars(stmt):
            value = _value(row)
            if isinstance(value, PortableAnimeOut):
                changes.anime_states.append(value)
            elif isinstance(value, PortableProgressOut):
                changes.episode_progress.append(value)
            else:
                changes.plugins.append(value)
        return PortableDeltaResponse(
            server_time=utcnow(), next_sync_token=token, changes=changes, has_more=has_more
        )
