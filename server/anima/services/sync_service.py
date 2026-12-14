"""Moteur de synchronisation multi-appareils (Last-Write-Wins).

Le problème
-----------
Un utilisateur met un épisode en pause à 12 min 34 s sur son iPhone dans le
métro, hors-ligne. Vingt minutes plus tard il ouvre macOS. Entre-temps, la
tablette du salon a peut-être écrit autre chose. Trois appareils, trois copies
divergentes, aucune autorité centrale au moment de l'écriture : c'est une
réplication multi-maîtres, et il faut la réconcilier sans jamais rien perdre.

La résolution en une seule requête
----------------------------------
L'implémentation naïve — lire la ligne, comparer en Python, réécrire — perd
des données dès que deux appareils synchronisent à quelques millisecondes
d'intervalle : les deux lisent la même valeur, les deux la réécrivent, la
première écriture disparaît. C'est le *lost update* classique.

Ici, c'est **Postgres qui arbitre**, à l'intérieur d'un seul
``INSERT … ON CONFLICT DO UPDATE`` :

- un prédicat ``WHERE`` décide si la ligne mérite d'être touchée ;
- des expressions ``CASE``/``GREATEST`` décident champ par champ qui gagne.

Aucune fenêtre entre la lecture et l'écriture : il n'y a pas de lecture.

Trois sémantiques de fusion, pas une
------------------------------------
Traiter tout l'état en LWW uniforme serait une erreur de conception :

===================== ============================================
Nature du champ       Règle de fusion
===================== ============================================
État (status, score)  LWW pur — la valeur la plus récente gagne.
Compteur cumulé       ``GREATEST`` — un total ne s'écrase jamais,
                      sinon l'utilisateur perd les heures
                      visionnées sur l'autre appareil.
Drapeau d'achèvement  Collant — ``OR``. Un épisode terminé ne se
                      « determine » jamais.
===================== ============================================
"""

from __future__ import annotations

import uuid
from collections.abc import Awaitable, Callable, Sequence
from dataclasses import dataclass, field
from datetime import datetime
from typing import Any

from sqlalchemy import Select, and_, func, or_, select, union_all, update
from sqlalchemy.dialects.postgresql import insert as pg_insert
from sqlalchemy.engine import RowMapping
from sqlalchemy.ext.asyncio import AsyncSession

from anima.core.clock import clamp_client_timestamp, utcnow
from anima.core.config import Settings
from anima.core.exceptions import ValidationError
from anima.core.logging import get_logger
from anima.core.metrics import (
    sync_batches_total,
    sync_clock_skew_total,
    sync_conflict_resolution_seconds,
    sync_items_total,
)
from anima.models.catalog import Anime, Episode
from anima.models.sync import (
    SyncRequestLog,
    UserAnimeState,
    UserEpisodeProgress,
    UserSyncCursor,
    WatchSession,
)
from anima.schemas.sync import (
    AnimeStateIn,
    AnimeStateOut,
    EpisodeProgressIn,
    EpisodeProgressOut,
    SyncApplied,
    SyncConflict,
    SyncDeltaResponse,
    SyncPushMessage,
    SyncServerChanges,
    SyncStateRequest,
    SyncStateResponse,
    WatchSessionIn,
)

log = get_logger(__name__)

#: Signature du publieur temps réel. Injecté pour que le service reste
#: testable sans Redis.
Publisher = Callable[[SyncPushMessage], Awaitable[None]]


@dataclass(slots=True)
class _BatchOutcome:
    applied_keys: set[uuid.UUID]
    conflicts: list[SyncConflict]
    changed_keys: set[uuid.UUID] = field(default_factory=set)


async def acquire_revision(session: AsyncSession, user_id: uuid.UUID, now: datetime) -> int:
    """Réserve la prochaine révision, en verrouillant la ligne curseur.

    L'``ON CONFLICT DO UPDATE`` sert ici d'*upsert verrouillant* : il crée la
    ligne au premier passage et, les fois suivantes, incrémente sous verrou
    exclusif. Deux appareils du même utilisateur ne peuvent donc pas obtenir
    la même révision, ni valider dans le désordre — sinon un delta-pull
    pourrait « sauter » une ligne déjà considérée comme lue.

    Publique parce que la synchronisation n'est plus la seule à écrire : une
    action serveur qui touche l'état d'un compte doit se numéroter dans la
    même suite, faute de quoi les appareils ne la verront jamais passer.
    """
    stmt = (
        pg_insert(UserSyncCursor)
        .values(user_id=user_id, revision=1, last_sync_at=now)
        .on_conflict_do_update(
            index_elements=[UserSyncCursor.user_id],
            set_={
                "revision": UserSyncCursor.__table__.c.revision + 1,
                "last_sync_at": now,
            },
        )
        .returning(UserSyncCursor.revision)
    )
    return int((await session.execute(stmt)).scalar_one())


