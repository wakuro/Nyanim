"""Le rattrapage doit rattraper.

Deux défauts l'en empêchaient, et ils se cumulaient. Le premier refusait
d'ouvrir : un flux réglé en RSS était rejeté, alors que l'adresse de listing
se déduit de l'adresse RSS et désigne la même source. Le second refusait
d'avancer : l'arrêt anticipé, prévu pour ne pas re-parcourir un catalogue
déjà remonté, se déclenchait dès la page 1 — la seule que le RSS avait
remplie — sur une base qui n'avait jamais été remontée.

Résultat mesuré en production : trois nuits, trois refus, zéro élément vu.
"""

from __future__ import annotations

import uuid
from typing import Any

import pytest

from anima.db.types import FeedKind, FeedScope, FeedStatus
from anima.ingestion.pipeline import IngestionPipeline
from anima.integrations.nyaa import FeedFetchResult
from anima.models.ingestion import FeedSource


class _CollecteurSonde:
    """Un client paginé qui note ce qu'on lui demande."""

    def __init__(self) -> None:
        self.known_hashes: frozenset[str] | None = frozenset({"sentinelle"})
        self.appels = 0

    async def fetch(self, *args: Any, **kwargs: Any) -> FeedFetchResult:
        raise AssertionError("le rattrapage ne passe pas par fetch()")

    async def fetch_all(
        self,
        url: str,
        *,
        max_pages: int | None = None,
        known_hashes: frozenset[str] | None = None,
    ) -> FeedFetchResult:
        self.appels += 1
        self.known_hashes = known_hashes
        return FeedFetchResult(items=[], etag=None, last_modified=None)


class _SessionSonde:
    """Le strict nécessaire : le rattrapage ne lit que les empreintes déjà
    connues, et n'écrit que le compte rendu du passage."""

    async def execute(self, stmt: Any) -> Any:
        class Resultat:
            def scalars(self) -> Any:
                return ["sentinelle"]

        return Resultat()

    async def flush(self) -> None:
        return None

    def add(self, obj: Any) -> None:
        return None


def _feed(kind: FeedKind) -> FeedSource:
    return FeedSource(
        id=uuid.uuid4(),
        name="Tsundere-Raws (Nyaa)",
        url="https://nyaa.si/?page=rss&u=Tsundere-Raws",
        kind=kind,
        scope=FeedScope.GLOBAL,
        enabled=True,
    )


@pytest.mark.asyncio
async def test_un_flux_rss_nyaa_est_quand_meme_remonte(settings: Any) -> None:
    """Le mode de collecte est un détail de transport, pas de source."""
    sonde = _CollecteurSonde()
    pipeline = IngestionPipeline(_SessionSonde(), settings, client=sonde)  # type: ignore[arg-type]

    rapport = await pipeline.run_backfill(_feed(FeedKind.NYAA_RSS), max_pages=40)

    assert rapport.status is not FeedStatus.REJECTED
    assert sonde.appels == 1


@pytest.mark.asyncio
async def test_la_cartographie_profonde_ignore_ce_qu_elle_connait(
    settings: Any,
) -> None:
    """Sinon elle s'arrête à la première page, qui est toujours connue."""
    sonde = _CollecteurSonde()
    pipeline = IngestionPipeline(_SessionSonde(), settings, client=sonde)  # type: ignore[arg-type]

    await pipeline.run_backfill(_feed(FeedKind.NYAA_SCRAPE), max_pages=40, deep=True)

    assert sonde.known_hashes is None


@pytest.mark.asyncio
async def test_un_rattrapage_ordinaire_garde_son_arret_anticipe(
    settings: Any,
) -> None:
    """Une fois le catalogue remonté, re-parcourir quarante pages est inutile."""
    sonde = _CollecteurSonde()
    pipeline = IngestionPipeline(_SessionSonde(), settings, client=sonde)  # type: ignore[arg-type]

    await pipeline.run_backfill(_feed(FeedKind.NYAA_SCRAPE), max_pages=40)

    assert sonde.known_hashes is not None
