"""Collecte paginée : ce qu'elle débloque, et ce qu'elle ne casse pas.

Le RSS de Nyaa plafonne à 75 entrées et ignore le numéro de page. Ces tests
vérifient que la lecture des pages de listing lève ce plafond **sans rien
changer en aval** : même dataclass, mêmes valeurs, et un aller-retour en
format RSS strictement réversible.
"""

from __future__ import annotations

import httpx
import pytest
import respx

from anima.integrations.feed_client import FeedClient, PaginatedFeedClient
from anima.integrations.nyaa import FeedItem, parse_feed
from anima.integrations.nyaa_scrape import (
    NyaaScrapeClient,
    parse_listing,
    to_browse_url,
    to_rss_xml,
)

BASE = "https://nyaa.si/user/Tsundere-Raws"


# ── Analyse d'une page réelle ──────────────────────────────────────────────
def test_la_page_reelle_donne_des_items_complets(nyaa_listing_html: str) -> None:
    items = parse_listing(nyaa_listing_html)

    assert len(items) == 12
    assert all(len(i.info_hash) == 40 for i in items)
    assert all(i.info_hash == i.info_hash.lower() for i in items)
    assert all(i.magnet_uri.startswith("magnet:?xt=urn:btih:") for i in items)
    assert all(i.title for i in items)
    assert all(i.published_at is not None for i in items)

    first = items[0]
    assert first.external_id == "2154076"
    assert first.seeders == 85
    assert first.leechers == 5
    assert first.completed == 324
    assert first.size_bytes == int(842.9 * 1024**2)
    assert first.torrent_url == "https://nyaa.si/download/2154076.torrent"
    assert first.category == "Anime - Non-English-translated"


def test_les_hashes_d_une_page_sont_tous_distincts(nyaa_listing_html: str) -> None:
    items = parse_listing(nyaa_listing_html)
    assert len({i.info_hash for i in items}) == len(items)


def test_une_ligne_sans_magnet_est_ignoree() -> None:
    """L'en-tête du tableau est un ``<tr>`` comme un autre — il ne doit pas
    produire de release fantôme."""
    html = "<table><tr><th>Nom</th><th>Taille</th></tr></table>"
    assert parse_listing(html) == []


# ── Le titre, pas l'ancre « commentaires » ────────────────────────────────
def test_le_lien_commentaires_ne_vole_pas_le_titre() -> None:
    """Certaines lignes portent une ancre ``/view/123#comments``.

    Prendre le premier lien ``/view/`` venu donnerait un titre vide et une
    release inexploitable.
    """
    html = """
    <table><tr class="default">
      <td><a href="/?c=1_3" title="Anime - Non-English-translated"></a></td>
      <td><a href="/view/42#comments" class="comments">3</a>
          <a href="/view/42" title="Vrai Titre S01E01">Vrai Titre S01E01</a></td>
      <td><a href="/download/42.torrent"></a>
          <a href="magnet:?xt=urn:btih:%s"></a></td>
      <td>100.0 MiB</td>
      <td data-timestamp="1788113127">2026-08-30 18:05</td>
      <td>9</td><td>1</td><td>5</td>
    </tr></table>
    """ % ("a" * 40)
    items = parse_listing(html)
    assert len(items) == 1
    assert items[0].title == "Vrai Titre S01E01"
    assert items[0].external_id == "42"


# ── Le point clé : rien ne change en aval ─────────────────────────────────
def test_l_aller_retour_en_rss_est_sans_perte(nyaa_listing_html: str) -> None:
    """La collecte paginée et le flux RSS sont interchangeables.

    C'est la garantie qui permet d'ajouter ce mode sans toucher au pipeline :
    ce qui entre en base est exactement ce qu'un flux RSS aurait produit.
    """
    scraped = parse_listing(nyaa_listing_html)
    round_tripped = parse_feed(to_rss_xml(scraped))

    assert len(round_tripped) == len(scraped)
    for source, rebuilt in zip(scraped, round_tripped, strict=True):
        assert source.title == rebuilt.title
        assert source.info_hash == rebuilt.info_hash
        assert source.size_bytes == rebuilt.size_bytes
        assert source.seeders == rebuilt.seeders
        assert source.leechers == rebuilt.leechers
        assert source.completed == rebuilt.completed
        assert source.category == rebuilt.category
        assert source.published_at == rebuilt.published_at
        assert source.external_id == rebuilt.external_id
        assert source.is_trusted == rebuilt.is_trusted
        assert source.is_remake == rebuilt.is_remake


