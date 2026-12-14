"""Gestion des flux : création, test, collecte, résolution des rapprochements.

Ce service est partagé par le panel d'administration et par les paramètres
avancés des utilisateurs. Les garde-fous (validation d'URL, allowlist, quota)
sont appliqués **au même endroit** pour les deux : c'est ce qui garantit qu'un
flux personnel ne dispose jamais de plus de latitude qu'un flux global.
"""

from __future__ import annotations

import uuid
from dataclasses import asdict

from sqlalchemy import and_, func, select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.ext.asyncio import AsyncSession

from anima.core.clock import utcnow
from anima.core.config import Settings
from anima.core.exceptions import (
    ConflictError,
    NotFoundError,
    PermissionDeniedError,
    QuotaExceededError,
)
from anima.core.logging import get_logger
from anima.db.types import FeedKind, FeedScope, FeedStatus, MatchStatus
from anima.ingestion.matcher import AnimeMatcher
from anima.ingestion.parser import ParsedRelease
from anima.ingestion.pipeline import IngestionPipeline
from anima.integrations.tmdb import TmdbClient
from anima.integrations.url_safety import validate_feed_url
from anima.models.catalog import AnimeAlias
from anima.models.ingestion import FeedSource, PendingMatch
from anima.schemas.ingestion import (
    FeedCreate,
    FeedOut,
    FeedPreviewResponse,
    FeedPreviewRow,
    FeedUpdate,
    ResolveMatchRequest,
)

log = get_logger(__name__)

#: Libellés d'état, écrits pour quelqu'un qui n'a jamais ouvert une base de
#: données. Le panel affiche cette phrase telle quelle.
HEALTH_LABELS = {
    FeedStatus.NEVER_RUN: "Jamais collecté",
    FeedStatus.OK: "Fonctionne normalement",
    FeedStatus.UNREACHABLE: "Le site ne répond pas",
    FeedStatus.PARSE_FAILED: "Format non reconnu",
    FeedStatus.REJECTED: "Adresse refusée",
}


#: Idem pour le mode de collecte : ce qui compte pour l'administrateur, c'est
#: « est-ce que je récupère tout ou seulement le récent ? », pas le nom
#: technique du protocole.
MODE_LABELS = {
    FeedKind.NYAA_RSS: "Dernières publications (75 maximum)",
    FeedKind.NYAA_SCRAPE: "Catalogue complet",
    FeedKind.GENERIC_RSS: "Dernières publications (75 maximum)",
}


def to_feed_out(feed: FeedSource) -> FeedOut:
    out = FeedOut.model_validate(feed)
    out.health_label = HEALTH_LABELS.get(feed.last_status, "État inconnu")
    out.mode_label = MODE_LABELS.get(feed.kind, "Mode inconnu")
    out.supports_backfill = feed.kind is FeedKind.NYAA_SCRAPE
    return out


