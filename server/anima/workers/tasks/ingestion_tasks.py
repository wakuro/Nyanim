"""Tâches d'ingestion et d'agrégation."""

from __future__ import annotations

import asyncio
import re
import uuid
from collections.abc import Awaitable, Callable
from contextlib import suppress
from datetime import date, timedelta
from email.utils import parsedate_to_datetime
from typing import Any

from arq import Retry
from sqlalchemy import delete, func, or_, select, text, update
from sqlalchemy.ext.asyncio import AsyncSession

from anima.core.clock import utcnow
from anima.core.config import get_settings
from anima.core.exceptions import EpisodeSourceSearchUnavailableError, FeedFetchError, ParseError
from anima.core.logging import get_logger
from anima.db.session import build_direct_engine, build_session_factory
from anima.db.types import AnimeKind, AnimeStatus, FeedKind, FeedScope, LanguageKind
from anima.ingestion.matcher import AnimeMatcher, refresh_automatic_images
from anima.ingestion.normalize import extract_season_hint, is_latin_script, normalize_title
from anima.ingestion.parser import ParsedRelease, default_parser
from anima.ingestion.pipeline import IngestionPipeline, IngestionReport
from anima.integrations.nyaa_scrape import NYAA_BASE, NyaaScrapeClient
from anima.integrations.tmdb import TmdbClient
from anima.models.catalog import Anime, AnimeAlias, AnimeSeason, Episode
from anima.models.ingestion import FeedSource
from anima.models.release import Release
from anima.models.sync import UserAnimeState, WatchSession
from anima.services.cache import CacheService
from anima.services.catalog_service import HYDRATE_COOLDOWN, episode_releases
from anima.services.discovery_service import media_type_of
from anima.services.feed_service import FeedService
from anima.services.home_service import HOME_NAMESPACE
from anima.services.simulcast_service import SIMULCAST_NAMESPACE
from anima.services.sync_service import acquire_revision

log = get_logger(__name__)


async def _session_factory() -> Any:
    settings = get_settings()
    # Les workers n'ont aucune raison de passer par PgBouncer : ils tiennent
    # des transactions longues, ce qui monopoliserait une connexion du pool
    # partagé au détriment des requêtes des utilisateurs.
    engine = build_direct_engine(settings, application_name="anima-worker")
    return build_session_factory(engine), engine


async def collect_due_feeds(ctx: dict[str, Any]) -> dict[str, int]:
    """Collecte tous les flux dont l'intervalle est écoulé.

    Idempotente par construction (``Release.info_hash`` est unique) : une
    exécution rejouée après un incident ne peut pas dupliquer de données.

    Après chaque passe, les œuvres **nouvellement créées** déclenchent
    automatiquement un rattrapage ciblé (5 pages Nyaa sur leur titre) en
    arrière-plan : sans lui, seuls les derniers épisodes du RSS (75 max)
    seraient présents et une recherche « épisode 3 » resterait vide.
    """
    settings = get_settings()
    factory, engine = await _session_factory()
    totals = {"feeds": 0, "new": 0, "pending": 0, "failed": 0}
    touched: set[uuid.UUID] = set()
    new_titles: set[str] = set()

    try:
        async with factory() as session:
            service = FeedService(session, settings)
            pipeline = IngestionPipeline(session, settings)
            for feed in await service.due_feeds():
                report = await pipeline.run_feed(feed)
                await session.commit()
                totals["feeds"] += 1
                totals["new"] += report.items_new
                totals["pending"] += report.items_pending
                totals["failed"] += report.items_failed
                touched |= report.touched_anime_ids
                new_titles |= report.new_anime_titles
                log.info(
                    "ingestion.feed_done",
                    feed=feed.name,
                    new=report.items_new,
                    pending=report.items_pending,
                    status=report.status.value,
                )
    finally:
        await engine.dispose()

    # La page d'accueil doit refléter les nouveaux épisodes. Un bump de
    # version invalide tout d'un coup, sans SCAN sur Redis.
    if totals["new"] and (redis := ctx.get("redis")) is not None:
        await CacheService(redis, settings).bump_namespace(HOME_NAMESPACE)

    # Rattrapage automatique des historiques : en parallèle du RSS, on
    # scrape Nyaa par titre pour aspirer les épisodes antérieurs (max 5
    # pages / titre, soit ~375 releases). Fire-and-forget mais attendu
    # ici dans la même job pour rester dans le timeout (600s) ; idempotent
    # via info_hash donc rejouable sans doublon.
    if new_titles:
        for title in list(new_titles)[:5]:  # garde-fou : 5 nouveaux max / passe
            try:
                res = await _backfill_title(title)
                log.info("ingestion.auto_backfill_done", title=title, new=res.get("new", 0))
                if res.get("new"):
                    touched = set()  # pas besoin, le bump a déjà eu lieu
            except Exception as exc:
                log.warning("ingestion.auto_backfill_failed", title=title, error=str(exc))

    return totals


