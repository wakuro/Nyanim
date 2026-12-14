"""Collecteur paginé Nyaa — au-delà du plafond du RSS.

Le problème que ce module résout
---------------------------------
Le flux RSS de Nyaa rend **75 entrées, et rien de plus**. Le paramètre de
page y est accepté puis ignoré : ``?page=rss&u=X&p=2`` renvoie exactement les
mêmes 75 ``infoHash`` que ``p=1``. Mesuré, pas supposé.

Les pages de listing, elles, paginent réellement : ``/user/X?p=2`` rend 75
entrées **disjointes** de la page 1. Sur le compte de référence, la
pagination court encore à la page 40 — soit au bas mot trois mille releases
contre soixante-quinze. Sans ce module, tout le catalogue antérieur aux
dernières 75 publications est structurellement hors d'atteinte.

Ce que ce module ne change pas
-------------------------------
**Rien en aval.** La sortie est un :class:`FeedItem`, strictement identique à
celle du lecteur RSS — mêmes champs, mêmes types, même ``info_hash`` en
minuscules. Le pipeline, le parseur de titres, le rapprochement vers les
œuvres et le dédoublonnage continuent de fonctionner sans une ligne de
modification. La normalisation se fait ici, à la frontière du réseau, et
nulle part ailleurs.

:func:`to_rss_xml` complète le tableau : les items collectés peuvent être
re-sérialisés en un document RSS conforme au format Nyaa, que
:func:`anima.integrations.nyaa.parse_feed` relit à l'identique. Les deux
chemins sont donc interchangeables, et un test le vérifie.

Bonne conduite vis-à-vis du site
---------------------------------
Lire quarante pages d'affilée sans précaution, c'est se faire bloquer — et le
mériter. Le collecteur impose une pause entre deux pages, plafonne le nombre
de pages par passe, s'arrête dès qu'une page n'apporte plus rien de nouveau,
et s'annonce avec un ``User-Agent`` identifiable.
"""

from __future__ import annotations

import asyncio
import re
from datetime import UTC, datetime
from email.utils import format_datetime
from urllib.parse import parse_qs, urlencode, urlparse, urlunparse
from xml.sax.saxutils import escape, quoteattr

import httpx
from bs4 import BeautifulSoup
from bs4.element import Tag

from anima.core.exceptions import FeedFetchError
from anima.core.logging import get_logger
from anima.integrations.nyaa import FeedFetchResult, FeedItem

log = get_logger(__name__)

NYAA_BASE = "https://nyaa.si"

_VIEW_HREF_RE = re.compile(r"^/view/(\d+)$")
_BTIH_RE = re.compile(r"btih:([a-fA-F0-9]{40})")


# ── URL ────────────────────────────────────────────────────────────────────
def to_browse_url(url: str) -> str:
    """Traduit une URL de flux RSS en URL de listing paginable.

    L'administrateur a déjà saisi ``?page=rss&u=Tsundere-Raws`` quelque part.
    Lui demander de ressaisir une seconde adresse pour basculer en mode
    paginé serait une source d'erreur gratuite : on la dérive.

    ``…?page=rss&u=X``  → ``…/user/X``
    ``…?page=rss&q=Y``  → ``…/?q=Y``
    ``…/user/X``        → inchangé
    """
    parsed = urlparse(url.strip())
    query = parse_qs(parsed.query)

    if query.get("page", [""])[0] != "rss":
        return urlunparse(parsed)

    query.pop("page", None)
    uploader = query.pop("u", [""])[0] or query.pop("user", [""])[0]

    path = f"/user/{uploader}" if uploader else "/"
    flat = {k: v[0] for k, v in query.items() if v and v[0]}
    return urlunparse(parsed._replace(path=path, query=urlencode(flat)))


def _page_url(browse_url: str, page: int) -> str:
    parsed = urlparse(browse_url)
    query = {k: v[0] for k, v in parse_qs(parsed.query).items() if v}
    query["p"] = str(page)
    return urlunparse(parsed._replace(query=urlencode(query)))


# ── Analyse du listing ─────────────────────────────────────────────────────
def _attr(tag: Tag, name: str) -> str | None:
    value = tag.get(name)
    if isinstance(value, str):
        return value
    if isinstance(value, list) and value:
        return str(value[0])
    return None


def _int(value: str | None) -> int:
    try:
        return int((value or "0").strip().replace(",", ""))
    except (TypeError, ValueError):
        return 0


