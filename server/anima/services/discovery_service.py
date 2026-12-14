"""Chercher au-delà du catalogue, et faire entrer ce qu'on y trouve.

Le catalogue ne contient que ce que l'ingestion a croisé : les œuvres dont
une release est passée dans le flux Nyaa ces derniers jours. Chercher là
dedans revient à demander « que voulez-vous voir, parmi ce que nous avons
attrapé cette semaine ? » — une question qui n'a pas de sens pour quelqu'un
qui tape le nom d'une série vieille de dix ans.

D'où deux gestes distincts, et volontairement séparés :

- :func:`search` classe ensemble catalogue et TMDB. À pertinence égale,
  les œuvres cataloguées passent devant : on sait les ouvrir tout de suite.
- :func:`import_from_tmdb` ne s'exécute qu'au moment où l'on clique. Importer
  les vingt résultats d'une recherche remplirait la base de ce que personne
  n'a demandé ; importer celui qu'on ouvre, c'est exactement le signal qu'on
  attendait.
"""

from __future__ import annotations

import asyncio
import contextlib
import re
import uuid
from collections.abc import Iterable
from enum import IntEnum
from typing import Any

from rapidfuzz.distance import DamerauLevenshtein
from sqlalchemy import ARRAY, Select, Text, any_, case, func, literal, select, union_all
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import InstrumentedAttribute, load_only, raiseload, selectinload

from anima.core.config import Settings
from anima.core.logging import get_logger
from anima.db.types import AnimeKind
from anima.ingestion.matcher import AnimeMatcher
from anima.ingestion.normalize import strip_accents
from anima.ingestion.parser import default_parser
from anima.integrations.tmdb import TmdbClient, TmdbMedia
from anima.models.catalog import Anime, AnimeAlias
from anima.schemas.catalog import AnimeSearchHit

log = get_logger(__name__)

#: Langue des recherches montrées à l'utilisateur. Le rapprochement des
#: releases, lui, garde l'anglais — voir :meth:`TmdbClient.search`.
DISPLAY_LANGUAGE = "fr-FR"
REMOTE_TIMEOUT = 1.5
_TRANSLATION = str.maketrans({"œ": "oe", "æ": "ae", "ø": "o", "ß": "ss"})


class _Rank(IntEnum):
    EXACT = 0
    PREFIX = 1
    CONTAINS = 2
    TYPO = 3
    OTHER = 4


def _words(title: str) -> list[str]:
    value = strip_accents(title).lower().translate(_TRANSLATION)
    return re.findall(r"[^\W_]+", value)


def title_key(query: str) -> str:
    """Même forme compacte que l'index trigramme des titres, sans joker SQL."""
    return "".join(_words(query))


def _rank(key: str, titles: Iterable[str | None]) -> tuple[_Rank, str | None]:
    best = _Rank.OTHER
    matched = None
    for title in titles:
        if not title or not isinstance(title, str):
            continue
        words = _words(title)
        compact = "".join(words)
        if compact == key:
            return _Rank.EXACT, title
        if compact.startswith(key) and best > _Rank.PREFIX:
            best, matched = _Rank.PREFIX, title
        elif key in compact and best > _Rank.CONTAINS:
            best, matched = _Rank.CONTAINS, title
        elif (
            len(key) >= 4
            and best == _Rank.OTHER
            and any(
                DamerauLevenshtein.distance(key, part, score_cutoff=1) <= 1
                for part in (compact, *words)
            )
        ):
            best, matched = _Rank.TYPO, title
    return best, matched


def _patterns(key: str) -> list[str]:
    """LIKE ANY sur l'index trigramme ; seuls nos motifs introduisent des jokers."""
    if len(key) < 4:
        return [f"%{key}%"]
    # Pour les recherches longues, deux fragments disjoints suffisent comme
    # préfiltre : une inversion adjacente en laisse toujours un intact.
    if len(key) > 16:
        size = (len(key) - 1) // 2
        return [f"%{key[:size]}%", f"%{key[-size:]}%"]
    variants: set[str] = set()
    for i in range(len(key)):
        left, right = key[:i], key[i + 1 :]
        variants.update((left + right, left + "_" + right, left + "_" + key[i:]))
        if right:
            variants.add(left + right[0] + key[i] + right[1:])
    return [f"%{key}%", *(f"%|{v}|%" for v in variants)]


