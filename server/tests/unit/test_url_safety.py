"""Garde-fous SSRF sur les flux fournis par les utilisateurs.

Les paramètres avancés laissent chacun ajouter son propre flux : le serveur
va donc chercher une URL choisie par un tiers. Sans ces contrôles, un flux
« personnel » pointant sur les métadonnées d'instance du fournisseur cloud
transformerait le backend en proxy vers ses propres identifiants.
"""

from __future__ import annotations

import pytest

from anima.core.exceptions import UnsafeUrlError
from anima.integrations.url_safety import validate_feed_url

HOSTS = ["nyaa.si", "www.nyaa.si"]


def test_une_url_autorisee_passe() -> None:
    url = validate_feed_url("https://nyaa.si/?page=rss&u=Tsundere-Raws", allowed_hosts=HOSTS)
    assert url.startswith("https://nyaa.si/")


@pytest.mark.parametrize(
    "url",
    [
        "http://nyaa.si/?page=rss",  # non chiffré
        "file:///etc/passwd",  # schéma local
        "gopher://nyaa.si/",  # schéma exotique
    ],
)
def test_schemas_refuses(url: str) -> None:
    with pytest.raises(UnsafeUrlError):
        validate_feed_url(url, allowed_hosts=HOSTS)


@pytest.mark.parametrize(
    "url",
    [
        "https://evil.example.com/rss",
        "https://169.254.169.254/latest/meta-data/",  # métadonnées cloud
        "https://localhost:6379/",  # Redis interne
        "https://127.0.0.1/",
        "https://10.0.0.5/rss",
    ],
)
def test_hotes_hors_allowlist_refuses(url: str) -> None:
    with pytest.raises(UnsafeUrlError):
        validate_feed_url(url, allowed_hosts=HOSTS)


def test_port_non_standard_refuse() -> None:
    with pytest.raises(UnsafeUrlError, match="port"):
        validate_feed_url("https://nyaa.si:8080/rss", allowed_hosts=HOSTS)


def test_url_trop_longue_refusee() -> None:
    with pytest.raises(UnsafeUrlError, match="trop longue"):
        validate_feed_url("https://nyaa.si/" + "a" * 3_000, allowed_hosts=HOSTS)


def test_le_message_nomme_les_sites_acceptes() -> None:
    """Le texte est affiché tel quel à un utilisateur non technique."""
    with pytest.raises(UnsafeUrlError) as exc:
        validate_feed_url("https://exemple.invalid/rss", allowed_hosts=HOSTS)
    message = str(exc.value)
    assert "n'est pas autorisé" in message
    assert "nyaa.si" in message