async def _backfill_title(query: str, *, max_pages: int = 5) -> dict[str, int]:
    """Scrape Nyaa pour ``query`` (titre d'une œuvre nouvelle) et ingère.

    Contrairement au RSS global (75 dernières releases toutes œuvres
    confondues), cette recherche ciblée remonte l'historique : épisodes
    1..N même si le RSS ne voyait que le 12. 5 pages → ~375 releases max,
    suffisant pour la quasi-totalité des saisons. Idempotent via
    ``info_hash``.
    """
    from urllib.parse import quote

    settings = get_settings()
    factory, engine = await _session_factory()
    try:
        async with factory() as session:
            # Tous les titres normalisés déjà connus servent de borne
            # d'arrêt rapide dans ``fetch_all`` (fresh == 0 → stop).
            from sqlalchemy import select as _select

            from anima.models.release import Release

            known = frozenset((await session.execute(_select(Release.info_hash))).scalars().all())
            # Feed factice pour l'attribution : on recycle le default feed
            service = FeedService(session, settings)
            try:
                feed = await service.get_feed(
                    (await session.execute(_select(FeedSource.id).limit(1))).scalar_one()
                )
            except Exception:
                # Pas de feed en base : rien à rattacher
                return {"new": 0, "seen": 0}

            # Recherche Nyaa par titre, catégorie Anime (1_2), sans filtre
            search_url = f"https://nyaa.si/?q={quote(query)}&c=1_2&f=0"
            client = NyaaScrapeClient(
                timeout=settings.feed_fetch_timeout_seconds,
                user_agent=settings.feed_user_agent,
                max_bytes=settings.feed_max_response_bytes,
                request_delay_seconds=settings.scrape_request_delay_seconds,
                max_pages=max_pages,
            )
            fetched = await client.fetch_all(search_url, max_pages=max_pages, known_hashes=known)
            if not fetched.items:
                return {"new": 0, "seen": 0}

            pipeline = IngestionPipeline(session, settings, client=client)
            # On ingère en réutilisant la logique unitaire du pipeline :
            # on pousse directement les items du search sans repasser par
            # ``run_feed`` (qui refetcherait le RSS). On réplique le
            # comptage de ``IngestionReport``.
            from anima.ingestion.parser import default_parser

            parser = default_parser
            from anima.ingestion.matcher import AnimeMatcher
            from anima.integrations.tmdb import TmdbClient

            matcher = AnimeMatcher(
                session,
                settings,
                TmdbClient(settings.tmdb_api_key or "", api_url=settings.tmdb_api_url),
            )
            from anima.ingestion.pipeline import IngestionReport

            report = IngestionReport(feed_id=feed.id, feed_name=feed.name)
            for item in fetched.items:
                await pipeline._ingest_item(item, feed, parser, matcher, report)
            await session.commit()
            return {
                "new": report.items_new,
                "seen": len(fetched.items),
                "pending": report.items_pending,
            }
    finally:
        await engine.dispose()


#: Plafond de pages de la cartographie nocturne.
#:
#: Ce n'est pas la borne qui compte mais le garde-fou : le parcours s'arrête
#: de lui-même à la première page vide. Le plafond n'existe que pour le cas où
#: le site servirait indéfiniment quelque chose.
#:
#: Il valait 40, et 40 pages ne suffisaient pas — la première cartographie
#: réelle a rapporté 1721 publications en s'arrêtant net sur ce plafond, la
#: page 41 étant pleine.
#:
#: Cent, parce que c'est là que Nyaa s'arrête de lui-même : la page 101
#: répond 403. Aller plus loin ne rapporterait rien et ne ferait que
#: provoquer un refus chaque nuit.
_BACKFILL_PAGES = 100


async def nightly_full_backfill(ctx: dict[str, Any]) -> dict[str, int]:
    """Cartographie exhaustive du flux global, une fois par nuit.

    Ça garantit que même les œuvres jamais vues dans le RSS récent finissent
    par entrer dans la base et que leurs métadonnées TMDB sont pré-chargées.
    Idempotent : ce qui est déjà connu n'est pas réécrit.
    """
    _ = ctx
    settings = get_settings()
    factory, engine = await _session_factory()
    try:
        async with factory() as session:
            # On prend le premier feed global même s'il n'est pas dû
            from sqlalchemy import select as _select

            feed = (await session.execute(_select(FeedSource).limit(1))).scalars().first()
            if feed is None:
                return {"new": 0}
            # `deep=True` : la cartographie doit parcourir les quarante pages
            # même quand la première ne contient rien de neuf. Sans cela elle
            # s'arrêtait à la page 1 — la seule que le RSS avait déjà remplie
            # — et n'a donc jamais rien rattrapé depuis sa mise en service.
            report = await IngestionPipeline(session, settings).run_backfill(
                feed, max_pages=_BACKFILL_PAGES, deep=True
            )
            await session.commit()
            log.info(
                "ingestion.nightly_backfill_done",
                new=report.items_new,
                seen=report.items_seen,
            )
            return {"new": report.items_new, "seen": report.items_seen}
    finally:
        await engine.dispose()


async def backfill_feed(
    ctx: dict[str, Any], feed_id: uuid.UUID, max_pages: int | None = None
) -> dict[str, int]:
    """Rattrapage complet d'un flux, hors du cycle de collecte normal.

    Cette tâche dure des minutes, pas des secondes : quarante pages espacées
    d'une seconde. Elle n'a donc rien à faire dans une requête HTTP, ni dans
    le cron des quinze minutes — d'où sa propre entrée de file.

    Comme le reste de l'ingestion, elle est idempotente : ``info_hash`` étant
    unique, un rejeu après incident ne duplique rien, et les hachages déjà
    connus servent de borne d'arrêt.
    """
    settings = get_settings()
    factory, engine = await _session_factory()
    try:
        async with factory() as session:
            service = FeedService(session, settings)
            feed = await service.get_feed(feed_id)
            report = await IngestionPipeline(session, settings).run_backfill(
                feed, max_pages=max_pages
            )
            await session.commit()
            log.info(
                "ingestion.backfill_done",
                feed=feed.name,
                seen=report.items_seen,
                new=report.items_new,
                pending=report.items_pending,
                status=report.status.value,
            )
            totals = {
                "seen": report.items_seen,
                "new": report.items_new,
                "pending": report.items_pending,
                "failed": report.items_failed,
            }
    finally:
        await engine.dispose()

    if totals["new"] and (redis := ctx.get("redis")) is not None:
        await CacheService(redis, settings).bump_namespace(HOME_NAMESPACE)

    return totals


#: Saisons traitées par passage.
#:
#: Une requête TMDB par saison, une fois l'heure. Le retard initial — trois
#: mille épisodes déjà diffusés à qui il manque un résumé — se résorbe en
#: quelques jours sans jamais peser sur le quota ni sur la base.
_EPISODE_META_SEASONS = 40