def parse_listing(html: str, *, base_url: str = NYAA_BASE) -> list[FeedItem]:
    """Extrait les releases d'une page de listing.

    Une ligne est reconnue à la présence d'un lien ``magnet:``, pas à ses
    classes CSS. C'est volontaire : le jour où la feuille de style du site
    change, la collecte continue de fonctionner. Les classes ne servent qu'aux
    drapeaux ``trusted`` / ``remake``, dont l'absence est sans gravité.
    """
    soup = BeautifulSoup(html, "html.parser")
    items: list[FeedItem] = []

    for row in soup.find_all("tr"):
        if not isinstance(row, Tag):
            continue
        magnet_tag = row.select_one('a[href^="magnet:"]')
        if magnet_tag is None:
            continue

        magnet = _attr(magnet_tag, "href") or ""
        hash_match = _BTIH_RE.search(magnet)
        if hash_match is None:
            continue
        info_hash = hash_match.group(1).lower()

        # Le lien du titre, en excluant l'ancre « commentaires » qui pointe
        # vers la même fiche avec un fragment.
        title = ""
        external_id: str | None = None
        for link in row.select('a[href^="/view/"]'):
            href_match = _VIEW_HREF_RE.match(_attr(link, "href") or "")
            if href_match is None:
                continue
            external_id = href_match.group(1)
            title = (_attr(link, "title") or link.get_text(strip=True)).strip()
            break

        if not title:
            # Sans titre, le parseur n'a rien à analyser : on ignore la ligne
            # plutôt que d'insérer une release inexploitable.
            continue

        cells = [c for c in row.find_all("td") if isinstance(c, Tag)]

        torrent_url: str | None = None
        if (dl := row.select_one('a[href^="/download/"]')) is not None:
            torrent_url = f"{base_url}{_attr(dl, 'href') or ''}"

        category: str | None = None
        if (cat := row.select_one('a[href*="/?c="]')) is not None:
            category = _attr(cat, "title")

        published: datetime | None = None
        stamp = row.select_one("td[data-timestamp]")
        if stamp is not None and (epoch := _int(_attr(stamp, "data-timestamp"))):
            published = datetime.fromtimestamp(epoch, tz=UTC)

        # Les trois dernières colonnes sont, dans l'ordre, seeders / leechers
        # / téléchargements terminés. On les lit par la fin : la présence
        # d'une colonne « commentaires » en tête décale les indices, pas eux.
        tail = [c.get_text(strip=True) for c in cells[-3:]]
        seeders, leechers, completed = (
            (_int(tail[0]), _int(tail[1]), _int(tail[2])) if len(tail) == 3 else (0, 0, 0)
        )

        size_bytes = 0
        if len(cells) >= 5:
            from anima.ingestion.normalize import parse_size_to_bytes

            size_bytes = parse_size_to_bytes(cells[-5].get_text(strip=True))

        classes = row.get("class") or []
        class_set = {str(c) for c in classes} if isinstance(classes, list) else set()

        items.append(
            FeedItem(
                title=title,
                info_hash=info_hash,
                magnet_uri=magnet,
                torrent_url=torrent_url,
                external_id=external_id,
                size_bytes=size_bytes,
                seeders=seeders,
                leechers=leechers,
                completed=completed,
                category=category,
                is_trusted="success" in class_set,
                is_remake="danger" in class_set,
                published_at=published,
            )
        )

    return items