def test_le_client_respecte_les_contrats(nyaa_listing_html: str) -> None:
    """Interchangeabilité vérifiée à l'exécution, en plus du typage."""
    _ = nyaa_listing_html
    client = NyaaScrapeClient()
    assert isinstance(client, FeedClient)
    assert isinstance(client, PaginatedFeedClient)


# ── Dérivation d'URL ───────────────────────────────────────────────────────
@pytest.mark.parametrize(
    ("source", "expected"),
    [
        ("https://nyaa.si/?page=rss&u=Tsundere-Raws", "https://nyaa.si/user/Tsundere-Raws"),
        ("https://nyaa.si/user/Tsundere-Raws", "https://nyaa.si/user/Tsundere-Raws"),
        ("https://nyaa.si/?page=rss&q=one+piece", "https://nyaa.si/?q=one+piece"),
    ],
)
def test_l_adresse_rss_se_traduit_en_listing(source: str, expected: str) -> None:
    """Basculer un flux en « catalogue complet » ne doit rien exiger de saisi.

    L'administrateur a déjà entré une adresse ; lui en redemander une seconde
    serait une source d'erreur gratuite.
    """
    assert to_browse_url(source) == expected


# ── Pagination ─────────────────────────────────────────────────────────────
def _page(hashes: list[str]) -> str:
    rows = "".join(
        f"""<tr class="default">
          <td><a href="/?c=1_3" title="Anime"></a></td>
          <td><a href="/view/{i}" title="Oeuvre S01E{i:02d}">Oeuvre S01E{i:02d}</a></td>
          <td><a href="magnet:?xt=urn:btih:{h}"></a></td>
          <td>100.0 MiB</td><td data-timestamp="1788113127">x</td>
          <td>9</td><td>1</td><td>5</td>
        </tr>"""
        for i, h in enumerate(hashes, start=1)
    )
    return f"<table>{rows}</table>"


@respx.mock
@pytest.mark.asyncio
async def test_la_pagination_accumule_les_pages() -> None:
    """Le RSS rendrait 75 entrées ; ici on en agrège trois pages."""
    pages = {1: _page(["a" * 40, "b" * 40]), 2: _page(["c" * 40]), 3: _page([])}
    respx.get(url__startswith="https://nyaa.si/user/").mock(
        side_effect=lambda request: httpx.Response(
            200, text=pages[int(dict(request.url.params).get("p", 1))]
        )
    )

    result = await NyaaScrapeClient(request_delay_seconds=0).fetch_all(BASE)
    assert [i.info_hash for i in result.items] == ["a" * 40, "b" * 40, "c" * 40]


@respx.mock
@pytest.mark.asyncio
async def test_la_collecte_s_arrete_des_qu_elle_rejoint_le_connu() -> None:
    """Un second rattrapage doit coûter une requête, pas quarante.

    Sans cette borne, chaque passage relirait tout le catalogue — quarante
    requêtes pour, le plus souvent, zéro nouveauté.
    """
    route = respx.get(url__startswith="https://nyaa.si/user/").mock(
        return_value=httpx.Response(200, text=_page(["a" * 40, "b" * 40]))
    )

    result = await NyaaScrapeClient(request_delay_seconds=0).fetch_all(
        BASE, known_hashes=frozenset({"a" * 40, "b" * 40})
    )

    assert result.items == []
    assert route.call_count == 1


@respx.mock
@pytest.mark.asyncio
async def test_le_plafond_de_pages_borne_la_collecte() -> None:
    """Garde-fou : un site qui servirait indéfiniment des pages nouvelles ne
    doit pas provoquer une boucle sans fin."""
    counter = {"n": 0}

    def _unique(request: httpx.Request) -> httpx.Response:
        counter["n"] += 1
        return httpx.Response(200, text=_page([f"{counter['n']:040x}"]))

    respx.get(url__startswith="https://nyaa.si/user/").mock(side_effect=_unique)

    result = await NyaaScrapeClient(request_delay_seconds=0).fetch_all(BASE, max_pages=3)
    assert len(result.items) == 3


@respx.mock
@pytest.mark.asyncio
async def test_fetch_rend_la_premiere_page_comme_le_rss() -> None:
    """``fetch()`` reste interchangeable avec le lecteur RSS."""
    respx.get(url__startswith="https://nyaa.si/user/").mock(
        return_value=httpx.Response(200, text=_page(["d" * 40]))
    )
    result = await NyaaScrapeClient(request_delay_seconds=0).fetch(
        "https://nyaa.si/?page=rss&u=Tsundere-Raws"
    )
    assert isinstance(result.items[0], FeedItem)
    assert result.items[0].info_hash == "d" * 40