#: Délai avant de redemander une saison déjà revue.
#:
#: Toutes les lacunes ne se combleront pas : TMDB n'a parfois rien à dire
#: d'un épisode ancien, et cette saison-là resterait éternellement dans la
#: sélection. Le délai la fait sortir du tour pour une demi-journée, ce qui
#: laisse la place aux saisons jamais examinées — sans jamais l'abandonner.
_EPISODE_META_COOLDOWN = timedelta(hours=12)


async def refresh_episode_metadata(ctx: dict[str, Any]) -> dict[str, int]:
    """Complète les épisodes diffusés à qui il manque encore résumé ou image.

    Pourquoi cette tâche existe
    ---------------------------
    TMDB publie le titre d'un épisode des semaines avant sa diffusion, mais
    son résumé et son image seulement autour de la date de sortie. Or une
    saison n'était importée **qu'une fois** : à l'instant où l'œuvre entrait
    au catalogue. Les épisodes à venir y entraient donc en « Épisode 22 »,
    sans résumé ni vignette, et le restaient pour toujours — y compris le
    jour de leur diffusion, précisément quand on va les regarder.

    Trois mille épisodes déjà diffusés étaient dans ce cas.

    Elle ne redemande que ce qui manque, et par saison plutôt que par
    épisode : c'est la granularité de l'API TMDB, et une saison complétée
    sort d'elle-même de la sélection au passage suivant. Les plus récentes
    d'abord — un épisode sorti aujourd'hui est celui qu'on cherche à voir.
    """
    settings = get_settings()
    if not settings.tmdb_api_key:
        return {"seasons": 0, "episodes": 0}

    factory, engine = await _session_factory()
    tmdb = TmdbClient(settings.tmdb_api_key, api_url=settings.tmdb_api_url)
    seasons_done = 0
    written = 0
    try:
        async with factory() as session:
            # Une saison est retenue dès qu'un de ses épisodes déjà diffusés
            # est incomplet. Les épisodes à venir ne comptent pas : TMDB n'a
            # rien de plus à en dire, et ils reviendraient à chaque passage.
            incompletes = (
                await session.execute(
                    select(
                        Episode.anime_id,
                        Anime.tmdb_id,
                        Episode.season_number,
                        func.max(Episode.air_date).label("dernier"),
                    )
                    .join(Anime, Anime.id == Episode.anime_id)
                    .where(
                        Anime.tmdb_id.is_not(None),
                        Episode.air_date.is_not(None),
                        Episode.air_date <= date.today(),
                        or_(
                            Episode.synopsis.is_(None),
                            Episode.still_image_url.is_(None),
                        ),
                    )
                    .group_by(Episode.anime_id, Anime.tmdb_id, Episode.season_number)
                    .having(func.max(Episode.updated_at) < utcnow() - _EPISODE_META_COOLDOWN)
                    .order_by(text("dernier DESC"))
                    .limit(_EPISODE_META_SEASONS)
                )
            ).all()

            if not incompletes:
                return {"seasons": 0, "episodes": 0}

            matcher = AnimeMatcher(session, settings, tmdb)
            for anime_id, tmdb_id, season_number, _ in incompletes:
                try:
                    episodes = await tmdb.get_season(tmdb_id, int(season_number))
                except Exception as exc:
                    # Une saison introuvable chez TMDB — numérotation qui
                    # diverge, œuvre retirée — ne doit pas emporter le lot.
                    log.debug(
                        "episodes.season_failed",
                        anime_id=str(anime_id),
                        season=season_number,
                        error=str(exc),
                    )
                    continue
                for episode in episodes:
                    await matcher.upsert_tmdb_episode(anime_id, int(season_number), episode)
                    written += 1
                seasons_done += 1
                await session.commit()
    finally:
        await engine.dispose()

    log.info("episodes.metadata_refreshed", seasons=seasons_done, episodes=written)
    return {"seasons": seasons_done, "episodes": written}


async def resync_releasing_anime(ctx: dict[str, Any]) -> dict[str, int]:
    """Rafraîchit la date de prochain épisode des œuvres en diffusion.

    Pourquoi cette tâche existe
    ---------------------------
    Le pipeline d'ingestion ne revisite une œuvre déjà cataloguée que si un
    *nouveau* titre échoue le rapprochement par alias — ce qui n'arrive
    presque jamais pour une série déjà connue, puisque c'est précisément ce
    que la table d'alias est censée éviter. Sans cette tâche dédiée,
    ``next_airing_at`` serait donc figé à la date lue lors de la toute
    première rencontre de l'œuvre, jamais mise à jour ensuite — un planning
    de simulcast qui affiche indéfiniment la date du premier épisode.

    ``TmdbMedia.status`` est réécrit au passage : c'est ce qui fait sortir
    naturellement une œuvre terminée de la prochaine exécution, sans logique
    de nettoyage séparée.
    """
    settings = get_settings()
    factory, engine = await _session_factory()
    tmdb = TmdbClient(settings.tmdb_api_key or "", api_url=settings.tmdb_api_url)
    refreshed = 0
    failed = 0
    try:
        async with factory() as session:
            releasing = (
                (
                    await session.execute(
                        select(Anime).where(
                            Anime.status == AnimeStatus.RELEASING, Anime.tmdb_id.is_not(None)
                        )
                    )
                )
                .scalars()
                .all()
            )

            if not releasing:
                return {"refreshed": 0, "failed": 0}

            matcher = AnimeMatcher(session, settings, tmdb)
            # Le sémaphore interne du client (4 requêtes concurrentes) suffit
            # à rester très loin du plafond TMDB sans l'espacer explicitement.
            fetched = await asyncio.gather(*(tmdb.get_by_id(anime.tmdb_id) for anime in releasing))
            for anime, media in zip(releasing, fetched, strict=True):
                if media is None:
                    # Échec réseau isolé sur cette œuvre : elle sera retentée
                    # au prochain passage, pas de raison d'interrompre le lot.
                    failed += 1
                    continue
                await matcher.refresh_airing(anime, media)
                refreshed += 1
            await session.commit()
    finally:
        await engine.dispose()

    if refreshed and (redis := ctx.get("redis")) is not None:
        await CacheService(redis, settings).bump_namespace(SIMULCAST_NAMESPACE)

    log.info("tmdb.resync_done", refreshed=refreshed, failed=failed, total=len(releasing))
    return {"refreshed": refreshed, "failed": failed}


