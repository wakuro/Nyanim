"""Profil de goût et affinité d'une œuvre.

Le principe : quelques œuvres de référence citées par l'utilisateur valent
mieux qu'un historique de visionnage seul. L'historique dit ce qui a été
*ouvert* — souvent par curiosité, parfois par erreur — alors qu'un « j'adore »
explicite dit ce qui a *plu*. Les deux sont utilisés, le second pèse plus
lourd.

Le calcul reste entièrement explicable. À chaque recommandation correspond
une raison affichable (« parce que vous aimez l'action et le surnaturel »),
ce qu'un modèle appris ne saurait pas produire — et qui compte davantage ici
qu'un gain de précision : une suggestion incomprise n'est pas suivie.
"""

from __future__ import annotations

import math
import uuid
from collections import Counter
from dataclasses import dataclass, field

from sqlalchemy import func, or_, select
from sqlalchemy.ext.asyncio import AsyncSession

from anima.core.logging import get_logger
from anima.db.types import TasteSentiment, WatchStatus
from anima.integrations.tmdb import TmdbClient
from anima.models.catalog import Anime, Genre, anime_genres
from anima.models.sync import UserAnimeState
from anima.models.taste import UserTasteAnime
from anima.schemas.catalog import TasteSuggestion

log = get_logger(__name__)

#: Ce que « j'adore » pèse face à une simple entrée d'historique. Une œuvre
#: déclarée compte pour trois vues : c'est le seul signal dont on sait qu'il
#: exprime un jugement, et non une exposition.
DECLARED_WEIGHT = 3.0
WATCHED_WEIGHT = 1.0

#: Le rejet mord plus fort qu'un « j'aime » ne caresse. Se voir proposer ce
#: qu'on a explicitement écarté est une erreur bien plus coûteuse, du point
#: de vue de l'utilisateur, qu'une recommandation simplement tiède.
DISLIKE_WEIGHT = 1.6

#: Poids du studio face au genre. Volontairement faible : le studio est un
#: indice de facture, pas de sujet. Aimer trois œuvres du même studio ne veut
#: pas dire vouloir tout son catalogue.
STUDIO_WEIGHT = 0.35

#: Part de la note publique dans le classement final. Juste assez pour
#: départager deux œuvres d'affinité comparable, jamais assez pour qu'un
#: succès hors-goût passe devant une œuvre qui correspond vraiment.
QUALITY_WEIGHT = 0.15


@dataclass
class TasteProfile:
    """Ce qu'on croit savoir des goûts d'un utilisateur."""

    genre_weights: dict[uuid.UUID, float] = field(default_factory=dict)
    genre_names: dict[uuid.UUID, str] = field(default_factory=dict)
    studio_weights: dict[str, float] = field(default_factory=dict)
    #: Œuvres déjà citées ou en bibliothèque : jamais recommandées.
    known_anime_ids: set[uuid.UUID] = field(default_factory=set)

    @property
    def is_empty(self) -> bool:
        return not self.genre_weights and not self.studio_weights

    def affinity(self, anime: Anime) -> float:
        """Score d'affinité, centré sur 0 — négatif = à éviter.

        La somme des poids de genre est divisée par la **racine** du nombre
        de genres. Une somme brute favoriserait mécaniquement les œuvres
        abondamment étiquetées ; diviser par le nombre de genres pénaliserait
        à l'inverse celles qui en cochent plusieurs des bons. La racine tient
        le milieu : cocher trois genres aimés reste meilleur qu'en cocher un,
        sans que dix étiquettes suffisent à passer devant.
        """
        genre_ids = [g.id for g in anime.genres]
        if genre_ids:
            raw = sum(self.genre_weights.get(gid, 0.0) for gid in genre_ids)
            genre_score = raw / math.sqrt(len(genre_ids))
        else:
            genre_score = 0.0

        studio_score = sum(self.studio_weights.get(s, 0.0) for s in (anime.studios or []))

        # La note publique n'entre qu'en appoint, et ramenée sur [0, 1] :
        # elle départage, elle ne décide pas.
        quality = ((anime.average_score or 0.0) / 10.0) * QUALITY_WEIGHT

        return genre_score + studio_score * STUDIO_WEIGHT + quality

    def reasons(self, anime: Anime, limit: int = 2) -> list[str]:
        """Les genres qui expliquent le mieux ce rapprochement."""
        scored = [
            (self.genre_weights.get(g.id, 0.0), self.genre_names.get(g.id, g.name_fr))
            for g in anime.genres
        ]
        positive = sorted((s for s in scored if s[0] > 0), reverse=True)
        return [name for _, name in positive[:limit]]