# ── Ré-sérialisation au format RSS Nyaa ────────────────────────────────────
def to_rss_xml(items: list[FeedItem], *, title: str = "Anima - Collecte paginée") -> str:
    """Rend les items sous forme d'un document RSS au format Nyaa.

    Utile pour trois choses : archiver une collecte telle qu'un flux l'aurait
    livrée, l'inspecter depuis le panel, et surtout **prouver** que les deux
    chemins d'acquisition sont équivalents —
    ``parse_feed(to_rss_xml(items)) == items``, ce qu'un test vérifie.

    La taille est écrite en octets bruts pour que la conversion soit
    réversible sans perte ; ``« 842.9 MiB »`` ne l'est pas.
    """
    parts = [
        '<?xml version="1.0" encoding="UTF-8"?>',
        '<rss version="2.0" xmlns:nyaa="https://nyaa.si/xmlns/nyaa">',
        "<channel>",
        f"<title>{escape(title)}</title>",
        f"<link>{NYAA_BASE}/</link>",
        "<description>Releases collectées par Anima.</description>",
    ]
    for item in items:
        guid = f"{NYAA_BASE}/view/{item.external_id}" if item.external_id else item.info_hash
        parts.append("<item>")
        parts.append(f"<title>{escape(item.title)}</title>")
        parts.append(f"<link>{escape(item.torrent_url or '')}</link>")
        parts.append(f"<guid isPermaLink={quoteattr('true')}>{escape(guid)}</guid>")
        if item.published_at is not None:
            parts.append(f"<pubDate>{format_datetime(item.published_at)}</pubDate>")
        parts.append(f"<nyaa:infoHash>{item.info_hash}</nyaa:infoHash>")
        parts.append(f"<nyaa:size>{item.size_bytes} B</nyaa:size>")
        parts.append(f"<nyaa:seeders>{item.seeders}</nyaa:seeders>")
        parts.append(f"<nyaa:leechers>{item.leechers}</nyaa:leechers>")
        parts.append(f"<nyaa:downloads>{item.completed}</nyaa:downloads>")
        if item.category:
            parts.append(f"<nyaa:category>{escape(item.category)}</nyaa:category>")
        parts.append(f"<nyaa:trusted>{'Yes' if item.is_trusted else 'No'}</nyaa:trusted>")
        parts.append(f"<nyaa:remake>{'Yes' if item.is_remake else 'No'}</nyaa:remake>")
        parts.append("</item>")

    parts += ["</channel>", "</rss>"]
    return "\n".join(parts)