async def refresh_popularity(ctx: dict[str, Any]) -> int:
    """Recalcule le score de popularité interne des 30 derniers jours.

    Précalculer évite d'exécuter cette agrégation à chaque affichage de la
    page d'accueil : elle balaie toute la table des sessions de visionnage.
    """
    _ = ctx
    factory, engine = await _session_factory()
    try:
        async with factory() as session:
            await session.execute(
                text(
                    """
                    WITH plays AS (
                        SELECT anime_id,
                               COUNT(*)::float AS plays,
                               SUM(watched_seconds)::float / 3600 AS hours
                        FROM watch_sessions
                        WHERE started_at >= now() - interval '30 days'
                        GROUP BY anime_id
                    )
                    UPDATE animes a
                    SET popularity_score = plays.plays * 1.0 + plays.hours * 0.5
                    FROM plays
                    WHERE a.id = plays.anime_id
                    """
                )
            )
            count = int(
                await session.scalar(
                    select(func.count())
                    .select_from(Anime)
                    .where(Anime.popularity_score.is_not(None))
                )
                or 0
            )
            await session.commit()
            return count
    finally:
        await engine.dispose()


async def reconcile_watch_time(ctx: dict[str, Any]) -> int:
    """Recalcule le temps de visionnage exact depuis le journal des sessions.

    Pourquoi c'est nécessaire
    -------------------------
    ``UserAnimeState.total_watch_time_seconds`` est fusionné en ``GREATEST``
    au fil des synchronisations : c'est une borne **inférieure** sûre, jamais
    une valeur exacte. Deux appareils qui regardent chacun vingt minutes hors
    ligne rapportent chacun leur total local ; le maximum des deux vaut vingt
    minutes, alors que la vérité en fait quarante.

    Le journal append-only, lui, contient les segments réels et dédoublonnés.
    Cette tâche remet donc le compteur en accord avec les faits.
    """
    _ = ctx
    factory, engine = await _session_factory()
    try:
        async with factory() as session:
            totals = (
                select(
                    WatchSession.user_id,
                    WatchSession.anime_id,
                    func.sum(WatchSession.watched_seconds).label("total"),
                )
                .group_by(WatchSession.user_id, WatchSession.anime_id)
                .subquery()
            )
            unmatched = (
                UserAnimeState.user_id == totals.c.user_id,
                UserAnimeState.anime_id == totals.c.anime_id,
                UserAnimeState.total_watch_time_seconds < totals.c.total,
            )
            user_ids = (
                await session.scalars(select(UserAnimeState.user_id).where(*unmatched).distinct())
            ).all()
            updated = 0
            for user_id in user_ids:
                revision = await acquire_revision(session, user_id, utcnow())
                result = await session.execute(
                    update(UserAnimeState)
                    .where(UserAnimeState.user_id == user_id, *unmatched)
                    .values(
                        total_watch_time_seconds=totals.c.total,
                        revision=revision,
                        last_device_id=None,
                        updated_at=UserAnimeState.updated_at,
                    )
                )
                await session.commit()
                updated += result.rowcount or 0
            if updated:
                log.info("sync.watch_time_reconciled", rows=updated)
            return int(updated)
    finally:
        await engine.dispose()


async def prune_expired(ctx: dict[str, Any]) -> dict[str, int]:
    """Purge les données périmées.

    Sans cette tâche, ``refresh_tokens`` et ``sync_request_logs`` croissent
    indéfiniment : un utilisateur actif produit un jeton par rotation et une
    ligne de journal par synchronisation.
    """
    _ = ctx
    from anima.models.auth import RefreshToken
    from anima.models.sync import SyncRequestLog

    factory, engine = await _session_factory()
    now = utcnow()
    try:
        async with factory() as session:
            tokens = await session.execute(
                delete(RefreshToken).where(RefreshToken.expires_at < now)
            )
            logs = await session.execute(
                text("DELETE FROM sync_request_logs WHERE created_at < now() - interval '7 days'")
            )
            await session.commit()
            _ = SyncRequestLog
            return {
                "refresh_tokens": tokens.rowcount or 0,
                "sync_logs": logs.rowcount or 0,
            }
    finally:
        await engine.dispose()


#: Groupe de release privilégié pour la complétion à la demande.
#: Restreindre à un uploader donne des lots homogènes et évite de remonter
#: les quinze versions d'un même épisode.
HYDRATE_NYAA_USER = "Tsundere-Raws"

#: Nombre de noms essayés sur Nyaa pour une même œuvre. Deux ne suffisaient
#: pas : le titre stocké dans ``title_romaji`` n'est pas du romaji, si bien
#: que les deux tentatives portaient le même nom anglais. Quatre laisse la
#: place au romaji et à une forme courte (« TenSura »), sans transformer une
#: complétion en balayage — chaque nom coûte deux pages et une temporisation.
HYDRATE_MAX_QUERIES = 4

#: Part d'épisodes sans la moindre source au-delà de laquelle on cesse de se
#: restreindre au groupe privilégié.
#:
#: Compter les publications rapportées ne disait rien d'utile : une recherche
#: en remonte cent cinquante quand bien même il ne s'agirait que des cent
#: cinquante versions des mêmes dix épisodes. Ce qui décide, c'est ce qui
#: manque encore — un tiers de la série sans rien à regarder vaut bien de
#: remonter quinze variantes d'un même épisode.
HYDRATE_WIDEN_RATIO = 1 / 3


