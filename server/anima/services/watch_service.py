"""Marquer une œuvre entière vue, ou la démarquer.

Pourquoi ce n'est pas une écriture de synchronisation comme les autres
---------------------------------------------------------------------
La synchronisation traite ``is_completed`` comme un drapeau **collant** :
``or_(existant, reçu)``. C'est délibéré et c'est juste — un épisode terminé
sur le téléphone l'est aussi sur le Mac, et le contraire produirait des
« déterminaisons » fantômes chaque fois qu'un appareil en retard rejoue un
état ancien.

Mais ce raisonnement vaut pour un état *déduit du visionnage*. « Marquer
toute la série comme non vue » n'est pas un état déduit : c'est une décision,
prise une fois, sur un appareil, en connaissance de cause. Elle passe donc
par ici — écriture serveur autoritaire, numérotée dans la même suite de
révisions — plutôt que par le flux qui, par construction, ne saurait pas la
distinguer d'un retardataire.

Deux tables bougent ensemble
----------------------------
La progression par épisode, et le compteur de la fiche. Ne toucher que la
première laisserait la bibliothèque annoncer « 12 épisodes vus » sur une
série qu'on vient de remettre à zéro.
"""

from __future__ import annotations

import uuid
from datetime import UTC, datetime

from sqlalchemy import func, select
from sqlalchemy.dialects.postgresql import insert as pg_insert
from sqlalchemy.ext.asyncio import AsyncSession

from anima.db.types import WatchStatus
from anima.models.catalog import Episode
from anima.models.sync import UserAnimeState, UserEpisodeProgress
from anima.schemas.catalog import AnimeWatchedOut
from anima.services.sync_service import acquire_revision


async def set_watched(
    session: AsyncSession,
    user_id: uuid.UUID,
    anime_id: uuid.UUID,
    *,
    watched: bool,
    season_number: int | None = None,
    device_id: uuid.UUID | None = None,
) -> AnimeWatchedOut:
    """Applique le même état de visionnage à tous les épisodes d'une œuvre."""
    now = datetime.now(UTC)

    stmt = select(Episode.id).where(Episode.anime_id == anime_id)
    if season_number is not None:
        stmt = stmt.where(Episode.season_number == season_number)
    episode_ids = list((await session.execute(stmt)).scalars().all())
    if not episode_ids:
        return AnimeWatchedOut(episodes_changed=0, episodes_total=0)

    revision = await acquire_revision(session, user_id, now)

    lignes = [
        {
            "user_id": user_id,
            "episode_id": episode_id,
            "anime_id": anime_id,
            # Marquer vu sans position revient à annoncer « terminé » à un
            # lecteur qui reprendrait à zéro. On ne connaît pas la durée
            # ici ; laisser la position à zéro et le drapeau à vrai est la
            # seule combinaison que le lecteur interprète correctement.
            "progress_seconds": 0,
            "is_completed": watched,
            "completed_at": now if watched else None,
            "is_deleted": False,
            "updated_at": now,
            "revision": revision,
            "last_device_id": device_id,
        }
        for episode_id in episode_ids
    ]

    table = UserEpisodeProgress.__table__
    stmt_upsert = pg_insert(UserEpisodeProgress).values(lignes)
    excluded = stmt_upsert.excluded
    resultat = await session.execute(
        stmt_upsert.on_conflict_do_update(
            index_elements=[table.c.user_id, table.c.episode_id],
            set_={
                # Pas de ``or_`` ici, contrairement à la synchronisation :
                # c'est tout l'objet de ce service. Voir l'en-tête du module.
                "is_completed": excluded.is_completed,
                "completed_at": excluded.completed_at,
                # La position repart de zéro dans les deux sens : vu, il n'y
                # a plus rien à reprendre ; non vu, une barre de reprise à
                # mi-parcours contredirait le geste qu'on vient de faire.
                "progress_seconds": excluded.progress_seconds,
                "is_deleted": False,
                "updated_at": excluded.updated_at,
                "revision": excluded.revision,
                "last_device_id": excluded.last_device_id,
            },
            # Ne réécrire que ce qui change vraiment : repasser une série de
            # cent épisodes déjà vus ne doit pas produire cent lignes de
            # delta que tous les appareils rejoueraient pour rien.
            where=table.c.is_completed.is_distinct_from(excluded.is_completed),
        ).returning(table.c.id)
    )
    changes = len(resultat.all())

    await _sync_state(
        session, user_id, anime_id, now=now, revision=revision, device_id=device_id
    )

    return AnimeWatchedOut(episodes_changed=changes, episodes_total=len(episode_ids))


async def _sync_state(
    session: AsyncSession,
    user_id: uuid.UUID,
    anime_id: uuid.UUID,
    *,
    now: datetime,
    revision: int,
    device_id: uuid.UUID | None,
) -> None:
    """Réaligne le compteur de la fiche sur les épisodes réellement cochés.

    Recompté plutôt que déduit du geste : marquer une seule saison vue sur
    une œuvre qui en compte quatre ne rend pas l'œuvre terminée, et un
    compteur qui affirmerait le contraire serait faux dès le premier usage
    du filtre par saison.
    """
    vus = int(
        (
            await session.execute(
                select(func.count())
                .select_from(UserEpisodeProgress)
                .where(
                    UserEpisodeProgress.user_id == user_id,
                    UserEpisodeProgress.anime_id == anime_id,
                    UserEpisodeProgress.is_completed.is_(True),
                    UserEpisodeProgress.is_deleted.is_(False),
                )
            )
        ).scalar_one()
    )
    total = int(
        (
            await session.execute(
                select(func.count()).select_from(Episode).where(Episode.anime_id == anime_id)
            )
        ).scalar_one()
    )

    if vus == 0:
        statut = WatchStatus.PLAN_TO_WATCH
    elif total and vus >= total:
        statut = WatchStatus.COMPLETED
    else:
        statut = WatchStatus.WATCHING

    table = UserAnimeState.__table__
    stmt = pg_insert(UserAnimeState).values(
        user_id=user_id,
        anime_id=anime_id,
        status=statut,
        episodes_watched=vus,
        total_watch_time_seconds=0,
        started_at=now if vus else None,
        completed_at=now if statut is WatchStatus.COMPLETED else None,
        is_deleted=False,
        updated_at=now,
        revision=revision,
        last_device_id=device_id,
    )
    excluded = stmt.excluded
    await session.execute(
        stmt.on_conflict_do_update(
            index_elements=[table.c.user_id, table.c.anime_id],
            set_={
                "status": excluded.status,
                "episodes_watched": excluded.episodes_watched,
                "started_at": func.coalesce(table.c.started_at, excluded.started_at),
                "completed_at": excluded.completed_at,
                "is_deleted": False,
                "updated_at": excluded.updated_at,
                "revision": excluded.revision,
                "last_device_id": excluded.last_device_id,
            },
        )
    )
