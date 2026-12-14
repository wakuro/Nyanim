"""Pipeline d'ingestion : flux → parsing → rapprochement → catalogue.

::

    FeedSource → fetch → parse → match → upsert épisode → upsert release
                   ↑                ↓
              ETag/304        PendingMatch si ambigu

Idempotence de bout en bout
---------------------------
``Release.info_hash`` est unique. Relancer la collecte cent fois ne crée aucun
doublon : les insertions déjà connues se replient sur une mise à jour des
compteurs de swarm. C'est précisément ce qui autorise un worker en
*at-least-once* comme arq, sans avoir besoin de garanties transactionnelles
sur la file elle-même.

Le regroupement, concrètement
-----------------------------
Sur le flux de référence, 75 releases produisent 35 épisodes et 32 œuvres. Ce
n'est pas un effet de bord : trois unicités l'imposent — ``info_hash`` pour le
torrent, ``(anime_id, saison, épisode)`` pour l'épisode, et
``AnimeAlias.normalized_title`` pour l'œuvre.
"""

from __future__ import annotations

import uuid
from dataclasses import dataclass, field
from datetime import datetime

from sqlalchemy import func, literal_column, select
from sqlalchemy.dialects.postgresql import insert as pg_insert
from sqlalchemy.ext.asyncio import AsyncSession

from anima.core.clock import utcnow
from anima.core.config import Settings
from anima.core.exceptions import FeedFetchError, ParseError
from anima.core.logging import get_logger
from anima.core.metrics import ingestion_items_total, ingestion_run_seconds
from anima.db.types import FeedKind, FeedScope, FeedStatus, ReleaseVisibility
from anima.ingestion.matcher import AnimeMatcher
from anima.ingestion.parser import ParsedRelease, ReleaseTitleParser, default_parser
from anima.integrations.feed_client import FeedClient, PaginatedFeedClient
from anima.integrations.nyaa import FeedItem, NyaaClient
from anima.integrations.nyaa_scrape import NyaaScrapeClient
from anima.integrations.tmdb import TmdbClient
from anima.models.catalog import AnimeSeason, Episode
from anima.models.ingestion import FeedSource, IngestionRun
from anima.models.release import Release

log = get_logger(__name__)


def _require_tmdb_key(settings: Settings) -> str:
    """Sans clé, le matcher fonctionne en mode dégradé (alias only, tout le
    reste part en file humaine) — même comportement que l'absence de client
    sous l'ancienne intégration. Le message dit quoi configurer."""
    if settings.tmdb_api_key:
        return settings.tmdb_api_key
    log.warning("tmdb.no_api_key", hint="Définissez TMDB_API_KEY dans l'environnement.")
    return ""


@dataclass(slots=True)
class IngestionReport:
    feed_id: uuid.UUID | None
    feed_name: str
    items_seen: int = 0
    items_new: int = 0
    items_duplicate: int = 0
    items_pending: int = 0
    items_failed: int = 0
    not_modified: bool = False
    status: FeedStatus = FeedStatus.OK
    error: str | None = None
    #: Œuvres et épisodes touchés — sert à invalider le cache au plus juste.
    touched_anime_ids: set[uuid.UUID] = field(default_factory=set)
    #: Titres d'œuvres nouvellement créées — déclenchent un rattrapage
    #: historique ciblé pour aspirer les épisodes antérieurs au RSS.
    new_anime_titles: set[str] = field(default_factory=set)

    def as_stats(self) -> dict[str, object]:
        return {
            "items_seen": self.items_seen,
            "items_new": self.items_new,
            "items_duplicate": self.items_duplicate,
            "items_pending": self.items_pending,
            "items_failed": self.items_failed,
        }


@dataclass(slots=True)
class PreviewRow:
    """Une ligne du tableau « Tester ce flux » du panel d'administration."""

    raw_title: str
    work_title: str
    season: int
    episode: int
    language: str
    resolution: str
    codec: str
    recognized: bool
    note: str = ""