async def hydrate_anime(ctx: dict[str, Any], anime_id: uuid.UUID) -> dict[str, int]:
    """Complète une fiche ouverte par un utilisateur : épisodes TMDB et liens.

    Enfilée par la lecture de la fiche, jamais exécutée dans la requête HTTP :
    le travail dure de plusieurs secondes à une minute (une page TMDB par
    saison, deux pages Nyaa espacées, puis un rapprochement flou par release),
    ce qui est intenable dans un ``GET`` que le client attend.

    Idempotente : les épisodes passent par un ``on_conflict_do_update`` et les
    releases par l'unicité de ``info_hash``.
    """
    settings = get_settings()
    factory, engine = await _session_factory()
    try:
        async with factory() as session:
            # Réservation atomique : deux clients qui ouvrent la même fiche
            # enfilent deux tâches, et le worker peut les traiter en
            # parallèle. C'est le ``UPDATE`` conditionnel qui départage —
            # une condition lue puis écrite en deux temps laisserait les
            # deux passer.
            claimed_at = utcnow()
            claimed = await session.execute(
                update(Anime)
                .where(Anime.id == anime_id)
                .where(
                    or_(
                        Anime.hydrated_at.is_(None),
                        Anime.hydrated_at < utcnow() - HYDRATE_COOLDOWN,
                    )
                )
                .values(hydrated_at=claimed_at)
            )
            await session.commit()
            if not claimed.rowcount:
                return {"skipped": 1, "episodes": 0, "releases": 0}

            # Les deux sources sont indépendantes : TMDB injoignable ne doit
            # pas priver la fiche de ses liens, et réciproquement. D'où une
            # transaction par phase.
            episodes = await _phase(session, settings, anime_id, "tmdb", _hydrate_tmdb)
            releases = await _phase(session, settings, anime_id, "nyaa", _hydrate_sources)
            if releases is None:
                await session.execute(
                    update(Anime)
                    .where(Anime.id == anime_id, Anime.hydrated_at == claimed_at)
                    .values(hydrated_at=claimed_at - HYDRATE_COOLDOWN + timedelta(minutes=5))
                )
                await session.commit()
    finally:
        await engine.dispose()

    if (releases or episodes) and (redis := ctx.get("redis")) is not None:
        await CacheService(redis, settings).bump_namespace(HOME_NAMESPACE)

    log.info("hydrate.done", anime_id=str(anime_id), episodes=episodes, releases=releases)
    return {"skipped": 0, "episodes": episodes or 0, "releases": releases or 0}


async def _phase(
    session: Any,
    settings: Any,
    anime_id: uuid.UUID,
    name: str,
    step: Callable[[Any, Any, Anime], Awaitable[int]],
) -> int | None:
    """Exécute une étape de complétion dans sa propre transaction.

    L'œuvre est relue à chaque étape : un ``rollback`` périme les objets déjà
    chargés, et les relire paresseusement lèverait ``MissingGreenlet`` — la
    session est asynchrone, elle n'a pas le droit de faire d'entrée-sortie
    implicite.
    """
    anime = await session.get(Anime, anime_id)
    if anime is None:
        return 0
    try:
        written = await step(session, settings, anime)
        await session.commit()
    except Exception as exc:
        log.warning("hydrate.phase_failed", phase=name, anime_id=str(anime_id), error=str(exc))
        await session.rollback()
        return None
    return written


async def _hydrate_tmdb(session: Any, settings: Any, anime: Anime) -> int:
    """Réimporte les épisodes TMDB et les champs de fiche encore vides."""
    if not settings.tmdb_api_key or anime.tmdb_id is None:
        return 0

    tmdb = TmdbClient(api_key=settings.tmdb_api_key, api_url=settings.tmdb_api_url)
    # Sans ``media_type``, un film était redemandé sur ``/tv/{id}`` — donc
    # sur l'œuvre qui porte ce numéro dans l'index des séries, une autre.
    media = await tmdb.get_by_id(anime.tmdb_id, media_type=media_type_of(anime))
    if media is None:
        return 0

    matcher = AnimeMatcher(session, settings, tmdb)
    refresh_automatic_images(anime, media)
    # Les genres n'ont jamais été rattachés : la table de liaison est vide
    # pour tout le catalogue existant. C'est ici qu'elles se remplissent, une
    # œuvre à la fois, à mesure que les fiches s'ouvrent.
    await matcher.sync_genres(anime, media)
    # Tailles de saison et décalages absolus : c'est ce qui permet de ranger
    # « - 36 » en saison 2 plutôt qu'en saison 1.
    await matcher.sync_seasons(anime.id, media)

    # Les autres noms de l'œuvre — romaji en tête — servent à la chercher sur
    # Nyaa. Rangés dans ``extra`` et non en alias : un alias ne désigne qu'une
    # œuvre, et le nom d'une franchise est porté par toutes ses entrées.
    if media.alt_titles:
        extra = dict(anime.extra or {})
        if extra.get("alt_titles") != media.alt_titles:
            extra["alt_titles"] = media.alt_titles
            # La forme normalisée est celle qu'interroge le rapprochement.
            extra["alt_titles_norm"] = [normalize_title(t) for t in media.alt_titles]
            anime.extra = extra
        anime.search_text = " ".join(filter(None, (*media.all_titles, *media.alt_titles)))[:4_000]

    written = 0
    for meta in media.seasons_meta or []:
        number = meta.get("season_number") if isinstance(meta, dict) else None
        # La saison 0 rassemble les hors-série chez TMDB ; les rapatrier
        # mélangerait les OAV aux épisodes numérotés.
        if not number:
            continue
        try:
            episodes = await tmdb.get_season(media.tmdb_id, int(number))
        except Exception as exc:
            log.debug("hydrate.season_failed", anime_id=str(anime.id), error=str(exc))
            continue
        for episode in episodes:
            await matcher.upsert_tmdb_episode(anime.id, int(number), episode)
            written += 1

    for field in (
        "tagline",
        "homepage",
        "in_production",
        "original_language",
        "origin_country",
        "languages",
        "number_of_episodes",
        "number_of_seasons",
        "vote_count",
        "episode_run_time",
        "tmdb_type",
        "last_air_date",
        "networks",
        "created_by",
        # C'est par ici que les œuvres déjà cataloguées récupèrent leur titre
        # français : elles ne repassent pas par le matcher, seulement par
        # cette complétion, déclenchée à l'ouverture de leur fiche.
        "title_fr",
    ):
        value = getattr(media, field, None)
        if value in (None, "", []) or getattr(anime, field, None) == value:
            continue
        if field == "last_air_date" and isinstance(value, str):
            try:
                value = date.fromisoformat(value)
            except ValueError:
                continue
        setattr(anime, field, value)

    await session.flush()
    return written