# ── Client ─────────────────────────────────────────────────────────────────
class NyaaScrapeClient:
    """Lecteur paginé des pages de listing Nyaa.

    Interchangeable avec :class:`anima.integrations.nyaa.NyaaClient` :
    ``fetch()`` rend la première page, ce qui reproduit exactement le
    comportement du RSS. ``fetch_all()`` remonte le catalogue.
    """

    def __init__(
        self,
        *,
        timeout: float = 20.0,
        user_agent: str = "AnimaBot/0.1",
        max_bytes: int = 8 * 1024 * 1024,
        request_delay_seconds: float = 1.0,
        max_pages: int = 40,
    ) -> None:
        self._timeout = timeout
        self._user_agent = user_agent
        self._max_bytes = max_bytes
        self._delay = request_delay_seconds
        self._max_pages = max_pages

    # ── Compatible FeedClient ──────────────────────────────────────────────
    async def fetch(
        self,
        url: str,
        *,
        etag: str | None = None,
        last_modified: str | None = None,
    ) -> FeedFetchResult:
        browse = to_browse_url(url)
        async with self._http() as client:
            html, headers = await self._get(client, _page_url(browse, 1), etag, last_modified)
        if html is None:
            return FeedFetchResult(
                items=[], etag=etag, last_modified=last_modified, not_modified=True
            )
        return FeedFetchResult(
            items=parse_listing(html),
            etag=headers.get("ETag"),
            last_modified=headers.get("Last-Modified"),
        )

    # ── Recherche par titre (detail view on-demand) ────────────────────────
    async def search(
        self,
        query: str,
        *,
        max_pages: int = 3,
        category: str | None = "1_2",
        user: str | None = None,
    ) -> list[FeedItem]:
        """Recherche Nyaa par mots-cles, paginee.

        Utilise pour hydrater les liens torrent a la demande quand
        l'utilisateur ouvre une fiche anime. Le RSS ne contient que 75
        entrees recentes ; cette recherche remonte l'historique complet
        pour ce titre.

        ``query`` est passe tel quel a ``?q=`` (Nyaa gere lui-meme la
        tokenisation). ``category 1_2`` = Anime - Anime Translated.
        ``user`` limite a un uploader (``Tsundere-Raws`` en priorite) :
        ``/user/<user>?q=...`` ne renvoie que ses torrents.
        """
        from urllib.parse import quote_plus

        if not query or not query.strip():
            return []
        q = query.strip()
        # Nyaa search URL : /?q=...&c=1_2&f=0  ou  /user/<user>?q=... pour cibler Tsundere-Raws
        if user:
            # page user HTML : https://nyaa.si/user/Tsundere-Raws?q=...&c=1_2
            # test: /user/Tsundere-Raws?q=Grand+Blue renvoie 45 rows Tsundere-only vs 75 global
            base = f"{NYAA_BASE}/user/{user}?q={quote_plus(q)}"
            if category:
                base += f"&c={category}"
        else:
            base = f"{NYAA_BASE}/?q={quote_plus(q)}"
            if category:
                base += f"&c={category}&f=0"
        collected: list[FeedItem] = []
        seen: set[str] = set()
        async with self._http() as client:
            for page in range(1, max_pages + 1):
                if page > 1:
                    await asyncio.sleep(self._delay)
                url = _page_url(base, page)
                html, _ = await self._get(client, url, None, None)
                if html is None:
                    break
                items = parse_listing(html, base_url=NYAA_BASE)
                if not items:
                    break
                fresh = [i for i in items if i.info_hash not in seen]
                if not fresh:
                    break
                seen.update(i.info_hash for i in fresh)
                collected.extend(fresh)
                log.info("scrape.search p=%s n=%s tot=%s", page, len(fresh), len(collected))
                if len(fresh) < 10:
                    # petite page = fin probable, mais on continue une page pour etre sur
                    pass
        return collected

    # ── Rattrapage complet ─────────────────────────────────────────────────
    async def fetch_all(
        self,
        url: str,
        *,
        max_pages: int | None = None,
        known_hashes: frozenset[str] | None = None,
    ) -> FeedFetchResult:
        """Parcourt les pages jusqu'à une borne d'arrêt.

        Quatre conditions d'arrêt, dans cet ordre :

        1. page vide — fin réelle du catalogue ;
        2. page dont **aucun** ``info_hash`` n'est nouveau — on a rejoint ce
           qui est déjà en base, inutile de continuer à remonter ;
        3. page refusée par le site — voir plus bas ;
        4. plafond de pages — garde-fou contre une boucle infinie si le site
           venait à servir indéfiniment la même page.

        Un refus en cours de route n'annule pas la moisson
        --------------------------------------------------
        Nyaa cesse de paginer au-delà d'une centaine de pages : la suivante
        répond 403. L'erreur remontait alors jusqu'à l'appelant, qui la
        traitait comme un flux injoignable — et **jetait les sept mille cinq
        cents publications déjà lues** à cause de la cent-unième page.

        Un refus après avoir collecté quelque chose est donc traité comme une
        fin de catalogue : on garde ce qu'on a. Un refus sur la **première**
        page, lui, reste une vraie panne et se propage — là, il n'y a rien à
        sauver, et le silence ferait passer une source cassée pour une source
        vide.
        """
        browse = to_browse_url(url)
        limit = max_pages or self._max_pages
        seen: set[str] = set(known_hashes or frozenset())
        collected: list[FeedItem] = []

        async with self._http() as client:
            for page in range(1, limit + 1):
                if page > 1:
                    await asyncio.sleep(self._delay)

                try:
                    html, _ = await self._get(client, _page_url(browse, page), None, None)
                except FeedFetchError:
                    if not collected:
                        raise
                    log.info("scrape.stopped_by_site", page=page, total=len(collected))
                    break
                if html is None:
                    break

                items = parse_listing(html)
                if not items:
                    break

                fresh = [i for i in items if i.info_hash not in seen]
                if not fresh:
                    log.info("scrape.caught_up", page=page, url=browse)
                    break

                seen.update(i.info_hash for i in fresh)
                collected.extend(fresh)
                log.info("scrape.page", page=page, new=len(fresh), total=len(collected))

        return FeedFetchResult(items=collected, etag=None, last_modified=None)

    # ── Transport ──────────────────────────────────────────────────────────
    def _http(self) -> httpx.AsyncClient:
        return httpx.AsyncClient(
            timeout=self._timeout,
            # Une redirection contournerait l'allowlist de domaines.
            follow_redirects=False,
            headers={"User-Agent": self._user_agent, "Accept": "text/html"},
        )

    async def _get(
        self,
        client: httpx.AsyncClient,
        url: str,
        etag: str | None,
        last_modified: str | None,
    ) -> tuple[str | None, httpx.Headers]:
        headers: dict[str, str] = {}
        if etag:
            headers["If-None-Match"] = etag
        if last_modified:
            headers["If-Modified-Since"] = last_modified

        try:
            response = await client.get(url, headers=headers)
        except httpx.TimeoutException as exc:
            raise FeedFetchError("Le site n'a pas répondu à temps.") from exc
        except httpx.HTTPError as exc:
            raise FeedFetchError("Le site est injoignable pour le moment.") from exc

        if response.status_code == 304:
            return None, response.headers
        if response.status_code == 429:
            raise FeedFetchError(
                "Le site limite temporairement nos requêtes. Nouvelle tentative plus tard.",
                retry_after=response.headers.get("Retry-After"),
            )
        if response.status_code >= 400:
            raise FeedFetchError(f"Le site a répondu par une erreur ({response.status_code}).")
        if len(response.content) > self._max_bytes:
            raise FeedFetchError("La réponse du site est anormalement volumineuse.")

        return response.text, response.headers
