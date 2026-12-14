"""Client de flux Nyaa : analyse XML et construction des magnets."""

from __future__ import annotations

import pytest

from anima.core.exceptions import FeedFetchError
from anima.integrations.nyaa import build_magnet, parse_feed


def test_analyse_du_flux_reel(nyaa_feed_xml: str) -> None:
    items = parse_feed(nyaa_feed_xml)
    assert len(items) == 75
    first = items[0]
    assert len(first.info_hash) == 40
    assert first.info_hash == first.info_hash.lower()
    assert first.magnet_uri.startswith("magnet:?xt=urn:btih:")
    assert first.size_bytes > 0
    assert first.seeders >= 0
    assert first.published_at is not None


def test_tous_les_info_hash_sont_uniques(nyaa_feed_xml: str) -> None:
    """L'unicité de ``info_hash`` est la clé d'idempotence de l'ingestion."""
    items = parse_feed(nyaa_feed_xml)
    assert len({i.info_hash for i in items}) == len(items)


def test_un_item_sans_info_hash_est_ignore() -> None:
    """Sans clé d'idempotence, mieux vaut ignorer qu'insérer un doublon futur."""
    xml = """<?xml version="1.0"?>
    <rss xmlns:nyaa="https://nyaa.si/xmlns/nyaa" version="2.0"><channel>
      <item><title>Sans hash</title></item>
      <item><title>Hash tronqué</title><nyaa:infoHash>abc</nyaa:infoHash></item>
    </channel></rss>"""
    assert parse_feed(xml) == []


def test_xml_invalide_leve_une_erreur_lisible() -> None:
    with pytest.raises(FeedFetchError, match="pas un flux RSS valide"):
        parse_feed("<<< ceci n'est pas du XML")


def test_le_magnet_embarque_des_trackers() -> None:
    """Le flux ne donne qu'un ``infoHash``.

    Sans trackers, un client dont le DHT est bloqué — réseau d'entreprise,
    certains opérateurs mobiles — ne trouverait aucun pair et le
    téléchargement ne démarrerait jamais.
    """
    magnet = build_magnet("A" * 40, "Mon Anime S01E01")
    assert magnet.startswith("magnet:?xt=urn:btih:" + "a" * 40)
    assert magnet.count("&tr=") >= 3
    assert "Mon%20Anime" in magnet


def test_les_drapeaux_de_confiance_sont_lus(nyaa_feed_xml: str) -> None:
    items = parse_feed(nyaa_feed_xml)
    assert all(isinstance(i.is_trusted, bool) for i in items)
    assert all(isinstance(i.is_remake, bool) for i in items)