#: Ce qu'une release doit porter pour entrer au catalogue quand elle ne
#: vient pas du groupe de référence.
#:
#: Le plancher est le VOSTFR — audio japonais, sous-titres français. Le
#: plafond est le MULTI, qui embarque la piste française **et** les
#: sous-titres. Entre les deux, tout ce qui parle français convient.
#:
#: Sont écartés le RAW (aucun sous-titre), le VOSTA (sous-titres anglais) et
#: tout ce qui ne se rattache à aucune de ces natures — sous-titres
#: espagnols, chinois, portugais, qui abondent sur Nyaa et n'aideraient
#: personne ici.
_LANGUES_ACCEPTEES = frozenset(
    {
        LanguageKind.VOSTFR,
        LanguageKind.SUBFRENCH,
        LanguageKind.VF,
        LanguageKind.MULTI,
    }
)


def _porte_du_francais(raw_title: str) -> bool:
    """Cette publication se regarde-t-elle en français ?

    La nature annoncée ne suffit pas seule : un ``VF`` sans sous-titres reste
    du français, mais un ``MULTI`` qui n'embarquerait ni piste ni sous-titre
    français serait un faux ami. On vérifie donc les pistes déduites, qui
    disent ce qu'on trouvera réellement dans le fichier.

    Un titre illisible est refusé plutôt que supposé : dans le doute, ne pas
    encombrer le sélecteur de source vaut mieux que d'y glisser une piste
    qu'on ne comprendra pas.
    """
    try:
        parsed = default_parser.parse(raw_title)
    except ParseError:
        return False

    return _has_french_tracks(parsed)


def _has_french_tracks(parsed: ParsedRelease) -> bool:
    return parsed.language_kind in _LANGUES_ACCEPTEES and (
        "fr" in parsed.audio_langs or "fr" in parsed.sub_langs
    )


async def _search_names(session: Any, anime: Anime) -> list[tuple[str, int | None]]:
    """Sous quels noms chercher cette œuvre sur Nyaa.

    Le point aveugle était là. Les groupes publient sous le nom japonais
    translittéré — « Tensei Shitara Slime Datta Ken » — alors qu'on ne
    cherchait que sous le titre stocké dans ``title_romaji``, lequel ne
    contient pas de romaji : quand l'original est en kanji, ce champ reçoit
    le titre anglais faute de mieux. Les trois noms essayés n'en faisaient
    donc qu'un seul, en anglais, et l'œuvre restait sans sources.

    Les alias comblent le trou. Ils viennent de deux sources qui se
    complètent : les noms alternatifs de TMDB, romaji en tête, et les
    libellés des releases déjà rapprochées — ces derniers étant, par
    construction, exactement ceux qu'emploient les groupes.

    Les noms en kanji sont écartés : Nyaa indexe en caractères latins.
    """
    noms: dict[str, tuple[str, int | None]] = {}

    def ajouter(valeur: Any, saison: int | None = None) -> None:
        if not isinstance(valeur, str):
            return
        titre = valeur.strip()
        cle = titre.casefold()
        if not titre or not is_latin_script(titre):
            return
        # Un alias appris sur S01 ne doit pas limiter le titre canonique,
        # déjà ajouté sans saison, aux recherches de la première saison.
        noms.setdefault(cle, (titre, saison))

    for attr in ("title_romaji", "canonical_title", "title_english"):
        ajouter(getattr(anime, attr, None))

    # Les noms alternatifs de TMDB, romaji en tête : c'est là que se trouve
    # le nom sous lequel les groupes publient.
    alternatifs = (anime.extra or {}).get("alt_titles")
    if isinstance(alternatifs, list):
        for titre in alternatifs:
            ajouter(titre)

    alias = await session.execute(
        select(AnimeAlias.raw_title, AnimeAlias.season_number)
        .where(AnimeAlias.anime_id == anime.id)
        .order_by(AnimeAlias.raw_title)
    )
    for titre, saison in alias:
        ajouter(titre, saison)

    return list(noms.values())


async def _collect(
    client: Any, queries: list[str], found: dict[str, Any], *, user: str | None
) -> None:
    """Interroge Nyaa sous chaque nom et accumule ce qui remonte.

    Tous les noms sont joués, sans arrêt anticipé. C'est le point qui rendait
    la recherche multi-noms inopérante : elle s'interrompait dès qu'un nom
    avait rapporté quelques dizaines de résultats — donc toujours au premier,
    le titre anglais. Le romaji, celui sous lequel publient les groupes,
    n'était jamais essayé. Sur une seule œuvre, le jouer découvre trente-trois
    publications que le titre anglais ne remontait pas.
    """
    for query in queries[:HYDRATE_MAX_QUERIES]:
        try:
            items = await client.search(query, max_pages=2, user=user, category=None)
        except FeedFetchError as exc:
            if not found or "retry_after" in exc.extra:
                raise
            break
        for item in items:
            found.setdefault(item.info_hash, item)


async def _couverture_insuffisante(session: Any, anime: Anime) -> bool:
    """Trop d'épisodes sont-ils encore sans aucune source ?

    La question porte sur les épisodes, pas sur le nombre de publications
    trouvées : c'est le seul angle qui distingue « cette œuvre est couverte »
    de « ce groupe publie beaucoup de variantes des mêmes épisodes ».
    """
    episodes = (
        await session.scalars(
            select(Episode).where(
                Episode.anime_id == anime.id,
                or_(Episode.air_date.is_(None), Episode.air_date <= utcnow().date()),
            )
        )
    ).all()
    if not episodes:
        return True
    covered = await episode_releases(session, episodes, None, compact=True)
    return (len(episodes) - len(covered)) / len(episodes) > HYDRATE_WIDEN_RATIO