class SyncService:
    def __init__(
        self,
        session: AsyncSession,
        settings: Settings,
        publisher: Publisher | None = None,
    ) -> None:
        self._session = session
        self._settings = settings
        self._publish = publisher

    # ─────────────────────────────────────────────────────────────────────
    # Point d'entrée
    # ─────────────────────────────────────────────────────────────────────
    async def apply_batch(
        self, *, user_id: uuid.UUID, payload: SyncStateRequest
    ) -> SyncStateResponse:
        total = payload.total_items()
        if total > self._settings.sync_max_batch_items:
            raise ValidationError(
                f"Lot trop volumineux : {total} éléments "
                f"(maximum {self._settings.sync_max_batch_items}). "
                "Découpez la synchronisation en plusieurs appels.",
            )

        with sync_conflict_resolution_seconds.time():
            now = utcnow()
            since_revision = payload.last_sync_token
            # Le test de rejeu se fait sous le même verrou que l'écriture.
            if payload.client_request_id:
                await self._session.execute(
                    pg_insert(UserSyncCursor)
                    .values(user_id=user_id, revision=0)
                    .on_conflict_do_nothing(index_elements=[UserSyncCursor.user_id])
                )
                current = await self._current_revision(user_id, exclusive=True)
                original_revision = await self._find_replay(user_id, payload.client_request_id)
                if original_revision is not None:
                    sync_batches_total.labels(result="replayed").inc()
                    response = await self._build_replay_response(
                        user_id=user_id,
                        payload=payload,
                        current_revision=current,
                        original_revision=original_revision,
                    )
                    await self._session.commit()
                    return response

            # 2. Verrou du curseur : sérialise les lots d'un même utilisateur
            #    et attribue une révision strictement croissante.
            revision = await self._acquire_revision(user_id, now)
            if since_revision is not None and since_revision >= revision:
                since_revision = None

            # 3. Normalisation des horodatages clients.
            skew = self._clamp_payload(payload, now=now)

            # 4. Écartement de ce qui ne désigne plus rien.
            payload = await self._sans_orphelins(payload)

            # 5. Résolution, arbitrée par Postgres.
            anime_outcome = await self._upsert_anime_states(
                user_id=user_id,
                device_id=payload.device_id,
                items=payload.anime_states,
                revision=revision,
            )
            progress_outcome = await self._upsert_episode_progress(
                user_id=user_id,
                device_id=payload.device_id,
                items=payload.episode_progress,
                revision=revision,
            )
            accepted, duplicates = await self._insert_watch_sessions(
                user_id=user_id, device_id=payload.device_id, items=payload.watch_sessions
            )

            # Inclut la forme canonique des écritures de cet appareil.
            changes, has_more, cursor = await self._collect_server_changes(
                user_id=user_id,
                since_revision=since_revision,
                exclude_device_id=None,
                up_to_revision=revision,
            )

            applied = SyncApplied(
                anime_states=sorted(anime_outcome.applied_keys),
                episode_progress=sorted(progress_outcome.applied_keys),
                watch_sessions_accepted=accepted,
                watch_sessions_duplicate=duplicates,
            )
            conflicts = anime_outcome.conflicts + progress_outcome.conflicts

            if payload.client_request_id:
                await self._record_request(
                    user_id=user_id,
                    client_request_id=payload.client_request_id,
                    revision=revision,
                    applied_count=len(applied.anime_states) + len(applied.episode_progress),
                    conflict_count=len(conflicts),
                )

            await self._touch_device(user_id, payload.device_id, now)
            await self._session.commit()

        sync_batches_total.labels(result="applied").inc()

        response = SyncStateResponse(
            server_time=now,
            next_sync_token=cursor,
            applied=applied,
            conflicts=conflicts,
            server_changes=changes,
            has_more=has_more,
            clock_skew_detected=skew,
        )

        # 6. Diffusion temps réel — **après** le commit. Publier avant
        #    exposerait les autres appareils à un état qui pourrait encore
        #    être annulé par un rollback.
        await self._broadcast(
            user_id=user_id,
            payload=payload,
            revision=revision,
            now=now,
            anime_keys=sorted(anime_outcome.changed_keys),
            progress_keys=sorted(progress_outcome.changed_keys),
        )
        return response

    # ─────────────────────────────────────────────────────────────────────
    # Rattrapage seul (GET /api/sync/delta)
    # ─────────────────────────────────────────────────────────────────────
    async def fetch_delta(
        self,
        *,
        user_id: uuid.UUID,
        since_revision: int | None,
        exclude_device_id: uuid.UUID | None = None,
    ) -> SyncDeltaResponse:
        current = await self._current_revision(user_id)
        changes, has_more, cursor = await self._collect_server_changes(
            user_id=user_id,
            since_revision=since_revision,
            exclude_device_id=exclude_device_id,
            up_to_revision=current,
        )
        return SyncDeltaResponse(
            server_time=utcnow(),
            next_sync_token=cursor,
            changes=changes,
            has_more=has_more,
        )

    # ─────────────────────────────────────────────────────────────────────
    # Curseur de révision
    # ─────────────────────────────────────────────────────────────────────
    async def _acquire_revision(self, user_id: uuid.UUID, now: datetime) -> int:
        return await acquire_revision(self._session, user_id, now)

    async def _current_revision(self, user_id: uuid.UUID, *, exclusive: bool = False) -> int:
        # Le verrou partagé garde les lignes à la même révision pendant les
        # différentes lectures qui composent une page.
        stmt = (
            select(UserSyncCursor.revision)
            .where(UserSyncCursor.user_id == user_id)
            .with_for_update(read=not exclusive)
        )
        return int((await self._session.execute(stmt)).scalar_one_or_none() or 0)

    # ─────────────────────────────────────────────────────────────────────
    # Horloges
    # ─────────────────────────────────────────────────────────────────────
    def _clamp_payload(self, payload: SyncStateRequest, *, now: datetime) -> bool:
        """Rabat les horodatages clients trop en avance sur l'heure serveur.

        Sans ce garde-fou, un appareil dont l'horloge est réglée en 2030
        gagnerait **tous** les conflits, définitivement : plus aucun autre
        appareil ne pourrait jamais mettre l'état à jour.
        """
        tolerance = self._settings.sync_clock_skew_tolerance_seconds
        skewed = False
        items: list[AnimeStateIn | EpisodeProgressIn] = [
            *payload.anime_states,
            *payload.episode_progress,
        ]
        for item in items:
            item.updated_at, was_clamped = clamp_client_timestamp(
                item.updated_at, now=now, tolerance_seconds=tolerance
            )
            skewed = skewed or was_clamped
        if skewed:
            sync_clock_skew_total.inc()
            log.warning("sync.clock_skew_clamped", device_id=str(payload.device_id))
        return skewed

    # ─────────────────────────────────────────────────────────────────────
    # UserAnimeState
    # ─────────────────────────────────────────────────────────────────────
    async def _sans_orphelins(self, payload: SyncStateRequest) -> SyncStateRequest:
        """Retire ce qui désigne une œuvre ou un épisode disparus du catalogue.

        Pourquoi ce filtre existe
        -------------------------
        Un appareil garde en local des progressions bien après que le
        catalogue a changé d'avis : une fiche fusionnée avec une autre, un
        épisode fantôme supprimé, une œuvre retirée parce qu'elle n'en était
        pas une. La ligne, elle, survit dans l'outbox du client.

        Sans ce filtre, une seule de ces lignes fait échouer **tout le lot**
        sur une violation de clé étrangère. Et comme le client renvoie le
        même lot tant qu'il n'est pas accepté, la synchronisation s'arrête
        définitivement : treize modifications parfaitement valides restent
        bloquées derrière une quatorzième qui ne pourra jamais passer.

        Le silence est délibéré
        -----------------------
        On ne remonte pas ces lignes comme des conflits. Un conflit se
        résout — il a une valeur serveur à appliquer. Ici il n'y a rien à
        appliquer : l'objet a disparu, et le client s'en débarrassera en
        recevant l'accusé de réception du lot. Le journal en garde trace,
        parce qu'un catalogue qui perd des œuvres mérite qu'on le sache.
        """
        anime_ids = {i.anime_id for i in payload.anime_states}
        anime_ids |= {i.anime_id for i in payload.episode_progress}
        anime_ids |= {i.anime_id for i in payload.watch_sessions}
        episode_ids = {i.episode_id for i in payload.episode_progress}
        episode_ids |= {i.episode_id for i in payload.watch_sessions if i.episode_id}

        connus_animes = await self._existants(Anime.id, anime_ids)
        connus_episodes = await self._existants(Episode.id, episode_ids)

        etats = [i for i in payload.anime_states if i.anime_id in connus_animes]
        progres = [
            i
            for i in payload.episode_progress
            if i.anime_id in connus_animes and i.episode_id in connus_episodes
        ]
        sessions = [
            i
            for i in payload.watch_sessions
            if i.anime_id in connus_animes
            and (i.episode_id is None or i.episode_id in connus_episodes)
        ]

        ecartes = (
            len(payload.anime_states)
            - len(etats)
            + len(payload.episode_progress)
            - len(progres)
            + len(payload.watch_sessions)
            - len(sessions)
        )
        if ecartes:
            log.info("sync.orphans_dropped", count=ecartes)
            return payload.model_copy(
                update={
                    "anime_states": etats,
                    "episode_progress": progres,
                    "watch_sessions": sessions,
                }
            )
        return payload

    async def _existants(self, colonne: Any, identifiants: set[uuid.UUID]) -> set[uuid.UUID]:
        """Ceux de ces identifiants qui existent encore, en une requête."""
        if not identifiants:
            return set()
        rows = await self._session.execute(select(colonne).where(colonne.in_(identifiants)))
        return set(rows.scalars())

    async def _upsert_anime_states(
        self,
        *,
        user_id: uuid.UUID,
        device_id: uuid.UUID,
        items: Sequence[AnimeStateIn],
        revision: int,
    ) -> _BatchOutcome:
        if not items:
            return _BatchOutcome(applied_keys=set(), conflicts=[])

        # Dédoublonnage intra-lot : un client bavard peut envoyer deux fois la
        # même clé. Postgres refuserait le lot entier
        # (« ON CONFLICT DO UPDATE ne peut affecter deux fois la même ligne »),
        # on ne garde donc que la version la plus récente de chaque clé.
        latest: dict[uuid.UUID, AnimeStateIn] = {}
        for item in items:
            known = latest.get(item.anime_id)
            if known is None or item.updated_at >= known.updated_at:
                latest[item.anime_id] = item

        rows = [
            {
                "user_id": user_id,
                "anime_id": item.anime_id,
                "status": item.status,
                "total_watch_time_seconds": item.total_watch_time_seconds,
                "episodes_watched": item.episodes_watched,
                "score": item.score,
                "is_favorite": item.is_favorite,
                "notes": item.notes,
                "started_at": item.started_at,
                "completed_at": item.completed_at,
                "is_deleted": item.is_deleted,
                "updated_at": item.updated_at,
                "revision": revision,
                "last_device_id": device_id,
            }
            for item in latest.values()
        ]

        table = UserAnimeState.__table__
        stmt = pg_insert(UserAnimeState).values(rows)
        excluded = stmt.excluded
        client_is_newer = table.c.updated_at < excluded.updated_at

        final = stmt.on_conflict_do_update(
            index_elements=[table.c.user_id, table.c.anime_id],
            set_={
                # ── LWW pur : champs d'état ────────────────────────────────
                "status": _pick(client_is_newer, excluded.status, table.c.status),
                "episodes_watched": _pick(
                    client_is_newer, excluded.episodes_watched, table.c.episodes_watched
                ),
                "score": _pick(client_is_newer, excluded.score, table.c.score),
                "is_favorite": _pick(client_is_newer, excluded.is_favorite, table.c.is_favorite),
                "notes": _pick(client_is_newer, excluded.notes, table.c.notes),
                "started_at": _pick(client_is_newer, excluded.started_at, table.c.started_at),
                "completed_at": _pick(client_is_newer, excluded.completed_at, table.c.completed_at),
                "is_deleted": _pick(client_is_newer, excluded.is_deleted, table.c.is_deleted),
                # ── Compteur : jamais écrasé ───────────────────────────────
                # Un total de visionnage se fusionne, il ne se remplace pas.
                "total_watch_time_seconds": func.greatest(
                    table.c.total_watch_time_seconds, excluded.total_watch_time_seconds
                ),
                # L'arbitre lui-même n'est jamais reculé.
                "updated_at": func.greatest(table.c.updated_at, excluded.updated_at),
                "revision": revision,
                "last_device_id": excluded.last_device_id,
            },
            # Sans ce prédicat, chaque synchronisation « toucherait » toutes
            # les lignes, ferait avancer leur révision, et rediffuserait aux
            # autres appareils un delta qui ne contient aucun changement.
            where=or_(
                client_is_newer,
                table.c.total_watch_time_seconds < excluded.total_watch_time_seconds,
            ),
        ).returning(table)

        result = await self._session.execute(final)
        returned = {row.anime_id: row for row in result.mappings().all()}

        return await self._classify(
            submitted={k: v.updated_at for k, v in latest.items()},
            returned=returned,
            entity="anime_state",
            to_out=lambda row: AnimeStateOut.model_validate(dict(row)),
            key_field="anime_id",
            user_id=user_id,
            model=UserAnimeState,
        )

    # ─────────────────────────────────────────────────────────────────────
    # UserEpisodeProgress
    # ─────────────────────────────────────────────────────────────────────
    async def _upsert_episode_progress(
        self,
        *,
        user_id: uuid.UUID,
        device_id: uuid.UUID,
        items: Sequence[EpisodeProgressIn],
        revision: int,
    ) -> _BatchOutcome:
        if not items:
            return _BatchOutcome(applied_keys=set(), conflicts=[])

        latest: dict[uuid.UUID, EpisodeProgressIn] = {}
        for item in items:
            known = latest.get(item.episode_id)
            if known is None or item.updated_at >= known.updated_at:
                latest[item.episode_id] = item

        rows = [
            {
                "user_id": user_id,
                "episode_id": item.episode_id,
                "anime_id": item.anime_id,
                "progress_seconds": item.progress_seconds,
                "duration_seconds": item.duration_seconds,
                "is_completed": item.is_completed,
                "completed_at": item.completed_at,
                "preferred_release_id": item.preferred_release_id,
                "preferred_audio_lang": item.preferred_audio_lang,
                "preferred_sub_lang": item.preferred_sub_lang,
                "is_deleted": item.is_deleted,
                "updated_at": item.updated_at,
                "revision": revision,
                "last_device_id": device_id,
            }
            for item in latest.values()
        ]

        table = UserEpisodeProgress.__table__
        stmt = pg_insert(UserEpisodeProgress).values(rows)
        excluded = stmt.excluded
        client_is_newer = table.c.updated_at < excluded.updated_at

        final = stmt.on_conflict_do_update(
            index_elements=[table.c.user_id, table.c.episode_id],
            set_={
                # LWW : la position de lecture peut légitimement reculer
                # (l'utilisateur rembobine), donc pas de GREATEST ici.
                "progress_seconds": _pick(
                    client_is_newer, excluded.progress_seconds, table.c.progress_seconds
                ),
                "duration_seconds": func.coalesce(
                    _pick(client_is_newer, excluded.duration_seconds, table.c.duration_seconds),
                    table.c.duration_seconds,
                ),
                # Drapeau collant : un épisode terminé sur un appareil l'est
                # partout. Le repasser à faux produirait des
                # « déterminaisons » fantômes très visibles côté utilisateur.
                "is_completed": or_(table.c.is_completed, excluded.is_completed),
                "completed_at": func.coalesce(table.c.completed_at, excluded.completed_at),
                "preferred_release_id": _pick(
                    client_is_newer, excluded.preferred_release_id, table.c.preferred_release_id
                ),
                "preferred_audio_lang": _pick(
                    client_is_newer, excluded.preferred_audio_lang, table.c.preferred_audio_lang
                ),
                "preferred_sub_lang": _pick(
                    client_is_newer, excluded.preferred_sub_lang, table.c.preferred_sub_lang
                ),
                "is_deleted": _pick(client_is_newer, excluded.is_deleted, table.c.is_deleted),
                "updated_at": func.greatest(table.c.updated_at, excluded.updated_at),
                "revision": revision,
                "last_device_id": excluded.last_device_id,
            },
            where=or_(
                client_is_newer,
                and_(table.c.is_completed.is_(False), excluded.is_completed.is_(True)),
            ),
        ).returning(table)

        result = await self._session.execute(final)
        returned = {row.episode_id: row for row in result.mappings().all()}

        return await self._classify(
            submitted={k: v.updated_at for k, v in latest.items()},
            returned=returned,
            entity="episode_progress",
            to_out=lambda row: EpisodeProgressOut.model_validate(dict(row)),
            key_field="episode_id",
            user_id=user_id,
            model=UserEpisodeProgress,
        )

    # ─────────────────────────────────────────────────────────────────────
    # Classification appliqué / conflit
    # ─────────────────────────────────────────────────────────────────────
    async def _classify(
        self,
        *,
        submitted: dict[uuid.UUID, datetime],
        returned: dict[uuid.UUID, Any],
        entity: str,
        to_out: Callable[[Any], AnimeStateOut | EpisodeProgressOut],
        key_field: str,
        user_id: uuid.UUID,
        model: type[UserAnimeState] | type[UserEpisodeProgress],
    ) -> _BatchOutcome:
        """Détermine, clé par clé, qui a gagné l'arbitrage.

        Astuce qui évite une requête : ``RETURNING`` rend l'état **final** de
        la ligne. Il suffit de comparer son ``updated_at`` à celui qui a été
        soumis :

        - égal       → l'écriture cliente a été retenue ;
        - postérieur → le serveur avait plus récent ; la ligne renvoyée *est*
          déjà la valeur que le client doit réappliquer.

        Restent les clés absentes de ``RETURNING`` : celles que le prédicat a
        entièrement écartées. Elles seules demandent une lecture — une seule,
        groupée pour tout le lot.
        """
        applied: set[uuid.UUID] = set()
        conflicts: list[SyncConflict] = []
        stale_keys: list[uuid.UUID] = []

        for key, client_ts in submitted.items():
            row = returned.get(key)
            if row is None:
                # Écarté par le prédicat : le serveur détient plus récent.
                stale_keys.append(key)
                sync_items_total.labels(entity=entity, outcome="stale").inc()
            elif row["updated_at"] > client_ts:
                # La ligne a bougé — compteur fusionné ou achèvement collant —
                # mais les champs d'état retenus viennent du serveur.
                conflicts.append(
                    SyncConflict(
                        entity=entity,  # type: ignore[arg-type]
                        key=key,
                        reason="counter_merged",
                        server_value=to_out(row),
                    )
                )
                sync_items_total.labels(entity=entity, outcome="stale").inc()
            else:
                applied.add(key)
                sync_items_total.labels(entity=entity, outcome="applied").inc()

        if stale_keys:
            column = getattr(model, key_field)
            stmt = select(model.__table__).where(
                and_(model.user_id == user_id, column.in_(stale_keys))
            )
            for row in (await self._session.execute(stmt)).mappings().all():
                conflicts.append(
                    SyncConflict(
                        entity=entity,  # type: ignore[arg-type]
                        key=row[key_field],
                        reason="stale_write",
                        server_value=to_out(row),
                    )
                )

        return _BatchOutcome(applied_keys=applied, conflicts=conflicts, changed_keys=set(returned))

    # ─────────────────────────────────────────────────────────────────────
    # WatchSession
    # ─────────────────────────────────────────────────────────────────────
    async def _insert_watch_sessions(
        self,
        *,
        user_id: uuid.UUID,
        device_id: uuid.UUID,
        items: Sequence[WatchSessionIn],
    ) -> tuple[int, int]:
        """Journalise les segments visionnés, en ignorant les rejeux.

        ``DO NOTHING`` sur ``(user_id, client_session_id)`` : un lot rejoué
        après une coupure réseau ne peut pas gonfler artificiellement le temps
        de visionnage.
        """
        if not items:
            return 0, 0

        seen: dict[str, WatchSessionIn] = {i.client_session_id: i for i in items}
        rows = [
            {
                "user_id": user_id,
                "anime_id": item.anime_id,
                "episode_id": item.episode_id,
                "device_id": device_id,
                "client_session_id": item.client_session_id,
                "started_at": item.started_at,
                "ended_at": item.ended_at,
                "watched_seconds": item.watched_seconds,
                "from_position_seconds": item.from_position_seconds,
                "to_position_seconds": item.to_position_seconds,
                "release_id": item.release_id,
            }
            for item in seen.values()
        ]
        table = WatchSession.__table__
        stmt = (
            pg_insert(WatchSession)
            .values(rows)
            .on_conflict_do_nothing(index_elements=[table.c.user_id, table.c.client_session_id])
            .returning(table.c.id)
        )
        accepted = len((await self._session.execute(stmt)).all())
        sync_items_total.labels(entity="watch_session", outcome="applied").inc(accepted)
        return accepted, len(rows) - accepted

    # ─────────────────────────────────────────────────────────────────────
    # Deltas serveur
    # ─────────────────────────────────────────────────────────────────────
    async def _collect_server_changes(
        self,
        *,
        user_id: uuid.UUID,
        since_revision: int | None,
        exclude_device_id: uuid.UUID | None,
        up_to_revision: int,
    ) -> tuple[SyncServerChanges, bool, int]:
        """Ce que les autres appareils ont écrit depuis le curseur du client.

        Le filtre porte sur ``revision`` et **jamais** sur ``updated_at`` : un
        appareil longtemps hors-ligne pousse des horodatages passés, donc
        antérieurs au curseur de son voisin. Filtrer sur l'horloge ferait
        manquer ces lignes en silence — c'est précisément le bug que tout ce
        module existe pour empêcher.
        """
        if since_revision is None or since_revision > up_to_revision:
            since_revision = 0
        page = max(1, self._settings.sync_delta_page_size)
        models = (UserAnimeState, UserEpisodeProgress)
        revisions = union_all(
            *(
                select(model.revision).where(
                    *self._delta_conditions(
                        model, user_id, since_revision, exclude_device_id, up_to_revision
                    )
                )
                for model in models
            )
        ).subquery()
        boundary = await self._session.scalar(
            select(revisions.c.revision).order_by(revisions.c.revision).offset(page - 1).limit(1)
        )
        # La taille est une cible : on termine toujours la dernière révision.
        cursor = int(boundary) if boundary is not None else up_to_revision
        has_more = cursor < up_to_revision and bool(
            await self._session.scalar(
                select(select(revisions.c.revision).where(revisions.c.revision > cursor).exists())
            )
        )
        if not has_more:
            cursor = up_to_revision
        anime_rows, progress_rows = [
            (
                await self._session.execute(
                    self._delta_query(model, user_id, since_revision, exclude_device_id, cursor)
                )
            )
            .mappings()
            .all()
            for model in models
        ]

        changes = SyncServerChanges(
            anime_states=[AnimeStateOut.model_validate(dict(r)) for r in anime_rows],
            episode_progress=[EpisodeProgressOut.model_validate(dict(r)) for r in progress_rows],
        )

        return changes, has_more, cursor

    @staticmethod
    def _delta_conditions(
        model: type[UserAnimeState] | type[UserEpisodeProgress],
        user_id: uuid.UUID,
        since_revision: int,
        exclude_device_id: uuid.UUID | None,
        up_to_revision: int,
    ) -> list[Any]:
        conditions = [
            model.user_id == user_id,
            model.revision > since_revision,
            model.revision <= up_to_revision,
        ]
        if exclude_device_id is not None:
            # Ne pas renvoyer à un appareil l'écho de sa propre écriture : il
            # la réappliquerait et pourrait entrer en boucle.
            conditions.append(
                or_(
                    model.last_device_id.is_(None),
                    model.last_device_id != exclude_device_id,
                )
            )
        return conditions

    @classmethod
    def _delta_query(
        cls,
        model: type[UserAnimeState] | type[UserEpisodeProgress],
        user_id: uuid.UUID,
        since_revision: int,
        exclude_device_id: uuid.UUID | None,
        up_to_revision: int,
    ) -> Select[Any]:
        return (
            select(model.__table__)
            .where(
                *cls._delta_conditions(
                    model, user_id, since_revision, exclude_device_id, up_to_revision
                )
            )
            .order_by(model.revision, model.id)
        )

    # ─────────────────────────────────────────────────────────────────────
    # Idempotence
    # ─────────────────────────────────────────────────────────────────────
    async def _find_replay(self, user_id: uuid.UUID, request_id: str) -> int | None:
        stmt = select(SyncRequestLog.revision).where(
            and_(
                SyncRequestLog.user_id == user_id,
                SyncRequestLog.client_request_id == request_id,
            )
        )
        value = (await self._session.execute(stmt)).scalar_one_or_none()
        return int(value) if value is not None else None

    async def _record_request(
        self,
        *,
        user_id: uuid.UUID,
        client_request_id: str,
        revision: int,
        applied_count: int,
        conflict_count: int,
    ) -> None:
        stmt = (
            pg_insert(SyncRequestLog)
            .values(
                user_id=user_id,
                client_request_id=client_request_id,
                revision=revision,
                applied_count=applied_count,
                conflict_count=conflict_count,
            )
            .on_conflict_do_nothing(
                index_elements=[
                    SyncRequestLog.__table__.c.user_id,
                    SyncRequestLog.__table__.c.client_request_id,
                ]
            )
        )
        await self._session.execute(stmt)

    async def _build_replay_response(
        self,
        *,
        user_id: uuid.UUID,
        payload: SyncStateRequest,
        current_revision: int,
        original_revision: int,
    ) -> SyncStateResponse:
        """Réponse d'un lot déjà traité : on ne réapplique rien.

        Le client reçoit malgré tout un delta à jour — il rejoue en général
        parce qu'il n'a jamais vu la première réponse.
        """
        since_revision = payload.last_sync_token
        if since_revision is not None and since_revision >= original_revision:
            since_revision = None
        changes, has_more, cursor = await self._collect_server_changes(
            user_id=user_id,
            since_revision=since_revision,
            exclude_device_id=None,
            up_to_revision=current_revision,
        )
        # Le rejeu peut venir d'un client qui n'a jamais reçu un conflit
        # (y compris une ligne antérieure à son curseur).
        conflicts = []
        for model, column, keys, entity in (
            (
                UserAnimeState,
                UserAnimeState.anime_id,
                {s.anime_id for s in payload.anime_states},
                "anime_state",
            ),
            (
                UserEpisodeProgress,
                UserEpisodeProgress.episode_id,
                {p.episode_id for p in payload.episode_progress},
                "episode_progress",
            ),
        ):
            if not keys:
                continue
            rows = await self._session.execute(
                select(model.__table__).where(model.user_id == user_id, column.in_(keys))
            )
            for row in rows.mappings():
                value = (
                    AnimeStateOut.model_validate(dict(row))
                    if entity == "anime_state"
                    else EpisodeProgressOut.model_validate(dict(row))
                )
                conflicts.append(
                    SyncConflict(
                        entity=entity,  # type: ignore[arg-type]
                        key=row[column.key],
                        reason="replayed",
                        server_value=value,
                    )
                )
        return SyncStateResponse(
            server_time=utcnow(),
            next_sync_token=cursor,
            applied=SyncApplied(),
            conflicts=conflicts,
            server_changes=changes,
            has_more=has_more,
            replayed=True,
        )

    # ─────────────────────────────────────────────────────────────────────
    # Divers
    # ─────────────────────────────────────────────────────────────────────
    async def _touch_device(self, user_id: uuid.UUID, device_id: uuid.UUID, now: datetime) -> None:
        from anima.models.user import UserDevice

        await self._session.execute(
            update(UserDevice)
            .where(and_(UserDevice.id == device_id, UserDevice.user_id == user_id))
            .values(last_seen_at=now, last_sync_at=now)
        )

    async def _broadcast(
        self,
        *,
        user_id: uuid.UUID,
        payload: SyncStateRequest,
        revision: int,
        now: datetime,
        anime_keys: Sequence[uuid.UUID],
        progress_keys: Sequence[uuid.UUID],
    ) -> None:
        if self._publish is None or not (anime_keys or progress_keys):
            return

        anime_rows: Sequence[RowMapping] = []
        if anime_keys:
            stmt = select(UserAnimeState.__table__).where(
                and_(
                    UserAnimeState.user_id == user_id,
                    UserAnimeState.anime_id.in_(list(anime_keys)),
                )
            )
            anime_rows = (await self._session.execute(stmt)).mappings().all()

        progress_rows: Sequence[RowMapping] = []
        if progress_keys:
            stmt = select(UserEpisodeProgress.__table__).where(
                and_(
                    UserEpisodeProgress.user_id == user_id,
                    UserEpisodeProgress.episode_id.in_(list(progress_keys)),
                )
            )
            progress_rows = (await self._session.execute(stmt)).mappings().all()

        message = SyncPushMessage(
            user_id=user_id,
            origin_device_id=payload.device_id,
            revision=revision,
            server_time=now,
            changes=SyncServerChanges(
                anime_states=[AnimeStateOut.model_validate(dict(r)) for r in anime_rows],
                episode_progress=[
                    EpisodeProgressOut.model_validate(dict(r)) for r in progress_rows
                ],
            ),
        )
        try:
            await self._publish(message)
        except Exception as exc:  # pragma: no cover - la diffusion est best-effort
            # Le temps réel est un confort, pas une garantie : le delta-pull
            # rattrapera. Un échec de publication ne doit jamais faire échouer
            # une synchronisation déjà validée en base.
            log.warning("sync.broadcast_failed", error=str(exc), user_id=str(user_id))


def _pick(condition: Any, when_true: Any, when_false: Any) -> Any:
    """``CASE WHEN condition THEN a ELSE b END``.

    Encapsulé pour que les tables de fusion ci-dessus se lisent comme des
    règles métier plutôt que comme du SQL.
    """
    from sqlalchemy import case

    return case((condition, when_true), else_=when_false)
