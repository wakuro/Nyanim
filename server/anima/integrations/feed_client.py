"""Contrat commun à toutes les sources de releases.

Pourquoi un ``Protocol`` plutôt qu'une classe de base
-----------------------------------------------------
Le pipeline d'ingestion n'a aucune raison de savoir *comment* les items ont
été obtenus. Qu'ils viennent d'un flux RSS ou de la lecture des pages de
listing, tant qu'ils sortent sous forme de :class:`FeedItem`, tout l'aval —
parsing du titre, rapprochement vers une œuvre, dédoublonnage sur
``info_hash`` — fonctionne à l'identique.

Déclarer ce contrat explicitement le fait vérifier par mypy : si une source
s'écarte de la signature, l'erreur tombe au typage, pas en production au
milieu d'une collecte de trois mille éléments.

C'est aussi ce qui permet d'ajouter le collecteur paginé sans toucher une
seule ligne de :mod:`anima.ingestion.pipeline`.
"""

from __future__ import annotations

from typing import Protocol, runtime_checkable

from anima.integrations.nyaa import FeedFetchResult


@runtime_checkable
class FeedClient(Protocol):
    """Toute source capable de rendre des releases normalisées."""

    async def fetch(
        self,
        url: str,
        *,
        etag: str | None = None,
        last_modified: str | None = None,
    ) -> FeedFetchResult:
        """Retourne les releases les plus récentes de la source."""
        ...


@runtime_checkable
class PaginatedFeedClient(FeedClient, Protocol):
    """Source capable de remonter au-delà de la première page.

    Le RSS de Nyaa n'en fait pas partie : il plafonne à 75 entrées et ignore
    silencieusement le paramètre de page. Voir
    :mod:`anima.integrations.nyaa_scrape`.
    """

    async def fetch_all(
        self,
        url: str,
        *,
        max_pages: int | None = None,
        known_hashes: frozenset[str] | None = None,
    ) -> FeedFetchResult:
        """Parcourt les pages jusqu'à épuisement ou jusqu'à une borne d'arrêt."""
        ...
