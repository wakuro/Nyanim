"""Client AniList (GraphQL) pour l'enrichissement et le rapprochement.

AniList limite à environ 90 requêtes par minute. Le pipeline d'ingestion ne
l'appelle donc **que** lorsque la table d'alias n'a rien trouvé : après
quelques jours de fonctionnement, la quasi-totalité des titres se résout sur
un index local, sans le moindre appel réseau.
"""

from __future__ import annotations

import asyncio
from dataclasses import dataclass, field
from datetime import UTC, datetime
from typing import Any

import httpx

from anima.core.logging import get_logger
from anima.core.metrics import anilist_requests_total

log = get_logger(__name__)

MEDIA_FIELDS = """
      id
      idMal
      title { romaji english native }
      synonyms
      format
      status
      description(asHtml: false)
      episodes
      duration
      seasonYear
      season
      averageScore
      popularity
      coverImage { extraLarge large color }
      bannerImage
      startDate { year month day }
      endDate { year month day }
      genres
      studios(isMain: true) { nodes { name } }
      #: Recalculé par AniList à chaque diffusion — c'est ce qui rend un
      #: planning de simulcast fiable, plutôt que déduit d'une simple date.
      nextAiringEpisode { airingAt episode }
      relations {
        edges {
          # ``version: 2`` corrige un défaut historique d'AniList où le sens
          # de la relation OAV → série mère était parfois inversé. Sans lui,
          # certains OAV se seraient rattachés au mauvais côté de la relation.
          relationType(version: 2)
          node { id type format title { romaji } seasonYear }
        }
      }
      #: 12 suffit très largement pour les personnages principaux et
      #: secondaires ; ``sort: ROLE`` place les rôles ``MAIN`` en tête, ce qui
      #: donne un ordre d'affichage tout fait, sans logique de tri à écrire.
      characters(sort: ROLE, perPage: 12) {
        edges {
          role
          node { id name { full } image { large } }
          # AniList ne fournit quasiment que des voix japonaises — une VF
          # viendrait d'une autre source, jamais d'ici.
          voiceActors(language: JAPANESE) {
            id
            name { full }
            image { large }
            languageV2
          }
        }
      }
"""

SEARCH_QUERY = f"""
query ($search: String, $perPage: Int) {{
  Page(page: 1, perPage: $perPage) {{
    media(search: $search, type: ANIME, sort: SEARCH_MATCH) {{
      {MEDIA_FIELDS}
    }}
  }}
}}
"""

BY_ID_QUERY = f"""
query ($id: Int) {{
  Media(id: $id, type: ANIME) {{
    {MEDIA_FIELDS}
  }}
}}
"""


@dataclass(slots=True)
class AniListRelation:
    """Un lien entre deux œuvres, tel que fourni par AniList.

    ``media_type`` distingue une relation vers une autre œuvre animée d'une
    relation vers son manga ou light novel source (``SOURCE``) — sans ce
    filtre, un OAV se rattacherait parfois à l'entrée manga de la même
    franchise, qui n'existe pas dans notre catalogue.
    """

    relation_type: str
    anilist_id: int
    media_type: str
    format: str | None = None
    title_romaji: str | None = None
    season_year: int | None = None


@dataclass(slots=True)
class AniListVoiceActor:
    anilist_staff_id: int
    name: str
    image_url: str | None = None
    #: Code AniList (« Japanese », « English »…). Presque toujours japonais —
    #: voir le commentaire sur ``MEDIA_FIELDS``.
    language: str = "Japanese"


@dataclass(slots=True)
class AniListCharacter:
    anilist_character_id: int
    name: str
    image_url: str | None = None
    #: ``MAIN`` | ``SUPPORTING`` | ``BACKGROUND``, tel que renvoyé par AniList.
    role: str = "SUPPORTING"
    voice_actors: list[AniListVoiceActor] = field(default_factory=list)


@dataclass(slots=True)
class AniListMedia:
    anilist_id: int
    mal_id: int | None
    title_romaji: str | None
    title_english: str | None
    title_native: str | None
    synonyms: list[str] = field(default_factory=list)
    format: str | None = None
    status: str | None = None
    description: str | None = None
    episodes: int | None = None
    duration: int | None = None
    season_year: int | None = None
    season: str | None = None
    average_score: float | None = None
    popularity: int | None = None
    cover_image_url: str | None = None
    banner_image_url: str | None = None
    color_hex: str | None = None
    genres: list[str] = field(default_factory=list)
    studios: list[str] = field(default_factory=list)
    #: Horodatage UTC exact du prochain épisode ; ``None`` si l'œuvre n'est
    #: pas en diffusion ou qu'AniList n'a pas encore la date.
    next_airing_at: datetime | None = None
    next_airing_episode: int | None = None
    relations: list[AniListRelation] = field(default_factory=list)
    #: Ordre de ``sort: ROLE`` préservé — les rôles ``MAIN`` en tête.
    characters: list[AniListCharacter] = field(default_factory=list)
    raw: dict[str, Any] = field(default_factory=dict)

    @property
    def all_titles(self) -> list[str]:
        titles = [self.title_romaji, self.title_english, self.title_native]
        return [t for t in (*titles, *self.synonyms) if t]


def _relations_from_node(node: dict[str, Any]) -> list[AniListRelation]:
    edges = (node.get("relations") or {}).get("edges") or []
    relations: list[AniListRelation] = []
    for edge in edges:
        child = edge.get("node") or {}
        if child.get("id") is None:
            continue
        title = child.get("title") or {}
        relations.append(
            AniListRelation(
                relation_type=edge.get("relationType") or "OTHER",
                anilist_id=int(child["id"]),
                media_type=child.get("type") or "ANIME",
                format=child.get("format"),
                title_romaji=title.get("romaji"),
                season_year=child.get("seasonYear"),
            )
        )
    return relations


