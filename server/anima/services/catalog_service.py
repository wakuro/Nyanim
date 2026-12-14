"""Lecture du catalogue : fiche unique, épisodes, sélection de source.

Toute la complexité du regroupement est absorbée ici. Le client reçoit une
œuvre, une liste d'épisodes, et pour chacun **une seule** source — celle qui
correspond le mieux à ses réglages. Les 2 à 4 variantes ne remontent que
lorsqu'il ouvre explicitement le sélecteur.
"""

from __future__ import annotations

import uuid
from collections.abc import Awaitable, Callable, Sequence
from datetime import timedelta
from typing import Any

from arq.connections import ArqRedis
from arq.jobs import Job, JobStatus
from sqlalchemy import Select, and_, case, func, or_, select
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import load_only, selectinload

from anima.core.clock import utcnow
from anima.core.exceptions import (
    EpisodeSourceSearchPendingError,
    EpisodeSourceSearchUnavailableError,
    NoEpisodeSourcesError,
    NotFoundError,
)
from anima.core.logging import get_logger
from anima.db.types import ReleaseVisibility, TakedownStatus
from anima.ingestion.packs import detect_pack
from anima.models.catalog import Anime, AnimeSeason, Character, Episode
from anima.models.release import Release
from anima.models.sync import UserEpisodeProgress
from anima.models.user import UserPreferences
from anima.schemas.catalog import (
    AnimeCard,
    AnimeDetail,
    CharacterOut,
    EpisodeOut,
    EpisodeSourcesResponse,
    GenreOut,
    SeasonOut,
    SourceOut,
)
from anima.services.discovery_service import media_type_of, title_key
from anima.services.override_service import best_banner
from anima.services.source_selector import (
    ScoredSource,
    available_audio_tracks,
    group_for_player,
    select_sources,
    source_tracks,
)

log = get_logger(__name__)

#: Délai avant qu'une fiche déjà complétée puisse l'être à nouveau.
#:
#: Le point important n'est pas la valeur mais le fait qu'il y en ait une :
#: les conditions qui déclenchent la complétion (« moins d'épisodes que n'en
#: annonce TMDB », « moins de la moitié ont un lien ») restent vraies
#: indéfiniment pour toute œuvre que personne n'a intégralement publiée.
#: Sans délai, chaque ouverture de fiche relancerait le même travail pour le
#: même résultat vide — et la fiche est justement celle qu'on ouvre souvent.
HYDRATE_COOLDOWN = timedelta(hours=6)


def _is_out(episode: Episode, releases: dict[uuid.UUID, list[Release]]) -> bool:
    """Cet épisode a-t-il sa place dans la fiche ?

    TMDB décrit la saison entière dès son annonce, épisodes à venir compris.
    Les afficher promettrait à l'utilisateur des épisodes qu'aucune source ne
    porte encore, et qu'il ne peut ni lire ni attendre autrement qu'en
    revenant voir.

    Deux nuances, sans lesquelles le filtre en cacherait trop. Une source
    existante fait foi contre la date : une diffusion en avance, ou une date
    TMDB erronée, ne doit pas masquer un épisode réellement disponible. Et
    une date absente n'est pas une date future : beaucoup d'œuvres anciennes
    n'en portent aucune, et les écarter viderait leur fiche.
    """
    if releases.get(episode.id):
        return True
    return episode.air_date is None or episode.air_date <= utcnow().date()


def visible_releases(user_id: uuid.UUID | None) -> Select[tuple[Release]]:
    """Releases visibles pour cet utilisateur.

    Deux filtres, tous deux indispensables :

    - le retrait (``takedown_status``) doit masquer une entrée sans qu'on ait
      à déployer du code ;
    - une release issue d'un **flux personnel** n'appartient qu'à son
      propriétaire. L'oublier ferait fuiter les flux privés d'un utilisateur
      dans le catalogue public de tous les autres.
    """
    conditions = [Release.takedown_status == TakedownStatus.ACTIVE]
    if user_id is None:
        conditions.append(Release.visibility == ReleaseVisibility.PUBLIC)
    else:
        conditions.append(
            or_(
                Release.visibility == ReleaseVisibility.PUBLIC,
                Release.owner_user_id == user_id,
            )
        )
    return select(Release).where(and_(*conditions))