async def _hydrate_sources(session: Any, settings: Any, anime: Anime) -> int:
    """Cherche sur Nyaa les liens de cette œuvre et les ingère.

    Le flux RSS ne porte que les 75 dernières publications, toutes œuvres
    confondues : l'historique d'une série ne s'y trouve pas. Cette recherche
    ciblée par titre le remonte.
    """
    feed = await _public_nyaa_feed(session)
    if feed is None:
        return 0

    queries = [name for name, _ in await _search_names(session, anime)]
    if not queries:
        return 0

    client = NyaaScrapeClient(
        timeout=settings.feed_fetch_timeout_seconds,
        user_agent=settings.feed_user_agent,
        max_bytes=settings.feed_max_response_bytes,
        request_delay_seconds=settings.scrape_request_delay_seconds,
    )

    # Le groupe privilégié d'abord, tous noms confondus ; puis, si la moisson
    # reste maigre, la même chose sans restriction de groupe.
    #
    # Cet ordre a son importance. Restreindre à un uploader donne des lots
    # homogènes et évite de remonter quinze versions d'un même épisode, mais
    # ce groupe ne publie pas tout : s'y tenir laissait des séries à moitié
    # pourvues. Le second passage ne coûte que lorsqu'il sert.
    found: dict[str, Any] = {}
    await _collect(client, queries, found, user=HYDRATE_NYAA_USER)
    if await _couverture_insuffisante(session, anime):
        ailleurs: dict[str, Any] = {}
        await _collect(client, queries, ailleurs, user=None)
        # Hors du groupe de référence, la moisson est mondiale : raws
        # japonaises, sous-titres anglais, espagnols, chinois. Rien de tout
        # cela ne se regarde ici, et l'ajouter au catalogue rendrait le
        # sélecteur de source illisible pour un gain nul.
        retenues = {
            empreinte: item
            for empreinte, item in ailleurs.items()
            if _porte_du_francais(item.title)
        }
        ecartees = len(ailleurs) - len(retenues)
        if ecartees:
            log.info("hydrate.foreign_dropped", anime_id=str(anime.id), count=ecartees)
        found.update(retenues)
    if not found:
        return 0

    fresh = await _refresh_known_swarms(session, found)
    if not fresh:
        return 0

    pipeline = IngestionPipeline(session, settings, client=client)
    parser = pipeline._parser_for(feed)
    matcher = AnimeMatcher(
        session,
        settings,
        TmdbClient(settings.tmdb_api_key or "", api_url=settings.tmdb_api_url),
    )
    report = IngestionReport(feed_id=feed.id, feed_name=feed.name)
    for item in fresh:
        try:
            await pipeline._ingest_item(item, feed, parser, matcher, report)
        except ParseError as exc:
            log.debug("hydrate.ingest_failed", title=item.title, error=str(exc))
            continue
    await session.flush()
    return report.items_new


async def _public_nyaa_feed(session: AsyncSession) -> FeedSource | None:
    result = await session.scalars(
        select(FeedSource)
        .where(
            FeedSource.scope == FeedScope.GLOBAL,
            FeedSource.enabled.is_(True),
            FeedSource.kind.in_([FeedKind.NYAA_RSS, FeedKind.NYAA_SCRAPE]),
            or_(FeedSource.url == NYAA_BASE, FeedSource.url.startswith(f"{NYAA_BASE}/")),
        )
        .order_by(FeedSource.priority.desc(), FeedSource.id)
        .limit(1)
    )
    return result.first()


async def _refresh_known_swarms(session: Any, found: dict[str, Any]) -> list[Any]:
    rows = (await session.scalars(select(Release).where(Release.info_hash.in_(found)))).all()
    checked_at = utcnow()
    for release in rows:
        item = found[release.info_hash]
        release.seeders = item.seeders
        release.leechers = item.leechers
        release.completed_downloads = item.completed
        release.swarm_checked_at = checked_at
    known = {release.info_hash for release in rows}
    return [item for info_hash, item in found.items() if info_hash not in known]


_EPISODE_BATCH = re.compile(
    r"\bbatch\b|"
    r"(?:\b(?:s\d{1,2}e|ep?)|\s[-–—]\s|[\[(]\s*)"
    r"\d{1,5}(?:v\d+)?\s*[-–—~]\s*(?:s\d{1,2}e|ep?)?"
    r"\d{1,5}(?:v\d+)?\b(?!\s*[-–—~]\s*\d)",
    re.IGNORECASE,
)


def _episode_search_names(names: list[tuple[str, int | None]], season: int) -> list[str]:
    # Un titre qui nomme déjà la saison est utile avec un numéro local. Une
    # variation de ponctuation, elle, ne doit pas prendre la place d'un alias.
    unique: dict[tuple[str, int | None], str] = {}
    for name, alias_season in names:
        hint = extract_season_hint(name) or alias_season
        if hint is None or hint == season:
            unique.setdefault((normalize_title(name, drop_noise=False), hint), name)
    candidates = list(unique.values())
    scoped = next((name for (_, hint), name in unique.items() if hint == season), None)
    if scoped is not None and scoped != candidates[0]:
        return [candidates[0], scoped]
    return candidates[:2]


