"""Corrections manuelles d'un épisode.

Le pendant, pour un épisode, de :mod:`anima.services.override_service` — et
les mêmes principes : la correction se pose sur la **réponse**, jamais sur
l'entité SQLAlchemy, pour qu'aucun ``flush`` ne l'écrive par mégarde dans le
catalogue partagé.
"""

from __future__ import annotations

import uuid
from collections.abc import Iterable, Sequence

import httpx
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from anima.integrations.tmdb import TmdbImage
from anima.models.catalog import Anime, Episode
from anima.models.override import EPISODE_FIELDS, UserEpisodeOverride
from anima.schemas.catalog import EpisodeImagesOut, EpisodeOut, EpisodeOverrideIn
from anima.services import override_service
from anima.services.media_store import MediaStore


async def for_user(
    session: AsyncSession, user_id: uuid.UUID | None, episode_ids: Iterable[uuid.UUID]
) -> dict[uuid.UUID, UserEpisodeOverride]:
    """Les corrections d'un compte pour un lot d'épisodes — une requête, pas
    une par épisode : une fiche en liste parfois plusieurs centaines."""
    ids = [i for i in episode_ids if i is not None]
    if user_id is None or not ids:
        return {}
    rows = (
        (
            await session.execute(
                select(UserEpisodeOverride).where(
                    UserEpisodeOverride.user_id == user_id,
                    UserEpisodeOverride.episode_id.in_(ids),
                )
            )
        )
        .scalars()
        .all()
    )
    return {row.episode_id: row for row in rows}


def apply_to(episode: EpisodeOut, override: UserEpisodeOverride) -> None:
    """Pose une correction sur un épisode déjà construit."""
    if override.title:
        # Les deux variantes : l'interface préfère le titre français, et un
        # titre corrigé dans l'autre champ seulement n'y changerait rien.
        episode.title = override.title
        episode.title_fr = override.title

    if override.synopsis:
        # Trois noms pour le même texte, venus de trois sources successives.
        # L'interface lit le premier qui existe ; n'en corriger qu'un
        # laisserait l'ancien résumé passer devant.
        episode.synopsis = override.synopsis
        episode.overview = override.synopsis
        episode.overview_fr = override.synopsis

    if override.air_date is not None:
        episode.air_date = override.air_date

    if override.duration_minutes is not None:
        episode.duration_seconds = override.duration_minutes * 60

    if override.still_image_url:
        # Les deux champs d'image : la fiche lit la vignette TMDB d'abord, la
        # rangée « Continuer à regarder » la miniature d'abord. N'en poser
        # qu'une laissait l'ancienne image dans l'un des deux endroits.
        episode.still_image_url = override.still_image_url
        episode.thumbnail_url = override.still_image_url


async def decorate(
    session: AsyncSession, user_id: uuid.UUID | None, episodes: Sequence[EpisodeOut]
) -> None:
    """Pose les corrections d'un compte sur les épisodes d'une fiche."""
    if user_id is None or not episodes:
        return
    par_episode = await for_user(session, user_id, [e.id for e in episodes])
    for episode in episodes:
        correction = par_episode.get(episode.id)
        if correction is not None:
            apply_to(episode, correction)


def images_of(
    episode: Episode,
    anime: Anime,
    store: MediaStore,
    *,
    stills: Sequence[TmdbImage],
    override: UserEpisodeOverride | None,
) -> EpisodeImagesOut:
    """Ce qu'on peut retenir comme vignette d'un épisode.

    La vignette actuelle du catalogue est rajoutée si TMDB ne l'a pas
    renvoyée — ou n'a pas répondu : un sélecteur qui n'afficherait pas
    l'image en place ne permettrait pas d'y revenir.
    """
    defaut = episode.still_image_url or episode.thumbnail_url
    courante = (override.still_image_url if override else None) or defaut

    entrees: list[dict[str, object]] = [
        {
            "kind": "still",
            "path": s.file_path,
            "lang": s.lang,
            "width": s.width,
            "height": s.height,
            "vote_average": s.vote_average,
            "vote_count": s.vote_count,
        }
        for s in stills
    ]
    en_place = store.tmdb_path(defaut)
    if en_place is not None and all(e["path"] != en_place for e in entrees):
        entrees.insert(0, {"kind": "still", "path": en_place})
    entrees += [e for e in override_service.variants_of(anime) if e["kind"] == "backdrop"]

    return EpisodeImagesOut(
        episode_id=episode.id,
        images=[
            override_service.variante(e, store, courante=courante)  # type: ignore[arg-type]
            for e in entrees
        ],
        still_image_url=courante,
        default_still_image_url=defaut,
    )


async def get(
    session: AsyncSession, user_id: uuid.UUID, episode_id: uuid.UUID
) -> UserEpisodeOverride | None:
    return (
        await session.execute(
            select(UserEpisodeOverride).where(
                UserEpisodeOverride.user_id == user_id,
                UserEpisodeOverride.episode_id == episode_id,
            )
        )
    ).scalar_one_or_none()


async def upsert(
    session: AsyncSession,
    user_id: uuid.UUID,
    episode_id: uuid.UUID,
    payload: EpisodeOverrideIn,
    *,
    store: MediaStore,
    client: httpx.AsyncClient | None = None,
) -> UserEpisodeOverride | None:
    """Applique une correction, et rapatrie la vignette qu'elle retient.

    Rend ``None`` quand il ne reste plus rien à corriger.
    """
    correction = await get(session, user_id, episode_id)
    if correction is None:
        correction = UserEpisodeOverride(user_id=user_id, episode_id=episode_id)
        session.add(correction)

    for champ in payload.reset:
        if champ in EPISODE_FIELDS:
            setattr(correction, champ, None)

    for champ in ("title", "synopsis"):
        valeur = getattr(payload, champ)
        if valeur is not None:
            # Une chaîne vide rend la main au catalogue plutôt que d'effacer.
            setattr(correction, champ, valeur.strip() or None)

    if payload.air_date is not None:
        correction.air_date = payload.air_date
    if payload.duration_minutes is not None:
        correction.duration_minutes = payload.duration_minutes

    if payload.still_path:
        correction.still_image_url = await store.fetch(payload.still_path, client=client)

    await session.flush()

    if correction.is_empty():
        await session.delete(correction)
        await session.flush()
        return None
    return correction


async def clear(session: AsyncSession, user_id: uuid.UUID, episode_id: uuid.UUID) -> None:
    """Restauration complète de l'épisode."""
    correction = await get(session, user_id, episode_id)
    if correction is not None:
        await session.delete(correction)
        await session.flush()