async def episode_releases(
    session: AsyncSession,
    episodes: Sequence[Episode],
    user_id: uuid.UUID | None,
    *,
    compact: bool = False,
) -> dict[uuid.UUID, list[Release]]:
    """Projette les packs visibles sur les épisodes existants d'une même œuvre.

    L'ancrage reste unique. Relire le titre couvre aussi les anciens lots et les
    épisodes ajoutés par TMDB *après* l'ingestion, sans dupliquer de torrent.
    """
    if not episodes:
        return {}
    anime_id = episodes[0].anime_id
    by_season: dict[int, list[Episode]] = {}
    for episode in episodes:
        by_season.setdefault(episode.season_number, []).append(episode)
    stmt = (
        visible_releases(user_id)
        .join(Episode, Release.episode_id == Episode.id)
        .outerjoin(
            AnimeSeason,
            and_(
                AnimeSeason.anime_id == Episode.anime_id,
                AnimeSeason.season_number == Episode.season_number,
            ),
        )
        .where(Episode.anime_id == anime_id, Episode.season_number.in_({0, *by_season}))
        .add_columns(Episode.season_number, Episode.episode_number, AnimeSeason.absolute_offset)
    )
    # Pour une lecture isolée, ne charger les magnets et les métadonnées
    # complètes que des sources qui couvrent réellement l'épisode demandé.
    single = len(episodes) == 1 and not compact
    if compact or single:
        stmt = stmt.options(
            load_only(
                Release.episode_id, Release.raw_title, Release.audio_langs, Release.resolution
            )
        )
    requested = {e.id for e in episodes}
    grouped: dict[uuid.UUID, list[Release]] = {}
    today = utcnow().date()
    for release, season, first_local, offset in await session.execute(stmt):
        pack = detect_pack(release.raw_title)
        if pack is None:
            if release.episode_id in requested:
                grouped.setdefault(release.episode_id, []).append(release)
            continue
        # L'ancien parseur rangeait « Season 2 » en S00E01 comme un film.
        # Seule une saison écrite en clair permet de corriger cet ancrage.
        if season == 0 and pack.season is not None:
            season = pack.season
        for episode in by_season.get(season, []):
            if episode.air_date and episode.air_date > today:
                continue
            if pack.covers(
                season,
                episode.episode_number,
                episode.absolute_number,
                first_local=first_local,
                offset=offset,
            ):
                grouped.setdefault(episode.id, []).append(release)
    if single and grouped:
        target = episodes[0].id
        ids = [r.id for r in grouped[target]]
        releases = await session.scalars(visible_releases(user_id).where(Release.id.in_(ids)))
        return {target: list(releases)}
    return grouped