#: Toutes les combien de publications on valide la transaction en cours.
#:
#: Deux cents : assez pour que la validation ne coûte rien à l'échelle du
#: parcours, assez peu pour qu'aucune requête de l'API n'attende plus de
#: quelques secondes derrière un verrou.
_COMMIT_EVERY = 200


class IngestionPipeline:
    def __init__(
        self,
        session: AsyncSession,
        settings: Settings,
        *,
        client: FeedClient | None = None,
        tmdb: TmdbClient | None = None,
    ) -> None:
        self._session = session
        self._settings = settings
        #: Un client explicite l'emporte toujours (tests, prévisualisation
        #: forcée). Sinon il est choisi d'après le mode du flux.
        self._injected_client = client
        self._client = client or self._build_client(FeedKind.NYAA_RSS)
        self._tmdb = tmdb or TmdbClient(_require_tmdb_key(settings), api_url=settings.tmdb_api_url)

    def _build_client(self, kind: FeedKind) -> FeedClient:
        settings = self._settings
        if kind is FeedKind.NYAA_SCRAPE:
            return NyaaScrapeClient(
                timeout=settings.feed_fetch_timeout_seconds,
                user_agent=settings.feed_user_agent,
                max_bytes=settings.feed_max_response_bytes,
                request_delay_seconds=settings.scrape_request_delay_seconds,
                max_pages=settings.scrape_max_pages,
            )
        return NyaaClient(
            timeout=settings.feed_fetch_timeout_seconds,
            user_agent=settings.feed_user_agent,
            max_bytes=settings.feed_max_response_bytes,
        )

    def _client_for(self, feed: FeedSource) -> FeedClient:
        if self._injected_client is not None:
            return self._injected_client
        return self._build_client(feed.kind)

    # ─────────────────────────────────────────────────────────────────────
    async def run_feed(self, feed: FeedSource) -> IngestionReport:
        report = IngestionReport(feed_id=feed.id, feed_name=feed.name)
        started = utcnow()

        with ingestion_run_seconds.time():
            try:
                result = await self._client_for(feed).fetch(
                    feed.url, etag=feed.etag, last_modified=feed.last_modified
                )
            except FeedFetchError as exc:
                report.status = FeedStatus.UNREACHABLE
                report.error = str(exc)
                await self._finish_feed(feed, report, started)
                return report

            if result.not_modified:
                report.not_modified = True
                await self._finish_feed(feed, report, started)
                return report

            feed.etag = result.etag
            feed.last_modified = result.last_modified
            parser = self._parser_for(feed)
            matcher = AnimeMatcher(self._session, self._settings, self._tmdb)

            await self._ingest_items(result.items, feed, parser, matcher, report)

        await self._finish_feed(feed, report, started)
        return report

    # ─────────────────────────────────────────────────────────────────────
    async def run_backfill(
        self, feed: FeedSource, *, max_pages: int | None = None, deep: bool = False
    ) -> IngestionReport:
        """Remonte tout le catalogue d'un flux, page par page.

        Le RSS plafonne à 75 entrées et ignore la pagination : sans ce
        rattrapage, tout ce qui a été publié avant les 75 dernières releases
        reste hors d'atteinte. La lecture des pages de listing, elle, pagine
        réellement.

        Le mode de collecte n'y fait rien
        ---------------------------------
        Un flux Nyaa lu en RSS et le même lu en listing désignent la **même**
        source ; seul le transport diffère, et l'adresse de listing se déduit
        de l'adresse RSS. Refuser le rattrapage parce que le flux est réglé en
        RSS revenait donc à refuser pour une raison de forme — et c'est ce que
        faisait cette méthode, chaque nuit, en silence.

        ``deep`` désarme l'arrêt anticipé
        ---------------------------------
        En temps normal on s'arrête dès qu'une page n'apporte plus rien : ce
        qui est plus ancien est déjà en base, et un second passage coûte une
        requête au lieu de quarante.

        Ce raisonnement suppose qu'on a **déjà** remonté le catalogue une
        fois. Sur une base construite au fil du RSS, la première page est
        connue et tout ce qui est derrière ne l'est pas : l'arrêt anticipé se
        déclenchait dès la page 1, et le rattrapage ne rattrapait jamais rien.
        """
        report = IngestionReport(feed_id=feed.id, feed_name=feed.name)
        started = utcnow()
        client = self._client_for(feed)

        if not isinstance(client, PaginatedFeedClient):
            if feed.kind is FeedKind.NYAA_RSS:
                client = self._build_client(FeedKind.NYAA_SCRAPE)
            else:
                report.status = FeedStatus.REJECTED
                report.error = (
                    "Ce flux ne sait pas paginer : seuls les flux Nyaa "
                    "peuvent être remontés au-delà de leurs dernières "
                    "publications."
                )
                await self._finish_feed(feed, report, started)
                return report
        assert isinstance(client, PaginatedFeedClient)

        with ingestion_run_seconds.time():
            try:
                result = await client.fetch_all(
                    feed.url,
                    max_pages=max_pages,
                    known_hashes=None if deep else await self._known_hashes(feed),
                )
            except FeedFetchError as exc:
                report.status = FeedStatus.UNREACHABLE
                report.error = str(exc)
                await self._finish_feed(feed, report, started)
                return report

            parser = self._parser_for(feed)
            matcher = AnimeMatcher(self._session, self._settings, self._tmdb)
            await self._ingest_items(result.items, feed, parser, matcher, report)

        await self._finish_feed(feed, report, started)
        return report

    async def _known_hashes(self, feed: FeedSource) -> frozenset[str]:
        rows = await self._session.execute(
            select(Release.info_hash).where(Release.feed_source_id == feed.id)
        )
        return frozenset(str(h) for h in rows.scalars())

    async def _ingest_items(
        self,
        items: list[FeedItem],
        feed: FeedSource,
        parser: ReleaseTitleParser,
        matcher: AnimeMatcher,
        report: IngestionReport,
    ) -> None:
        for position, item in enumerate(items, start=1):
            report.items_seen += 1
            try:
                await self._ingest_item(item, feed, parser, matcher, report)
            except ParseError as exc:
                report.items_failed += 1
                ingestion_items_total.labels(feed=feed.name, outcome="parse_error").inc()
                log.info("ingestion.parse_failed", title=item.title, error=str(exc))

            # On valide par tranches plutôt qu'à la toute fin.
            #
            # La cartographie nocturne traverse 7 500 publications en huit
            # minutes. Tout valider d'un bloc tenait une transaction en
            # écriture ouverte pendant ces huit minutes : Postgres y garde
            # ses verrous, ne peut plus recycler les lignes mortes, et les
            # requêtes de l'API attendent derrière. Se connecter à
            # l'application pendant une cartographie devenait impossible.
            #
            # Par tranches, chaque lot est visible aussitôt et la fenêtre de
            # blocage se compte en secondes. Une interruption en cours de
            # route ne perd plus que le dernier lot — ce qui vaut mieux que
            # de tout perdre, et le passage suivant le rattrape.
            if position % _COMMIT_EVERY == 0:
                await self._session.commit()

    # ─────────────────────────────────────────────────────────────────────
    async def _ingest_item(
        self,
        item: FeedItem,
        feed: FeedSource,
        parser: ReleaseTitleParser,
        matcher: AnimeMatcher,
        report: IngestionReport,
    ) -> None:
        parsed = parser.parse(item.title)
        match = await matcher.match(parsed)

        if not match.resolved:
            report.items_pending += 1
            ingestion_items_total.labels(feed=feed.name, outcome="pending_match").inc()
            return

        assert match.anime_id is not None
        episode_id = await self._upsert_episode(
            match.anime_id, parsed, item.published_at, season_override=match.season_number
        )
        created = await self._upsert_release(item, parsed, episode_id, feed)

        report.touched_anime_ids.add(match.anime_id)
        # Si l'œuvre vient d'être créée, on retiendra son titre pour un
        # rattrapage historique ciblé (épisodes antérieurs au RSS).
        if match.created:
            report.new_anime_titles.add(parsed.work_title)
        if created:
            report.items_new += 1
            ingestion_items_total.labels(feed=feed.name, outcome="new").inc()
        else:
            report.items_duplicate += 1
            ingestion_items_total.labels(feed=feed.name, outcome="duplicate").inc()

    # ─────────────────────────────────────────────────────────────────────
    async def _upsert_episode(
        self,
        anime_id: uuid.UUID,
        parsed: ParsedRelease,
        published_at: datetime | None,
        *,
        season_override: int | None = None,
    ) -> uuid.UUID:
        """Retourne l'épisode unique correspondant, en le créant au besoin.

        C'est ici que les 2 à 4 variantes d'un même S01E09 convergent vers une
        ligne unique — le contrat ``(anime_id, saison, épisode)`` s'en charge.

        ``season_override`` vient du rapprochement (:class:`AnimeMatcher`) :
        seul ce dernier sait qu'un OAV sans numérotation propre a été rattaché
        à la saison N d'une autre œuvre. Le laisser à ``None`` reproduit le
        calcul habituel, fondé sur le titre de *cette* release.
        """
        if parsed.pack is not None:
            season, episode = await self.pack_anchor(anime_id, parsed, season_override)
        elif season_override is not None:
            season, episode = season_override, parsed.effective_episode
        else:
            season, episode = await self._resolve_numbering(anime_id, parsed)

        table = Episode.__table__
        stmt = (
            pg_insert(Episode)
            .values(
                anime_id=anime_id,
                season_number=season,
                episode_number=episode,
                absolute_number=parsed.absolute_number,
                published_at=published_at,
            )
            .on_conflict_do_update(
                index_elements=[
                    table.c.anime_id,
                    table.c.season_number,
                    table.c.episode_number,
                ],
                # La date de publication retenue est la plus ancienne connue :
                # c'est la vraie date de mise à disposition de l'épisode, pas
                # celle de la variante qu'on vient de croiser.
                set_={
                    "published_at": _least(table.c.published_at, published_at),
                    "absolute_number": func.coalesce(
                        table.c.absolute_number, parsed.absolute_number
                    ),
                },
            )
            .returning(table.c.id)
        )
        return uuid.UUID(str((await self._session.execute(stmt)).scalar_one()))

    async def pack_anchor(
        self, anime_id: uuid.UUID, parsed: ParsedRelease, alias_season: int | None
    ) -> tuple[int, int]:
        """Privilégier la saison explicite, puis l'absolu, enfin la saison de l'alias."""
        pack = parsed.pack
        assert pack is not None
        if pack.season is not None:
            return pack.season, pack.first
        season, number = await self._resolve_numbering(anime_id, parsed)
        if not pack.absolute and number == pack.first and alias_season:
            return alias_season, number
        return season, number

    async def _resolve_numbering(
        self, anime_id: uuid.UUID, parsed: ParsedRelease
    ) -> tuple[int, int]:
        """Range une release sous la bonne saison et le bon numéro.

        Trois cas, du plus explicite au plus muet.

        « S02E12 » ne demande rien : le titre porte les deux nombres.

        « Detective Conan EP1211 » annonce une numérotation absolue, sans
        dire à quelle saison elle correspond. Les décalages enregistrés par
        saison donnent la réponse.

        « Tensei Shitara Slime Datta Ken - 36 » est le cas ambigu, et le plus
        fréquent : ce groupe numérotait en absolu avant de passer au format
        « SxxExx ». Le titre seul ne permet pas de trancher — sauf quand le
        nombre **dépasse la taille de la première saison**. Il ne peut alors
        pas en être le énième épisode, et c'est donc un numéro absolu. En
        deçà, on garde la lecture littérale : elle est la bonne dans la
        grande majorité des cas, et rien ne justifierait de la renverser.
        """
        if parsed.absolute_number is not None:
            return await self._depuis_absolu(anime_id, parsed.absolute_number)
        if parsed.episode_number is None:
            return parsed.effective_season, parsed.effective_episode

        annoncee = parsed.season_number
        taille = await self._taille_saison(anime_id, annoncee or 1)

        # Un numéro qui dépasse la taille de sa saison ne peut pas en être un
        # épisode : c'est un numéro absolu, quoi que le titre annonce par
        # ailleurs.
        if taille and parsed.episode_number > taille:
            saison, numero = await self._depuis_absolu(anime_id, parsed.episode_number)
            # « S01 » n'est pas une revendication : c'est ce qu'écrivent les
            # groupes qui ne suivent pas les saisons. « One Piece S01E717 »
            # désigne le 717e épisode diffusé, pas le 717e d'une saison qui
            # en compte soixante et un — et le même épisode, publié par un
            # autre groupe sous « One Piece - 717 », se rangeait bien, lui,
            # en S17E25. On traite donc les deux pareil.
            if annoncee is None or annoncee == 1:
                if saison > 1:
                    return saison, numero
            elif saison == annoncee:
                # Le titre donne la saison *et* numérote en absolu —
                # « Slime Season 4 - 86 ». On ne s'y fie que si la conversion
                # retombe sur la saison annoncée : c'est le titre lui-même
                # qui valide alors la lecture. Sinon on ne touche à rien,
                # l'incohérence pouvant venir d'ailleurs.
                return saison, numero

        return parsed.effective_season, parsed.effective_episode

    async def _taille_saison(self, anime_id: uuid.UUID, season_number: int) -> int | None:
        """Nombre d'épisodes annoncé pour cette saison, si TMDB le sait."""
        return (
            await self._session.execute(
                select(AnimeSeason.episode_count)
                .where(AnimeSeason.anime_id == anime_id)
                .where(AnimeSeason.season_number == season_number)
            )
        ).scalar_one_or_none()

    async def _depuis_absolu(self, anime_id: uuid.UUID, absolu: int) -> tuple[int, int]:
        """Traduit un numéro absolu en (saison, épisode).

        Le décalage d'une saison est le nombre d'épisodes diffusés avant son
        premier. On prend la dernière saison dont le décalage reste inférieur
        au numéro cherché.

        Sans décalage connu, l'épisode reste sous son numéro absolu en saison
        1 : c'est cohérent d'un passage à l'autre, donc sans doublon, et cela
        vaut mieux que de le ranger au hasard.
        """
        stmt = (
            select(AnimeSeason.season_number, AnimeSeason.absolute_offset)
            .where(AnimeSeason.anime_id == anime_id)
            .where(AnimeSeason.absolute_offset.is_not(None))
            .order_by(AnimeSeason.absolute_offset.desc())
        )
        for season_number, offset in (await self._session.execute(stmt)).all():
            if offset is not None and absolu > offset:
                return int(season_number), absolu - int(offset)
        return 1, absolu

    # ─────────────────────────────────────────────────────────────────────
    async def _upsert_release(
        self,
        item: FeedItem,
        parsed: ParsedRelease,
        episode_id: uuid.UUID,
        feed: FeedSource,
    ) -> bool:
        """Insère la release, ou rafraîchit son swarm si déjà connue.

        Retourne ``True`` seulement pour une véritable création.
        """
        is_user_feed = feed.scope is FeedScope.USER
        table = Release.__table__
        stmt = (
            pg_insert(Release)
            .values(
                episode_id=episode_id,
                feed_source_id=feed.id,
                owner_user_id=feed.owner_user_id if is_user_feed else None,
                info_hash=item.info_hash,
                magnet_uri=item.magnet_uri,
                torrent_url=item.torrent_url,
                external_id=item.external_id,
                raw_title=item.title,
                release_group=parsed.release_group,
                language_kind=parsed.language_kind,
                audio_langs=parsed.audio_langs,
                sub_langs=parsed.sub_langs,
                resolution=parsed.resolution,
                video_codec=parsed.video_codec,
                audio_codec=parsed.audio_codec,
                source_platform=parsed.source_platform,
                flags=parsed.flags,
                size_bytes=item.size_bytes,
                seeders=item.seeders,
                leechers=item.leechers,
                completed_downloads=item.completed,
                swarm_checked_at=utcnow(),
                published_at=item.published_at,
                is_trusted=item.is_trusted,
                is_remake=item.is_remake,
                # Une release issue d'un flux personnel ne doit jamais
                # apparaître dans le catalogue public.
                visibility=(
                    ReleaseVisibility.OWNER_ONLY if is_user_feed else ReleaseVisibility.PUBLIC
                ),
                parsed=parsed.to_dict(),
            )
            .on_conflict_do_update(
                index_elements=[table.c.info_hash],
                # Seuls les compteurs vivants sont rafraîchis : les métadonnées
                # d'une release ne changent pas, et les réécrire ferait perdre
                # une éventuelle correction manuelle.
                set_={
                    "seeders": item.seeders,
                    "leechers": item.leechers,
                    "completed_downloads": item.completed,
                    "swarm_checked_at": utcnow(),
                },
            )
            # ``xmax = 0`` est la façon fiable de distinguer, dans un UPSERT,
            # une insertion d'une mise à jour : comparer created_at et
            # updated_at échoue dès que les deux tombent dans la même
            # transaction, puisque ``now()`` y renvoie un instant figé.
            .returning(table.c.id, literal_column("(xmax = 0)").label("inserted"))
        )
        row = (await self._session.execute(stmt)).one()
        return bool(row.inserted)

    # ─────────────────────────────────────────────────────────────────────
    async def _finish_feed(
        self, feed: FeedSource, report: IngestionReport, started: datetime
    ) -> None:
        now = utcnow()
        feed.last_polled_at = now
        feed.last_status = report.status
        feed.last_error = report.error
        if report.status is FeedStatus.OK:
            feed.last_success_at = now
            feed.consecutive_failures = 0
        else:
            feed.consecutive_failures += 1
        feed.stats = report.as_stats()

        self._session.add(
            IngestionRun(
                feed_source_id=feed.id,
                started_at=started,
                finished_at=now,
                status=report.status,
                items_seen=report.items_seen,
                items_new=report.items_new,
                items_duplicate=report.items_duplicate,
                items_pending=report.items_pending,
                items_failed=report.items_failed,
                error=report.error,
            )
        )

    def _parser_for(self, feed: FeedSource) -> ReleaseTitleParser:
        profile = feed.parser_profile
        if profile is None or not profile.rules:
            return default_parser
        return ReleaseTitleParser(profile.rules)

    # ─────────────────────────────────────────────────────────────────────
    async def preview(self, url: str, *, limit: int = 10) -> list[PreviewRow]:
        """Analyse à blanc, pour le bouton « Tester » du panel.

        Rien n'est écrit en base : l'administrateur voit ce qui *va* se passer
        avant de valider le flux. C'est ce qui rend la fonctionnalité
        utilisable sans rien connaître aux bases de données.
        """
        result = await self._client.fetch(url)
        rows: list[PreviewRow] = []
        for item in result.items[:limit]:
            try:
                parsed = default_parser.parse(item.title)
            except ParseError as exc:
                rows.append(
                    PreviewRow(
                        raw_title=item.title,
                        work_title="—",
                        season=0,
                        episode=0,
                        language="—",
                        resolution="—",
                        codec="—",
                        recognized=False,
                        note=str(exc),
                    )
                )
                continue

            rows.append(
                PreviewRow(
                    raw_title=item.title,
                    work_title=parsed.work_title,
                    season=parsed.effective_season,
                    episode=parsed.effective_episode,
                    language=parsed.language_kind.value,
                    resolution=parsed.resolution.value,
                    codec=parsed.video_codec.value,
                    recognized=bool(parsed.work_title),
                    note="" if parsed.resolution.value != "unknown" else "qualité non détectée",
                )
            )
        return rows


def _least(column: object, value: datetime | None) -> object:
    """``LEAST`` tolérant aux valeurs nulles."""
    if value is None:
        return column
    return func.least(func.coalesce(column, value), value)
