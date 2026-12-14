"""Client de flux RSS Nyaa.

Deux précautions qui comptent en production :

- ``defusedxml`` plutôt que la bibliothèque standard : un flux distant est une
  entrée non fiable, et ``xml.etree`` est vulnérable aux attaques par
  expansion d'entités (« milliard de rires »), qui saturent la mémoire du
  worker avec quelques kilo-octets.
- Requêtes conditionnelles (``ETag`` / ``If-Modified-Since``) : le flux est
  interrogé toutes les quinze minutes alors qu'il change quelques fois par
  jour. Sans elles, on retélécharge 80 Ko pour rien à chaque passage, et on
  se fait légitimement limiter par le site.
"""

from __future__ import annotations

from dataclasses import dataclass
from datetime import datetime
from email.utils import parsedate_to_datetime

import httpx
from defusedxml import ElementTree as DefusedET

from anima.core.exceptions import FeedFetchError
from anima.core.logging import get_logger
from anima.ingestion.normalize import parse_size_to_bytes

log = get_logger(__name__)

NYAA_NS = {"nyaa": "https://nyaa.si/xmlns/nyaa"}

#: Trackers publics ajoutés au magnet. Le flux ne fournit qu'un ``infoHash`` ;
#: sans trackers, un client sans DHT actif ne trouverait aucun pair.
DEFAULT_TRACKERS = (
    "udp://tracker.opentrackr.org:1337/announce",
    "udp://open.stealth.si:80/announce",
    "udp://tracker.torrent.eu.org:451/announce",
    "udp://exodus.desync.com:6969/announce",
)


@dataclass(slots=True)
class FeedItem:
    title: str
    info_hash: str
    magnet_uri: str
    torrent_url: str | None
    external_id: str | None
    size_bytes: int
    seeders: int
    leechers: int
    completed: int
    category: str | None
    is_trusted: bool
    is_remake: bool
    published_at: datetime | None


@dataclass(slots=True)
class FeedFetchResult:
    items: list[FeedItem]
    etag: str | None
    last_modified: str | None
    not_modified: bool = False


def build_magnet(info_hash: str, display_name: str) -> str:
    from urllib.parse import quote

    trackers = "".join(f"&tr={quote(t, safe='')}" for t in DEFAULT_TRACKERS)
    return f"magnet:?xt=urn:btih:{info_hash.lower()}&dn={quote(display_name)}{trackers}"


def parse_feed(xml_text: str) -> list[FeedItem]:
    try:
        root = DefusedET.fromstring(xml_text)
    except Exception as exc:
        raise FeedFetchError("Le contenu reçu n'est pas un flux RSS valide.") from exc

    items: list[FeedItem] = []
    for node in root.findall(".//item"):
        title = (node.findtext("title") or "").strip()
        info_hash = (node.findtext("nyaa:infoHash", namespaces=NYAA_NS) or "").strip()
        if not title or len(info_hash) != 40:
            # Sans info_hash valide, aucune clé d'idempotence : on ignore
            # plutôt que d'insérer une ligne qu'on ne saura jamais dédoublonner.
            continue

        published: datetime | None = None
        if raw_date := node.findtext("pubDate"):
            try:
                published = parsedate_to_datetime(raw_date)
            except (TypeError, ValueError):
                published = None

        guid = node.findtext("guid") or ""
        items.append(
            FeedItem(
                title=title,
                info_hash=info_hash.lower(),
                magnet_uri=build_magnet(info_hash, title),
                torrent_url=node.findtext("link"),
                external_id=guid.rsplit("/", 1)[-1] or None,
                size_bytes=parse_size_to_bytes(
                    node.findtext("nyaa:size", namespaces=NYAA_NS) or ""
                ),
                seeders=_int(node.findtext("nyaa:seeders", namespaces=NYAA_NS)),
                leechers=_int(node.findtext("nyaa:leechers", namespaces=NYAA_NS)),
                completed=_int(node.findtext("nyaa:downloads", namespaces=NYAA_NS)),
                category=node.findtext("nyaa:category", namespaces=NYAA_NS),
                is_trusted=(node.findtext("nyaa:trusted", namespaces=NYAA_NS) == "Yes"),
                is_remake=(node.findtext("nyaa:remake", namespaces=NYAA_NS) == "Yes"),
                published_at=published,
            )
        )
    return items


def _int(value: str | None) -> int:
    try:
        return int(value or 0)
    except (TypeError, ValueError):
        return 0


class NyaaClient:
    def __init__(
        self,
        *,
        timeout: float = 20.0,
        user_agent: str = "AnimaBot/0.1",
        max_bytes: int = 8 * 1024 * 1024,
    ) -> None:
        self._timeout = timeout
        self._user_agent = user_agent
        self._max_bytes = max_bytes

    async def fetch(
        self, url: str, *, etag: str | None = None, last_modified: str | None = None
    ) -> FeedFetchResult:
        headers = {"User-Agent": self._user_agent, "Accept": "application/rss+xml, text/xml"}
        if etag:
            headers["If-None-Match"] = etag
        if last_modified:
            headers["If-Modified-Since"] = last_modified

        try:
            async with httpx.AsyncClient(
                timeout=self._timeout,
                follow_redirects=False,  # une redirection contournerait l'allowlist
                headers=headers,
            ) as client:
                response = await client.get(url)
        except httpx.TimeoutException as exc:
            raise FeedFetchError("Le site n'a pas répondu à temps.") from exc
        except httpx.HTTPError as exc:
            raise FeedFetchError("Le site est injoignable pour le moment.") from exc

        if response.status_code == 304:
            return FeedFetchResult(
                items=[], etag=etag, last_modified=last_modified, not_modified=True
            )
        if response.status_code == 429:
            raise FeedFetchError(
                "Le site limite temporairement nos requêtes. Nouvelle tentative plus tard."
            )
        if response.status_code >= 400:
            raise FeedFetchError(f"Le site a répondu par une erreur ({response.status_code}).")
        if len(response.content) > self._max_bytes:
            raise FeedFetchError("La réponse du site est anormalement volumineuse.")

        return FeedFetchResult(
            items=parse_feed(response.text),
            etag=response.headers.get("ETag"),
            last_modified=response.headers.get("Last-Modified"),
        )