class CatalogService:
    def __init__(
        self,
        session: AsyncSession,
        *,
        enqueue: Callable[..., Awaitable[Any]] | None = None,
    ) -> None:
        self._session = session
        #: ``ArqRedis.enqueue_job``, ou ``None`` quand la file n'est pas
        #: joignable — en test, ou si Redis est tombé. Le catalogue se lit
        #: parfaitement sans elle : seule la complétion en pâtit.
        self._enqueue = enqueue

    # ─────────────────────────────────────────────────────────────────────
    async def get_anime(
        self,
        anime_id: uuid.UUID,
        *,
        prefs: UserPreferences | None,
        user_id: uuid.UUID | None,
        compact: bool = False,
    ) -> AnimeDetail:
        # Le client Mac ne lit pas la distribution et demande les sources
        # au démarrage du lecteur. Éviter les deux jointures et leur décodage.
        options = [selectinload(Anime.genres), selectinload(Anime.seasons)]
        if not compact:
            options.append(selectinload(Anime.characters).selectinload(Character.voice_actors))
        anime = (
            await self._session.execute(select(Anime).options(*options).where(Anime.id == anime_id))
        ).scalar_one_or_none()
        if anime is None:
            raise NotFoundError("Cet anime n'existe pas ou n'est plus disponible.")

        episodes = (
            (
                await self._session.execute(
                    select(Episode)
                    .where(Episode.anime_id == anime_id)
                    .order_by(Episode.season_number, Episode.episode_number)
                )
            )
            .scalars()
            .all()
        )
        episode_ids = [e.id for e in episodes]
        releases = await episode_releases(self._session, episodes, user_id, compact=compact)
        progress = await self._progress_for(episode_ids, user_id)
        episodes = [e for e in episodes if _is_out(e, releases)]

        episode_outs: list[EpisodeOut] = []
        languages: set[str] = set()
        resolutions: set[str] = set()

        for episode in episodes:
            variants = releases.get(episode.id, [])
            for release in variants:
                languages.update(release.audio_langs)
                resolutions.add(release.resolution.value)

            selection = (
                select_sources(variants, prefs) if (not compact and prefs and variants) else None
            )
            default = selection.default if selection else None
            state = progress.get(episode.id)

            episode_outs.append(
                EpisodeOut(
                    id=episode.id,
                    season_number=episode.season_number,
                    episode_number=episode.episode_number,
                    absolute_number=episode.absolute_number,
                    title=episode.title,
                    title_fr=episode.title_fr,
                    thumbnail_url=episode.thumbnail_url,
                    duration_seconds=episode.duration_seconds,
                    air_date=episode.air_date,
                    published_at=episode.published_at,
                    synopsis=episode.synopsis,
                    overview=getattr(episode, "overview", None),
                    overview_fr=getattr(episode, "overview_fr", None),
                    still_image_url=getattr(episode, "still_image_url", None),
                    tmdb_vote_average=getattr(episode, "tmdb_vote_average", None),
                    tmdb_vote_count=getattr(episode, "tmdb_vote_count", None),
                    source_count=len(variants),
                    default_source=_to_source_out(default) if default else None,
                    progress_seconds=state.progress_seconds if state else None,
                    is_completed=bool(state and state.is_completed),
                )
            )

        # ── Complétion à la demande.
        #    L'ouverture d'une fiche est le meilleur signal qu'on ait pour
        #    savoir quelle œuvre mérite qu'on aille chercher ses épisodes
        #    TMDB manquants et ses liens. On ne fait ici que le constater :
        #    le travail lui-même part au worker, car il dure plusieurs
        #    secondes et le client, lui, attend cette réponse.
        if self._needs_hydration(anime, episodes, releases):
            await self._request_hydration(anime)

        banner, uhd = best_banner(anime)
        return AnimeDetail(
            id=anime.id,
            tmdb_id=anime.tmdb_id,
            media_type=media_type_of(anime),
            canonical_title=anime.canonical_title,
            title_romaji=anime.title_romaji,
            title_english=anime.title_english,
            title_native=anime.title_native,
            title_fr=anime.title_fr,
            synopsis=anime.synopsis_fr or anime.synopsis_en,
            cover_image_url=anime.cover_image_url,
            banner_image_url=banner,
            banner_uhd=uhd,
            logo_image_url=anime.logo_image_url,
            color_hex=anime.color_hex,
            kind=anime.kind.value,
            status=anime.status.value,
            season_year=anime.season_year,
            season_name=anime.season_name.value if anime.season_name else None,
            average_score=anime.average_score,
            external_popularity=anime.external_popularity,
            vote_count=anime.vote_count,
            studios=list(anime.studios),
            genres=[GenreOut.model_validate(g) for g in anime.genres],
            tagline=anime.tagline,
            homepage=anime.homepage,
            in_production=anime.in_production,
            original_language=anime.original_language,
            origin_country=list(anime.origin_country) if anime.origin_country else [],
            languages=list(anime.languages) if anime.languages else [],
            number_of_episodes=anime.number_of_episodes,
            number_of_seasons=anime.number_of_seasons,
            episode_run_time=list(anime.episode_run_time) if anime.episode_run_time else [],
            tmdb_type=anime.tmdb_type,
            last_air_date=anime.last_air_date,
            networks=list(anime.networks) if anime.networks else [],
            created_by=list(anime.created_by) if anime.created_by else [],
            characters=[]
            if compact
            else [CharacterOut.model_validate(c) for c in anime.characters],
            seasons=[SeasonOut.model_validate(s) for s in anime.seasons],
            episodes=episode_outs,
            available_languages=sorted(languages),
            available_resolutions=sorted(resolutions, key=_resolution_rank, reverse=True),
        )

    # ─────────────────────────────────────────────────────────────────────

    def _needs_hydration(
        self,
        anime: Anime,
        episodes: Sequence[Episode],
        releases: dict[uuid.UUID, list[Release]],
    ) -> bool:
        """Cette fiche a-t-elle des trous qu'on saurait combler ?

        Deux manques distincts, et l'un n'implique pas l'autre : une œuvre
        peut avoir tous ses épisodes décrits par TMDB sans qu'aucun n'ait de
        lien, et réciproquement.

        Les genres, eux, n'entrent pas dans ce calcul. Les y avoir mis un
        temps rendait « incomplète » toute œuvre à laquelle TMDB n'en donne
        aucun — donc à jamais, et à chaque ouverture de sa fiche. Ils sont
        posés à l'import et à chaque complétion, ce qui suffit.
        """
        if anime.tmdb_id and (
            not episodes or (anime.number_of_episodes and len(episodes) < anime.number_of_episodes)
        ):
            return True
        # La moitié plutôt que la totalité : exiger un lien par épisode
        # rendrait la condition vraie pour presque tout le catalogue, alors
        # qu'une série à laquelle il manque deux épisodes sur vingt-quatre
        # n'a rien à gagner à être ré-explorée.
        return not episodes or len(releases) < max(1, len(episodes) // 2)

    async def _request_hydration(self, anime: Anime) -> None:
        """Enfile la complétion, sauf si elle est déjà passée récemment.

        Le garde-fou du délai est réappliqué côté worker, où il est
        atomique ; celui-ci ne sert qu'à éviter d'enfiler pour rien à chaque
        rafraîchissement de la fiche.
        """
        if self._enqueue is None:
            return
        if anime.hydrated_at is not None and anime.hydrated_at > utcnow() - HYDRATE_COOLDOWN:
            return
        try:
            await self._enqueue("hydrate_anime", anime.id)
        except Exception as exc:  # noqa: BLE001
            # Redis absent ou file saturée : la fiche reste servie telle
            # quelle, c'est exactement ce qu'on veut d'un enrichissement.
            log.debug("hydrate.enqueue_failed", anime_id=str(anime.id), error=str(exc))

    # ─────────────────────────────────────────────────────────────────────

    async def get_episode_sources(
        self,
        episode_id: uuid.UUID,
        *,
        prefs: UserPreferences,
        user_id: uuid.UUID | None,
        queue: ArqRedis | None = None,
        search_if_missing: bool = False,
    ) -> EpisodeSourcesResponse:
        row = (
            await self._session.execute(
                select(Episode, AnimeSeason.absolute_offset)
                .outerjoin(
                    AnimeSeason,
                    and_(
                        AnimeSeason.anime_id == Episode.anime_id,
                        AnimeSeason.season_number == Episode.season_number,
                    ),
                )
                .where(Episode.id == episode_id)
            )
        ).one_or_none()
        if row is None:
            raise NotFoundError("Épisode inconnu.")
        episode, offset = row
        absolute = episode.absolute_number
        if absolute is None and offset is not None:
            absolute = offset + episode.episode_number
        releases = (await episode_releases(self._session, [episode], user_id)).get(episode_id, [])
        if not releases:
            if search_if_missing and user_id is not None and _is_out(episode, {}):
                await self._request_episode_search(episode_id, queue)
                # Le worker a pu publier pendant la première lecture du catalogue.
                releases = (await episode_releases(self._session, [episode], user_id)).get(
                    episode_id, []
                )
            if not releases:
                raise NoEpisodeSourcesError()

        selection = select_sources(releases, prefs)
        grouped = group_for_player(selection)
        inline = available_audio_tracks(selection)

        # Langues qui existent ailleurs mais imposent de changer de torrent.
        # Les distinguer évite de laisser croire à l'utilisateur qu'un simple
        # bouton suffira, alors qu'un téléchargement va démarrer.
        elsewhere: set[str] = set()
        for release in releases:
            elsewhere.update(source_tracks(release)[0])
        requires_switch = sorted(elsewhere - set(inline))

        return EpisodeSourcesResponse(
            episode_id=episode_id,
            season_number=episode.season_number,
            episode_number=episode.episode_number,
            absolute_number=absolute,
            default_source=_to_source_out(selection.default) if selection.default else None,
            sources_by_resolution={
                resolution: [_to_source_out(s) for s in bucket]
                for resolution, bucket in grouped.items()
            },
            inline_audio_tracks=inline,
            languages_requiring_switch=requires_switch,
            total_sources=len(releases),
        )

    @staticmethod
    async def _request_episode_search(episode_id: uuid.UUID, queue: ArqRedis | None) -> None:
        if queue is None:
            raise EpisodeSourceSearchUnavailableError()
        job_id = f"episode-sources:{episode_id}"
        try:
            for attempt in range(2):
                job = await queue.enqueue_job("hydrate_episode_sources", episode_id, _job_id=job_id)
                if job is not None:
                    break
                job = Job(job_id, queue)
                status = await job.status()
                if status is JobStatus.complete:
                    result = await job.result_info()
                    if result is not None:
                        if result.success:
                            return
                        raise EpisodeSourceSearchUnavailableError()
                elif status is not JobStatus.not_found:
                    break
                # Le résultat a pu expirer entre enqueue_job et sa lecture.
                if attempt == 1:
                    raise EpisodeSourceSearchUnavailableError()
        except EpisodeSourceSearchUnavailableError:
            raise
        except Exception as exc:
            log.debug("hydrate.episode_queue_failed", episode_id=str(episode_id), error=str(exc))
            raise EpisodeSourceSearchUnavailableError() from exc
        raise EpisodeSourceSearchPendingError(retry_after=4)

    # ─────────────────────────────────────────────────────────────────────
    async def search(self, term: str, *, limit: int = 24, offset: int = 0) -> list[AnimeCard]:
        """Réponse rapide de première intention, sans relations ni appel externe."""
        key = title_key(term)
        if not key:
            return []
        rank = case(
            (Anime.title_key.like(f"%||{key}||%"), 0),
            (Anime.title_key.like(f"%||{key}%"), 1),
            else_=2,
        )
        columns = [getattr(Anime, field) for field in AnimeCard.model_fields]
        stmt = (
            select(*columns)
            .where(Anime.title_key.like(f"%{key}%"))
            .order_by(rank, func.coalesce(Anime.popularity_score, 0).desc(), Anime.id)
            .limit(limit)
            .offset(offset)
        )
        rows = (await self._session.execute(stmt)).mappings()
        return [AnimeCard.model_validate(a) for a in rows]

    # ─────────────────────────────────────────────────────────────────────
    async def _progress_for(
        self, episode_ids: Sequence[uuid.UUID], user_id: uuid.UUID | None
    ) -> dict[uuid.UUID, UserEpisodeProgress]:
        if not episode_ids or user_id is None:
            return {}
        stmt = select(UserEpisodeProgress).where(
            and_(
                UserEpisodeProgress.user_id == user_id,
                UserEpisodeProgress.episode_id.in_(list(episode_ids)),
                UserEpisodeProgress.is_deleted.is_(False),
            )
        )
        return {row.episode_id: row for row in (await self._session.execute(stmt)).scalars().all()}


def _to_source_out(scored: ScoredSource) -> SourceOut:
    release = scored.release
    audio, subs = source_tracks(release)
    return SourceOut(
        id=release.id,
        info_hash=release.info_hash,
        magnet_uri=release.magnet_uri,
        resolution=release.resolution.value,
        video_codec=release.video_codec.value,
        audio_codec=release.audio_codec.value,
        language_kind=release.language_kind.value,
        audio_langs=list(audio),
        sub_langs=list(subs),
        source_platform=release.source_platform.value,
        size_bytes=release.size_bytes,
        seeders=release.seeders,
        leechers=release.leechers,
        flags=list(release.flags),
        release_group=release.release_group,
        published_at=release.published_at,
        score=scored.score,
        is_default=scored.is_default,
        swarm_health=release.swarm_health,
        reason=scored.reason,
        supports_inline_language_switch=len(audio) > 1,
    )


def _resolution_rank(value: str) -> int:
    return {"2160p": 4, "1080p": 3, "720p": 2, "480p": 1}.get(value, 0)