async def hydrate_episode_sources(ctx: dict[str, Any], episode_id: uuid.UUID) -> int:
    """Recherche un épisode absent avec un budget borné et sans créer de fiche."""
    settings = get_settings()
    redis = ctx.get("redis")
    if redis and (delay := await redis.ttl("hydrate:nyaa:backoff")) > 0:
        raise Retry(defer=delay + 1)
    factory, engine = await _session_factory()
    written = 0
    try:
        async with factory() as session:
            episode = await session.get(Episode, episode_id)
            if episode is None or (episode.air_date and episode.air_date > utcnow().date()):
                return 0
            if await episode_releases(session, [episode], None, compact=True):
                return 0
            anime = await session.get(Anime, episode.anime_id)
            feed = await _public_nyaa_feed(session)
            if anime is None:
                return 0
            names = _episode_search_names(
                await _search_names(session, anime), episode.season_number
            )
            if feed is None or not names:
                raise EpisodeSourceSearchUnavailableError()
            client = NyaaScrapeClient(
                timeout=settings.feed_fetch_timeout_seconds,
                user_agent=settings.feed_user_agent,
                max_bytes=settings.feed_max_response_bytes,
                request_delay_seconds=settings.scrape_request_delay_seconds,
            )
            marker = f"S{episode.season_number:02d}E{episode.episode_number:02d}"
            offset = await session.scalar(
                select(AnimeSeason.absolute_offset).where(
                    AnimeSeason.anime_id == anime.id,
                    AnimeSeason.season_number == episode.season_number,
                )
            )
            absolute = episode.absolute_number or (offset or 0) + episode.episode_number
            suffixes = (
                marker,
                f"{absolute:02d}",
                f"{episode.episode_number:02d}",
                f"S{episode.season_number:02d}",
                f"EP{absolute:02d}",
            )
            if anime.kind is AnimeKind.MOVIE:
                searches: list[tuple[str, str | None]] = [(name, None) for name in names]
            else:
                searches = [
                    (f"{name} {suffix}", None)
                    for suffix in dict.fromkeys(suffixes)
                    for name in names
                ]
            # Réserver une page par titre au groupe de référence, dix pages au total.
            searches = searches[: 10 - len(names)]
            searches.extend((name, HYDRATE_NYAA_USER) for name in names)

            pipeline = IngestionPipeline(
                session,
                settings,
                client=client,
                tmdb=TmdbClient(settings.tmdb_api_key or "", api_url=settings.tmdb_api_url),
            )
            matcher = AnimeMatcher(session, settings)
            checked: set[str] = set()
            for index, (query, uploader) in enumerate(searches):
                if index:
                    await asyncio.sleep(settings.scrape_request_delay_seconds)
                items = await client.search(query, max_pages=1, category=None, user=uploader)
                found = {item.info_hash: item for item in items if item.info_hash not in checked}
                packs = []
                for item in await _refresh_known_swarms(session, found):
                    try:
                        parsed = default_parser.parse(item.title)
                    except ParseError:
                        checked.add(item.info_hash)
                        continue
                    trusted_untagged = (
                        uploader == HYDRATE_NYAA_USER
                        and parsed.language_kind is LanguageKind.UNKNOWN
                    )
                    if not (_has_french_tracks(parsed) or trusted_untagged):
                        continue
                    checked.add(item.info_hash)
                    if not parsed.pack and (
                        "batch" in parsed.flags or _EPISODE_BATCH.search(item.title)
                    ):
                        continue
                    numbered = (
                        parsed.episode_number is not None or parsed.absolute_number is not None
                    )
                    if anime.kind is not AnimeKind.MOVIE and not numbered and not parsed.pack:
                        continue
                    match = await matcher.match_catalogued(parsed)
                    if match is None or match.anime_id != anime.id:
                        continue
                    if parsed.pack:
                        if anime.kind is AnimeKind.MOVIE:
                            continue
                        season, first = await pipeline.pack_anchor(
                            anime.id, parsed, match.season_number
                        )
                        if season == episode.season_number and parsed.pack.covers(
                            season,
                            episode.episode_number,
                            episode.absolute_number,
                            first_local=first,
                            offset=offset,
                        ):
                            packs.append((item, parsed, first))
                        continue
                    numbering = await pipeline._resolve_numbering(anime.id, parsed)
                    if (
                        parsed.season_number is None
                        and match.season_number is not None
                        and parsed.absolute_number is None
                        and numbering == (parsed.effective_season, parsed.effective_episode)
                    ):
                        numbering = (match.season_number, parsed.effective_episode)
                    if numbering == (episode.season_number, episode.episode_number):
                        written += int(
                            await pipeline._upsert_release(item, parsed, episode.id, feed)
                        )
                # Préférer une source unitaire trouvée sur la même page. Un lot
                # peut dépanner sans créer de nouveaux épisodes lors de la recherche.
                if not written:
                    for item, parsed, first in packs:
                        anchor = await session.scalar(
                            select(Episode.id).where(
                                Episode.anime_id == anime.id,
                                Episode.season_number == episode.season_number,
                                Episode.episode_number == first,
                            )
                        )
                        written += int(
                            await pipeline._upsert_release(item, parsed, anchor or episode.id, feed)
                        )
                if written:
                    break
            await session.commit()
    except FeedFetchError as exc:
        delay = 60
        header = exc.extra.get("retry_after")
        if header:
            with suppress(TypeError, ValueError, OverflowError):
                if header.isdecimal():
                    delay = int(header)
                else:
                    delay = int((parsedate_to_datetime(header) - utcnow()).total_seconds()) + 1
        delay = max(60, delay)
        if redis and "retry_after" in exc.extra:
            await redis.set("hydrate:nyaa:backoff", "1", ex=delay)
        raise Retry(defer=delay) from exc
    finally:
        await engine.dispose()
    if written and redis:
        await CacheService(redis, settings).bump_namespace(HOME_NAMESPACE)
    log.info("hydrate.episode_sources_done", written=written)
    return written


async def mark_feed_unhealthy(ctx: dict[str, Any], feed_id: uuid.UUID) -> None:
    """Désactive un flux après trop d'échecs consécutifs."""
    _ = ctx
    factory, engine = await _session_factory()
    try:
        async with factory() as session:
            await session.execute(
                update(FeedSource)
                .where(FeedSource.id == feed_id)
                .where(FeedSource.consecutive_failures >= 20)
                .values(enabled=False)
            )
            await session.commit()
    finally:
        await engine.dispose()


_ = (UserAnimeState, WatchSession)
