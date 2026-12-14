"""Validation des URL fournies par les utilisateurs (garde-fou SSRF).

Pourquoi c'est indispensable ici
--------------------------------
Les paramètres avancés laissent l'utilisateur ajouter son propre flux RSS. Le
serveur va donc chercher une URL **choisie par un tiers** : c'est la
définition exacte d'une *Server-Side Request Forgery*. Sans contrôle, un flux
« personnel » pointant sur ``http://169.254.169.254/latest/meta-data/`` ferait
du backend un proxy vers les identifiants d'instance du fournisseur cloud, et
``http://localhost:6379`` exposerait Redis.

Deux règles se combinent :

1. **Allowlist de domaines** — seuls les hôtes explicitement autorisés sont
   joignables.
2. **Vérification des IP après résolution DNS** — l'allowlist seule ne suffit
   pas : un domaine autorisé peut résoudre vers une adresse privée (attaque
   par *DNS rebinding*).
"""

from __future__ import annotations

import ipaddress
import socket
from urllib.parse import urlparse

from anima.core.exceptions import UnsafeUrlError

ALLOWED_SCHEMES = frozenset({"https"})
MAX_URL_LENGTH = 2_048


def _is_public_ip(raw: str) -> bool:
    try:
        address = ipaddress.ip_address(raw)
    except ValueError:
        return False
    return not (
        address.is_private
        or address.is_loopback
        or address.is_link_local
        or address.is_multicast
        or address.is_reserved
        or address.is_unspecified
    )


def validate_feed_url(url: str, *, allowed_hosts: list[str]) -> str:
    """Valide une URL de flux, ou lève :class:`UnsafeUrlError`.

    Les messages sont volontairement rédigés pour un utilisateur non
    technique : ils apparaissent tels quels dans les paramètres avancés et
    dans le panel d'administration.
    """
    if len(url) > MAX_URL_LENGTH:
        raise UnsafeUrlError("Cette adresse est trop longue.")

    parsed = urlparse(url.strip())

    if parsed.scheme not in ALLOWED_SCHEMES:
        raise UnsafeUrlError("L'adresse doit commencer par « https:// » (connexion sécurisée).")
    if not parsed.hostname:
        raise UnsafeUrlError("Cette adresse ne contient pas de nom de site valide.")

    host = parsed.hostname.lower()
    if host not in {h.lower() for h in allowed_hosts}:
        autorises = ", ".join(sorted(allowed_hosts))
        raise UnsafeUrlError(
            f"Le site « {host} » n'est pas autorisé. Sites acceptés pour le moment : {autorises}."
        )

    if parsed.port is not None and parsed.port not in (443,):
        raise UnsafeUrlError("Seul le port sécurisé standard (443) est accepté.")

    # Résolution DNS : une adresse autorisée ne doit pas pointer vers le
    # réseau interne du serveur.
    try:
        infos = socket.getaddrinfo(host, parsed.port or 443, proto=socket.IPPROTO_TCP)
    except socket.gaierror as exc:
        raise UnsafeUrlError(
            f"Impossible de trouver le site « {host} ». Vérifiez l'adresse."
        ) from exc

    for info in infos:
        ip = str(info[4][0])
        if not _is_public_ip(ip):
            raise UnsafeUrlError(
                "Cette adresse pointe vers un réseau interne et ne peut pas être utilisée."
            )

    return parsed.geturl()