class FeedService:
    def __init__(self, session: AsyncSession, settings: Settings) -> None:
        self._session = session
        self._settings = settings

    # ── Lecture ──────────────────────────────────────────────────────────
    async def list_feeds(
        self, *, scope: FeedScope, owner_id: uuid.UUID | None = None
    ) -> list[FeedOut]:
        conditions = [FeedSource.scope == scope]
        if scope is FeedScope.USER:
            conditions.append(FeedSource.owner_user_id == owner_id)
        stmt = (
            select(FeedSource)
            .where(and_(*conditions))
            .order_by(FeedSource.priority.desc(), FeedSource.created_at)
        )
        return [to_feed_out(f) for f in (await self._session.execute(stmt)).scalars().all()]

    async def get_feed(
        self, feed_id: uuid.UUID, *, owner_id: uuid.UUID | None = None
    ) -> FeedSource:
        feed = await self._session.get(FeedSource, feed_id)
        if feed is None:
            raise NotFoundError("Ce flux n'existe pas.")
        if owner_id is not None and feed.owner_user_id != owner_id:
            # 403 plutôt que 404 : l'utilisateur est authentifié et connaît
            # déjà l'identifiant, inutile de brouiller le message.
            raise PermissionDeniedError("Ce flux ne vous appartient pas.")
        return feed

    # ── Écriture ─────────────────────────────────────────────────────────
    async def create_feed(
        self,
        payload: FeedCreate,
        *,
        scope: FeedScope,
        owner_id: uuid.UUID | None = None,
    ) -> FeedOut:
        url = validate_feed_url(str(payload.url), allowed_hosts=self._settings.feed_allowed_hosts)

        if scope is FeedScope.USER:
            count = await self._session.scalar(
                select(func.count())
                .select_from(FeedSource)
                .where(
                    and_(
                        FeedSource.scope == FeedScope.USER,
                        FeedSource.owner_user_id == owner_id,
                    )
                )
            )
            if (count or 0) >= self._settings.user_feed_quota:
                raise QuotaExceededError(
                    f"Vous avez atteint la limite de {self._settings.user_feed_quota} "
                    "flux personnels. Supprimez-en un pour en ajouter un nouveau."
                )

        feed = FeedSource(
            name=payload.name,
            url=url,
            kind=(FeedKind.NYAA_SCRAPE if payload.full_catalog else FeedKind.NYAA_RSS),
            scope=scope,
            owner_user_id=owner_id if scope is FeedScope.USER else None,
            parser_profile_id=payload.parser_profile_id,
            enabled=payload.enabled,
            priority=payload.priority,
            poll_interval_seconds=payload.poll_interval_seconds,
        )
        self._session.add(feed)
        try:
            await self._session.flush()
        except IntegrityError as exc:
            await self._session.rollback()
            raise ConflictError("Ce flux est déjà enregistré.") from exc

        await self._session.commit()
        return to_feed_out(feed)

    async def update_feed(
        self,
        feed_id: uuid.UUID,
        payload: FeedUpdate,
        *,
        owner_id: uuid.UUID | None = None,
    ) -> FeedOut:
        feed = await self.get_feed(feed_id, owner_id=owner_id)
        data = payload.model_dump(exclude_unset=True)

        if "url" in data and data["url"] is not None:
            feed.url = validate_feed_url(
                str(data.pop("url")), allowed_hosts=self._settings.feed_allowed_hosts
            )
            # L'adresse a changé : les en-têtes de cache conditionnel de
            # l'ancienne cible n'ont plus aucun sens et empêcheraient la
            # première collecte.
            feed.etag = None
            feed.last_modified = None
            feed.last_status = FeedStatus.NEVER_RUN

        # ``full_catalog`` est une commodité d'interface, pas une colonne :
        # on la traduit en mode de collecte avant la boucle générique, sinon
        # le ``setattr`` échouerait sur un attribut inexistant.
        if (full_catalog := data.pop("full_catalog", None)) is not None:
            feed.kind = FeedKind.NYAA_SCRAPE if full_catalog else FeedKind.NYAA_RSS

        for key, value in data.items():
            if value is not None:
                setattr(feed, key, value)

        await self._session.commit()
        return to_feed_out(feed)

    async def delete_feed(self, feed_id: uuid.UUID, *, owner_id: uuid.UUID | None = None) -> None:
        feed = await self.get_feed(feed_id, owner_id=owner_id)
        await self._session.delete(feed)
        await self._session.commit()

    # ── Test à blanc ─────────────────────────────────────────────────────
    async def preview(self, url: str, *, limit: int = 10) -> FeedPreviewResponse:
        """Montre ce que le flux produirait, **sans rien écrire**.

        C'est la fonctionnalité qui rend le panel utilisable par quelqu'un qui
        ne connaît rien aux bases de données : on voit le résultat avant de
        valider, plutôt que de découvrir après coup un catalogue pollué.
        """
        safe_url = validate_feed_url(url, allowed_hosts=self._settings.feed_allowed_hosts)
        pipeline = IngestionPipeline(self._session, self._settings)
        rows = await pipeline.preview(safe_url, limit=limit)

        works = {r.work_title.lower() for r in rows if r.recognized}
        needs_review = sum(1 for r in rows if not r.recognized or r.note)

        return FeedPreviewResponse(
            # ``asdict`` et non ``vars`` : PreviewRow est un dataclass à
            # ``slots``, il n'a donc pas de ``__dict__``.
            rows=[FeedPreviewRow(**asdict(r)) for r in rows],
            items_seen=len(rows),
            works_detected=len(works),
            needs_review=needs_review,
            summary=(
                f"{len(rows)} élément(s) lu(s), {len(works)} œuvre(s) reconnue(s), "
                f"{needs_review} à vérifier."
            ),
        )

    # ── Collecte ─────────────────────────────────────────────────────────
    async def collect_now(self, feed_id: uuid.UUID) -> FeedOut:
        feed = await self.get_feed(feed_id)
        pipeline = IngestionPipeline(self._session, self._settings)
        await pipeline.run_feed(feed)
        await self._session.commit()
        return to_feed_out(feed)

    async def backfill_now(self, feed_id: uuid.UUID, *, max_pages: int | None = None) -> FeedOut:
        """« Tout récupérer » — remonte le catalogue page par page.

        Opération longue par nature : plusieurs dizaines de requêtes espacées
        d'une seconde. Le panel l'affiche comme une tâche de fond, et un
        second appel ne recommence pas de zéro (les ``info_hash`` déjà connus
        servent de borne d'arrêt).
        """
        feed = await self.get_feed(feed_id)
        pipeline = IngestionPipeline(self._session, self._settings)
        await pipeline.run_backfill(feed, max_pages=max_pages)
        await self._session.commit()
        return to_feed_out(feed)

    async def due_feeds(self) -> list[FeedSource]:
        """Flux dont l'intervalle de collecte est écoulé.

        Un flux en échec répété est espacé progressivement (recul
        exponentiel plafonné) : marteler un site qui ne répond pas ne le fera
        pas répondre, mais fera bannir notre adresse IP.
        """
        now = utcnow()
        stmt = select(FeedSource).where(FeedSource.enabled.is_(True))
        due: list[FeedSource] = []
        for feed in (await self._session.execute(stmt)).scalars().all():
            if feed.last_polled_at is None:
                due.append(feed)
                continue
            backoff = min(2**feed.consecutive_failures, 16)
            elapsed = (now - feed.last_polled_at).total_seconds()
            if elapsed >= feed.poll_interval_seconds * backoff:
                due.append(feed)
        return due

    # ── Rapprochements en attente ────────────────────────────────────────
    async def list_pending(self, *, limit: int = 50) -> list[PendingMatch]:
        stmt = (
            select(PendingMatch)
            .where(PendingMatch.status == MatchStatus.PENDING)
            # Les titres qui bloquent le plus de releases remontent en tête :
            # un clic y débloque plusieurs dizaines d'entrées.
            .order_by(PendingMatch.occurrences.desc(), PendingMatch.created_at)
            .limit(limit)
        )
        return list((await self._session.execute(stmt)).scalars().all())

    async def resolve_pending(
        self,
        pending_id: uuid.UUID,
        payload: ResolveMatchRequest,
        *,
        resolved_by: uuid.UUID,
    ) -> None:
        """Tranche un rapprochement depuis le panel, en un clic.

        L'alias créé ici est définitif : le même titre ne reviendra plus
        jamais dans la file. C'est ce qui fait que la charge de modération
        décroît avec le temps au lieu de s'accumuler.
        """
        pending = await self._session.get(PendingMatch, pending_id)
        if pending is None:
            raise NotFoundError("Cette entrée n'existe plus.")

        if payload.ignore:
            pending.status = MatchStatus.IGNORED
            pending.resolved_by_id = resolved_by
            pending.resolved_at = utcnow()
            await self._session.commit()
            return

        anime_id = payload.anime_id
        if anime_id is None and payload.tmdb_id is not None:
            matcher = AnimeMatcher(
                self._session,
                self._settings,
                TmdbClient(self._settings.tmdb_api_key or "", api_url=self._settings.tmdb_api_url),
            )
            parsed = ParsedRelease(
                raw_title=pending.raw_title,
                work_title=str(pending.parsed.get("work_title", pending.raw_title)),
                normalized_title=pending.normalized_title,
                synonyms=_as_str_list(pending.parsed.get("synonyms")),
                season_number=pending.parsed.get("season_number"),  # type: ignore[arg-type]
            )
            try:
                anime_id = await matcher.import_by_tmdb_id(payload.tmdb_id, parsed=parsed)
            except LookupError as exc:
                raise NotFoundError(str(exc)) from exc

        if anime_id is None:
            raise ConflictError("Indiquez soit un anime du catalogue, soit un identifiant TMDB.")

        self._session.add(
            AnimeAlias(
                anime_id=anime_id,
                normalized_title=pending.normalized_title,
                raw_title=pending.raw_title[:500],
                source="manual",
                confidence=1.0,
            )
        )
        pending.status = MatchStatus.RESOLVED
        pending.resolved_anime_id = anime_id
        pending.resolved_by_id = resolved_by
        pending.resolved_at = utcnow()
        await self._session.commit()

    # ── Divers ───────────────────────────────────────────────────────────
    async def ensure_default_feed(self) -> FeedSource:
        """Crée le flux de référence au premier démarrage, s'il manque."""
        existing = (
            await self._session.execute(
                select(FeedSource).where(
                    and_(
                        FeedSource.scope == FeedScope.GLOBAL,
                        FeedSource.url == self._settings.default_feed_url,
                    )
                )
            )
        ).scalar_one_or_none()
        if existing is not None:
            return existing

        feed = FeedSource(
            name="Tsundere-Raws (Nyaa)",
            url=self._settings.default_feed_url,
            kind=FeedKind.NYAA_RSS,
            scope=FeedScope.GLOBAL,
            priority=1_000,
        )
        self._session.add(feed)
        await self._session.commit()
        log.info("feed.default_created", url=feed.url)
        return feed


def _as_str_list(value: object) -> list[str]:
    """Lit une liste de chaînes issue d'une colonne JSONB.

    Le contenu d'un JSONB est du ``object`` pour le vérificateur de types :
    il faut donc valider la forme à l'exécution plutôt que de l'affirmer.
    """
    if not isinstance(value, list):
        return []
    return [str(item) for item in value]