def _catalog_query(key: str, limit: int) -> Select[tuple[Anime]]:
    patterns = literal(_patterns(key), type_=ARRAY(Text))

    def candidates(
        id_col: InstrumentedAttribute[uuid.UUID], column: InstrumentedAttribute[str]
    ) -> Select[tuple[uuid.UUID, int]]:
        rank = case(
            (column.like(f"%||{key}||%"), int(_Rank.EXACT)),
            (column.like(f"%||{key}%"), int(_Rank.PREFIX)),
            (column.like(f"%{key}%"), int(_Rank.CONTAINS)),
            else_=int(_Rank.TYPO),
        )
        return select(id_col.label("id"), rank.label("rank")).where(column.like(any_(patterns)))

    matches = union_all(
        candidates(Anime.id, Anime.title_key),
        candidates(AnimeAlias.anime_id, AnimeAlias.title_key),
    ).subquery()
    best = select(matches.c.id, func.min(matches.c.rank).label("rank")).group_by(matches.c.id)
    scores = best.subquery()
    return (
        select(Anime)
        .join(scores, scores.c.id == Anime.id)
        .options(
            raiseload("*"),
            load_only(
                Anime.id,
                Anime.tmdb_id,
                Anime.kind,
                Anime.status,
                Anime.canonical_title,
                Anime.title_fr,
                Anime.title_romaji,
                Anime.title_english,
                Anime.title_native,
                Anime.search_text,
                Anime.extra,
                Anime.season_year,
                Anime.cover_image_url,
                Anime.banner_image_url,
                Anime.logo_image_url,
                Anime.color_hex,
                Anime.average_score,
            ),
            selectinload(Anime.aliases).load_only(AnimeAlias.raw_title),
        )
        .order_by(scores.c.rank, Anime.popularity_score.desc().nulls_last(), Anime.id)
        .limit(max(100, 4 * limit))
    )


async def _remote(tmdb: TmdbClient, query: str) -> list[TmdbMedia]:
    # Chaque endpoint rend une page de vingt entrées : ne pas la tronquer
    # au nombre demandé par l'interface avant d'avoir examiné les titres.
    pages = await asyncio.gather(
        asyncio.wait_for(
            tmdb.search(query, per_page=20, language=DISPLAY_LANGUAGE), REMOTE_TIMEOUT
        ),
        asyncio.wait_for(
            tmdb.search_movies(query, per_page=20, language=DISPLAY_LANGUAGE), REMOTE_TIMEOUT
        ),
        return_exceptions=True,
    )
    found = []
    for page in pages:
        if isinstance(page, Exception):
            log.warning("discovery.tmdb_search_failed", term=query, error=str(page))
        elif isinstance(page, BaseException):
            raise page
        else:
            found.extend(page)
    return found


def media_type_of(anime: Anime) -> str:
    """Le compartiment TMDB d'une œuvre déjà cataloguée.

    TMDB range films et séries sous des identifiants indépendants : le même
    nombre désigne les deux, sans rapport. Redemander une fiche sans préciser
    lequel rapporte donc, dans le meilleur des cas, une erreur — et dans le
    pire, l'œuvre de quelqu'un d'autre.
    """
    return "movie" if anime.kind is AnimeKind.MOVIE else "tv"