class TasteService:
    def __init__(self, session: AsyncSession) -> None:
        self._session = session

    async def selections(self, user_id: uuid.UUID) -> dict[TasteSentiment, list[Anime]]:
        """La sélection, œuvres chargées.

        Une seule requête pour les deux camps : le tri se fait en mémoire sur
        une dizaine de lignes au plus.
        """
        rows = (
            await self._session.execute(
                select(Anime, UserTasteAnime.sentiment)
                .join(UserTasteAnime, UserTasteAnime.anime_id == Anime.id)
                .where(UserTasteAnime.user_id == user_id)
                .order_by(UserTasteAnime.created_at)
            )
        ).all()
        out: dict[TasteSentiment, list[Anime]] = {
            TasteSentiment.LOVED: [],
            TasteSentiment.DISLIKED: [],
        }
        for anime, sentiment in rows:
            out[sentiment].append(anime)
        return out

    async def suggest(
        self, term: str, tmdb: TmdbClient | None, *, limit: int = 12
    ) -> list[TasteSuggestion]:
        """Les œuvres proposées à la saisie, catalogue et TMDB confondus.

        Le catalogue passe devant : ce sont les œuvres qu'on saura montrer
        immédiatement, et elles portent déjà leur identifiant. TMDB complète
        avec tout le reste — sans quoi la question posée reviendrait à
        « citez ce que vous aimez parmi ce que nous avons ingesté cette
        semaine ».
        """
        query = term.strip()
        if len(query) < 2:
            return []

        pattern = f"%{query}%"
        local = (
            (
                await self._session.execute(
                    select(Anime)
                    .where(
                        or_(
                            Anime.canonical_title.ilike(pattern),
                            Anime.search_text.ilike(pattern),
                        )
                    )
                    .order_by(func.coalesce(Anime.popularity_score, 0).desc())
                    .limit(limit)
                )
            )
            .scalars()
            .all()
        )

        out = [
            TasteSuggestion(
                tmdb_id=anime.tmdb_id or 0,
                title=anime.canonical_title,
                year=anime.season_year,
                cover_image_url=anime.cover_image_url,
                anime_id=anime.id,
            )
            for anime in local
        ]
        seen = {anime.tmdb_id for anime in local if anime.tmdb_id}

        if tmdb is None:
            return out
        try:
            found = await tmdb.search(query, per_page=limit)
        except Exception as exc:
            # TMDB indisponible : le catalogue local reste proposable, ce qui
            # vaut mieux qu'un écran vide au moment de créer son compte.
            log.warning("taste.tmdb_search_failed", term=query, error=str(exc))
            return out

        for media in found:
            if media.tmdb_id in seen:
                continue
            seen.add(media.tmdb_id)
            out.append(
                TasteSuggestion(
                    tmdb_id=media.tmdb_id,
                    title=media.title_english or media.title_romaji or str(media.tmdb_id),
                    year=media.season_year,
                    cover_image_url=media.cover_image_url,
                    anime_id=None,
                )
            )
        return out[: limit * 2]

    async def replace(
        self,
        user_id: uuid.UUID,
        *,
        loved: list[uuid.UUID],
        disliked: list[uuid.UUID],
    ) -> None:
        """Remplace intégralement la sélection.

        Un remplacement, pas une fusion : l'écran d'édition présente l'état
        complet, donc retirer une œuvre de l'écran doit la retirer du profil.
        Fusionner rendrait toute suppression impossible.
        """
        # Une œuvre citée des deux côtés est ambiguë : le rejet l'emporte,
        # c'est le signal le plus explicite des deux.
        disliked_set = set(disliked)
        loved_set = set(loved) - disliked_set

        existing = (
            (
                await self._session.execute(
                    select(UserTasteAnime).where(UserTasteAnime.user_id == user_id)
                )
            )
            .scalars()
            .all()
        )

        wanted: dict[uuid.UUID, TasteSentiment] = {
            **dict.fromkeys(loved_set, TasteSentiment.LOVED),
            **dict.fromkeys(disliked_set, TasteSentiment.DISLIKED),
        }

        for row in existing:
            if row.anime_id not in wanted:
                await self._session.delete(row)
            elif row.sentiment != wanted[row.anime_id]:
                row.sentiment = wanted.pop(row.anime_id)
            else:
                wanted.pop(row.anime_id)

        for anime_id, sentiment in wanted.items():
            self._session.add(
                UserTasteAnime(user_id=user_id, anime_id=anime_id, sentiment=sentiment)
            )
        await self._session.flush()

    async def profile_for(self, user_id: uuid.UUID) -> TasteProfile:
        """Agrège goûts déclarés et historique en un profil unique."""
        declared = (
            await self._session.execute(
                select(UserTasteAnime.anime_id, UserTasteAnime.sentiment).where(
                    UserTasteAnime.user_id == user_id
                )
            )
        ).all()

        watched = (
            (
                await self._session.execute(
                    select(UserAnimeState.anime_id).where(
                        UserAnimeState.user_id == user_id,
                        UserAnimeState.is_deleted.is_(False),
                        UserAnimeState.status.in_([WatchStatus.WATCHING, WatchStatus.COMPLETED]),
                    )
                )
            )
            .scalars()
            .all()
        )

        # (anime_id, poids signé) — un seul passage, positifs et négatifs mêlés.
        contributions: list[tuple[uuid.UUID, float]] = []
        known: set[uuid.UUID] = set()

        for anime_id, sentiment in declared:
            known.add(anime_id)
            contributions.append(
                (
                    anime_id,
                    DECLARED_WEIGHT
                    if sentiment == TasteSentiment.LOVED
                    else -DECLARED_WEIGHT * DISLIKE_WEIGHT,
                )
            )
        for anime_id in watched:
            known.add(anime_id)
            contributions.append((anime_id, WATCHED_WEIGHT))

        if not contributions:
            return TasteProfile()

        genre_weights: Counter[uuid.UUID] = Counter()
        genre_names: dict[uuid.UUID, str] = {}
        studio_weights: Counter[str] = Counter()

        anime_ids = [a for a, _ in contributions]
        rows = (
            await self._session.execute(
                select(anime_genres.c.anime_id, Genre.id, Genre.name_fr)
                .join(Genre, Genre.id == anime_genres.c.genre_id)
                .where(anime_genres.c.anime_id.in_(anime_ids))
            )
        ).all()
        by_anime: dict[uuid.UUID, list[tuple[uuid.UUID, str]]] = {}
        for anime_id, genre_id, name in rows:
            by_anime.setdefault(anime_id, []).append((genre_id, name))
            genre_names[genre_id] = name

        studios_rows = (
            await self._session.execute(
                select(Anime.id, Anime.studios).where(Anime.id.in_(anime_ids))
            )
        ).all()
        studios_by_anime = {aid: (studios or []) for aid, studios in studios_rows}

        for anime_id, weight in contributions:
            for genre_id, _ in by_anime.get(anime_id, []):
                genre_weights[genre_id] += weight  # type: ignore[assignment]
            for studio in studios_by_anime.get(anime_id, []):
                studio_weights[studio] += weight  # type: ignore[assignment]

        # Normalisation par le poids total investi : sans elle, un profil bâti
        # sur cinquante titres écraserait mécaniquement celui d'un compte
        # neuf, et les deux ne seraient plus comparables au même barème.
        total = sum(abs(w) for _, w in contributions) or 1.0
        return TasteProfile(
            genre_weights={gid: w / total for gid, w in genre_weights.items()},
            genre_names=genre_names,
            studio_weights={s: w / total for s, w in studio_weights.items()},
            known_anime_ids=known,
        )