def _characters_from_node(node: dict[str, Any]) -> list[AniListCharacter]:
    edges = (node.get("characters") or {}).get("edges") or []
    characters: list[AniListCharacter] = []
    for edge in edges:
        person = edge.get("node") or {}
        if person.get("id") is None:
            continue
        voice_actors = [
            AniListVoiceActor(
                anilist_staff_id=int(va["id"]),
                name=(va.get("name") or {}).get("full") or "",
                image_url=(va.get("image") or {}).get("large"),
                language=va.get("languageV2") or "Japanese",
            )
            for va in (edge.get("voiceActors") or [])
            if va.get("id") is not None
        ]
        characters.append(
            AniListCharacter(
                anilist_character_id=int(person["id"]),
                name=(person.get("name") or {}).get("full") or "",
                image_url=(person.get("image") or {}).get("large"),
                role=edge.get("role") or "SUPPORTING",
                voice_actors=voice_actors,
            )
        )
    return characters


def _media_from_node(node: dict[str, Any]) -> AniListMedia:
    title = node.get("title") or {}
    cover = node.get("coverImage") or {}
    studios = [s["name"] for s in (node.get("studios") or {}).get("nodes", [])]
    next_airing = node.get("nextAiringEpisode") or {}
    next_airing_at = (
        datetime.fromtimestamp(next_airing["airingAt"], tz=UTC)
        if next_airing.get("airingAt") is not None
        else None
    )
    return AniListMedia(
        anilist_id=int(node["id"]),
        mal_id=node.get("idMal"),
        title_romaji=title.get("romaji"),
        title_english=title.get("english"),
        title_native=title.get("native"),
        synonyms=[s for s in (node.get("synonyms") or []) if s],
        format=node.get("format"),
        status=node.get("status"),
        description=node.get("description"),
        episodes=node.get("episodes"),
        duration=node.get("duration"),
        season_year=node.get("seasonYear"),
        season=node.get("season"),
        average_score=(node["averageScore"] / 10) if node.get("averageScore") else None,
        popularity=node.get("popularity"),
        cover_image_url=cover.get("extraLarge") or cover.get("large"),
        banner_image_url=node.get("bannerImage"),
        color_hex=cover.get("color"),
        genres=list(node.get("genres") or []),
        studios=studios,
        next_airing_at=next_airing_at,
        next_airing_episode=next_airing.get("episode"),
        relations=_relations_from_node(node),
        characters=_characters_from_node(node),
        raw=node,
    )


class AniListClient:
    def __init__(self, api_url: str, *, timeout: float = 15.0) -> None:
        self._api_url = api_url
        self._timeout = timeout
        # AniList compte les requêtes par minute ; une rafale d'ingestion
        # ferait basculer tout le worker en 429 pour une minute entière.
        self._semaphore = asyncio.Semaphore(4)

    async def search(self, term: str, *, per_page: int = 5) -> list[AniListMedia]:
        payload = await self._post(SEARCH_QUERY, {"search": term, "perPage": per_page}, label=term)
        if payload is None:
            return []
        nodes = (payload.get("data") or {}).get("Page", {}).get("media", []) or []
        return [_media_from_node(n) for n in nodes]

    async def get_by_id(self, anilist_id: int) -> AniListMedia | None:
        """Récupère une œuvre par son identifiant AniList.

        Utilisé par la résolution manuelle du panel : l'administrateur choisit
        une proposition, on va chercher la fiche complète pour l'importer.
        """
        payload = await self._post(BY_ID_QUERY, {"id": anilist_id}, label=str(anilist_id))
        if payload is None:
            return None
        node = (payload.get("data") or {}).get("Media")
        return _media_from_node(node) if node else None

    async def trending(self, *, per_page: int = 10) -> list[AniListMedia]:
        """Top 10 AniList — seul usage résiduel d'AniList (home)."""
        query = f"""
query ($perPage: Int) {{
  Page(page: 1, perPage: $perPage) {{
    media(type: ANIME, sort: TRENDING_DESC, isAdult: false) {{
      {MEDIA_FIELDS}
    }}
  }}
}}
"""
        payload = await self._post(query, {"perPage": per_page}, label="trending")
        if payload is None:
            return []
        nodes = (payload.get("data") or {}).get("Page", {}).get("media", []) or []
        return [_media_from_node(n) for n in nodes]

    async def _post(
        self, query: str, variables: dict[str, Any], *, label: str
    ) -> dict[str, Any] | None:
        async with self._semaphore:
            try:
                async with httpx.AsyncClient(timeout=self._timeout) as client:
                    response = await client.post(
                        self._api_url, json={"query": query, "variables": variables}
                    )
            except httpx.HTTPError as exc:
                anilist_requests_total.labels(result="error").inc()
                log.warning("anilist.unreachable", term=label, error=str(exc))
                return None

        if response.status_code == 429:
            anilist_requests_total.labels(result="rate_limited").inc()
            retry_after = int(response.headers.get("Retry-After", "60"))
            log.warning("anilist.rate_limited", retry_after=retry_after)
            return None
        if response.status_code >= 400:
            anilist_requests_total.labels(result="error").inc()
            return None

        payload: dict[str, Any] = response.json()
        if payload.get("errors"):
            anilist_requests_total.labels(result="error").inc()
            log.warning("anilist.graphql_error", errors=payload["errors"])
            return None

        anilist_requests_total.labels(result="ok").inc()
        return payload