async def search(
    session: AsyncSession,
    term: str,
    tmdb: TmdbClient | None,
    *,
    limit: int = 24,
) -> list[AnimeSearchHit]:
    """Classe les titres exacts, préfixes, extraits puis fautes simples."""
    query = term.strip()
    key = title_key(query)
    if len(key) < 2:
        return []

    # La requête HTTP ne dépend pas de PostgreSQL. Une erreur SQL ou une
    # déconnexion doit aussi interrompre les deux appels externes.
    remote = asyncio.create_task(_remote(tmdb, query)) if tmdb is not None else None
    try:
        local = (await session.execute(_catalog_query(key, limit))).scalars().all()
    except BaseException:
        if remote is not None:
            remote.cancel()
            await asyncio.gather(remote, return_exceptions=True)
        raise
    found = await remote if remote is not None else []
    ranked: list[tuple[_Rank, AnimeSearchHit]] = []
    seen: dict[tuple[str, int], int] = {}
    for anime in local:
        alternatives = (anime.extra or {}).get("alt_titles")
        rank, matched = _rank(
            key,
            (
                anime.canonical_title,
                anime.title_fr,
                anime.title_romaji,
                anime.title_english,
                anime.title_native,
                *(alternatives if isinstance(alternatives, list) else []),
                *(alias.raw_title for alias in anime.aliases),
            ),
        )
        # L'ancien index peut contenir des variantes supplémentaires, mais
        # sa concaténation ne doit jamais apparaître comme sous-titre.
        if rank == _Rank.OTHER and anime.search_text:
            rank, _ = _rank(key, (anime.search_text,))
        if rank == _Rank.OTHER:
            continue
        hit = AnimeSearchHit(
            anime_id=anime.id,
            tmdb_id=anime.tmdb_id,
            media_type=media_type_of(anime),
            title=anime.title_fr or anime.canonical_title,
            matched_title=matched,
            title_romaji=anime.title_romaji,
            year=anime.season_year,
            cover_image_url=anime.cover_image_url,
            banner_image_url=anime.banner_image_url,
            logo_image_url=anime.logo_image_url,
            color_hex=anime.color_hex,
            kind=anime.kind.value,
            status=anime.status.value,
            average_score=anime.average_score,
        )
        if anime.tmdb_id is not None:
            seen[hit.media_type, anime.tmdb_id] = len(ranked)
        ranked.append((rank, hit))

    for media in found:
        identity = (media.media_type, media.tmdb_id)
        rank, matched = _rank(key, (media.title_fr, *media.all_titles, *media.alt_titles))
        if identity in seen:
            index = seen[identity]
            current, hit = ranked[index]
            if rank < current:
                hit.matched_title = matched
                ranked[index] = (rank, hit)
            continue
        seen[identity] = len(ranked)
        hit = AnimeSearchHit(
            anime_id=None,
            tmdb_id=media.tmdb_id,
            media_type=media.media_type,
            title=media.title_fr or media.title_english or media.title_romaji or str(media.tmdb_id),
            matched_title=matched,
            title_romaji=media.title_romaji,
            year=media.season_year,
            cover_image_url=media.cover_image_url,
            kind="movie" if media.media_type == "movie" else "tv",
            status=None,
            average_score=None,
        )
        ranked.append((rank, hit))
    ranked.sort(key=lambda pair: pair[0])
    out = [hit for _, hit in ranked]
    return out[:limit]


async def import_from_tmdb(
    session: AsyncSession,
    settings: Settings,
    tmdb: TmdbClient,
    tmdb_id: int,
    *,
    media_type: str = "tv",
    arq: Any = None,
) -> uuid.UUID:
    """Fait entrer une œuvre au catalogue et lance sa complétion.

    La fiche TMDB est écrite tout de suite — l'appelant a besoin d'un
    identifiant pour ouvrir quelque chose. Les épisodes et les liens, eux,
    partent au worker : une page TMDB par saison puis deux pages Nyaa, cela
    se compte en dizaines de secondes, ce qui est intenable dans la requête
    d'un clic.

    Lève ``LookupError`` si TMDB ne connaît pas l'identifiant.
    """
    media = await tmdb.get_by_id(tmdb_id, media_type=media_type)
    if media is None:
        raise LookupError(f"TMDB ne connaît pas l'identifiant {tmdb_id}.")

    # Le matcher veut une release analysée : c'est sa forme d'entrée, et elle
    # porte le titre sous lequel enregistrer les alias. On lui en fabrique
    # une à partir du titre TMDB — il n'y a pas de vraie release ici.
    title = media.title_english or media.title_romaji or str(tmdb_id)
    matcher = AnimeMatcher(session, settings, tmdb)
    anime_id = await matcher.import_by_tmdb_id(
        tmdb_id,
        parsed=default_parser.parse(f"{title} S01E01"),
        media_type=media_type,
    )
    await session.commit()

    if arq is not None:
        # L'échec de la mise en file ne doit pas faire échouer l'import : la
        # fiche existe, elle se complétera à sa première ouverture.
        with contextlib.suppress(Exception):
            await arq.enqueue_job("hydrate_anime", anime_id)

    return anime_id
