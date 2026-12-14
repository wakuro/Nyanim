"""Importer ce qu'on ouvre, et rien de plus.

La recherche peut désormais rendre des œuvres que le catalogue ne contient
pas. Reste à décider quand les faire entrer en base : à la recherche, on
importerait vingt fiches par frappe, dont dix-neuf que personne n'ouvrira. À
l'ouverture, on n'importe que ce qui a été choisi — et ce choix est le
meilleur signal qu'on puisse recevoir.

Le compartiment TMDB voyage avec l'identifiant tout du long. ``/tv/1234`` et
``/movie/1234`` désignent deux œuvres sans rapport : le perdre en route
revient à importer une série au hasard quand on demandait un film.
"""

from __future__ import annotations

import uuid
from typing import Any

import pytest

from anima.services import discovery_service


class MatcherSonde:
    """Retient ce que le service lui demande d'importer."""

    def __init__(self) -> None:
        self.recu: dict[str, Any] = {}
        self.anime_id = uuid.uuid4()

    async def import_by_tmdb_id(
        self, tmdb_id: int, *, parsed: Any, media_type: str = "tv"
    ) -> uuid.UUID:
        self.recu = {"tmdb_id": tmdb_id, "media_type": media_type, "parsed": parsed}
        return self.anime_id


class TmdbSonde:
    def __init__(self, media: Any) -> None:
        self.media = media
        self.recu: dict[str, Any] = {}

    async def get_by_id(self, tmdb_id: int, *, media_type: str = "tv") -> Any:
        self.recu = {"tmdb_id": tmdb_id, "media_type": media_type}
        return self.media


class SessionSonde:
    def __init__(self) -> None:
        self.commits = 0

    async def commit(self) -> None:
        self.commits += 1


class ArqSonde:
    def __init__(self, *, casse: bool = False) -> None:
        self.jobs: list[tuple[str, Any]] = []
        self._casse = casse

    async def enqueue_job(self, name: str, *args: Any) -> None:
        if self._casse:
            raise RuntimeError("file indisponible")
        self.jobs.append((name, args[0] if args else None))


class MediaFactice:
    title_english = "Mobile Suit Gundam Hathaway"
    title_romaji = "Kidou Senshi Gundam Senkou no Hathaway"


@pytest.fixture
def sondes(monkeypatch: pytest.MonkeyPatch) -> tuple[MatcherSonde, TmdbSonde]:
    matcher = MatcherSonde()
    monkeypatch.setattr(
        discovery_service, "AnimeMatcher", lambda *args, **kwargs: matcher
    )
    return matcher, TmdbSonde(MediaFactice())


@pytest.mark.asyncio
async def test_le_compartiment_tmdb_traverse_tout_l_import(
    sondes: tuple[MatcherSonde, TmdbSonde],
) -> None:
    matcher, tmdb = sondes
    session = SessionSonde()

    await discovery_service.import_from_tmdb(
        session,  # type: ignore[arg-type]
        object(),  # type: ignore[arg-type]
        tmdb,  # type: ignore[arg-type]
        685274,
        media_type="movie",
    )

    # Perdu à l'un ou l'autre de ces deux points, c'est la série qui porte ce
    # numéro qui entrait au catalogue.
    assert tmdb.recu == {"tmdb_id": 685274, "media_type": "movie"}
    assert matcher.recu["media_type"] == "movie"


@pytest.mark.asyncio
async def test_l_import_enfile_la_completion(
    sondes: tuple[MatcherSonde, TmdbSonde],
) -> None:
    matcher, tmdb = sondes
    arq = ArqSonde()

    anime_id = await discovery_service.import_from_tmdb(
        SessionSonde(),  # type: ignore[arg-type]
        object(),  # type: ignore[arg-type]
        tmdb,  # type: ignore[arg-type]
        685274,
        arq=arq,
    )

    # La fiche TMDB est écrite tout de suite ; épisodes et liens suivent au
    # worker, faute de quoi le clic tiendrait des dizaines de secondes.
    assert arq.jobs == [("hydrate_anime", anime_id)]
    assert anime_id == matcher.anime_id


@pytest.mark.asyncio
async def test_une_file_en_panne_ne_perd_pas_l_import(
    sondes: tuple[MatcherSonde, TmdbSonde],
) -> None:
    _, tmdb = sondes

    anime_id = await discovery_service.import_from_tmdb(
        SessionSonde(),  # type: ignore[arg-type]
        object(),  # type: ignore[arg-type]
        tmdb,  # type: ignore[arg-type]
        685274,
        arq=ArqSonde(casse=True),
    )

    # La fiche existe : elle se complétera à sa première ouverture. Échouer
    # ici priverait l'utilisateur d'une œuvre pour une raison qui ne le
    # concerne pas.
    assert anime_id is not None


@pytest.mark.asyncio
async def test_un_identifiant_inconnu_est_signale() -> None:
    tmdb = TmdbSonde(None)

    with pytest.raises(LookupError):
        await discovery_service.import_from_tmdb(
            SessionSonde(),  # type: ignore[arg-type]
            object(),  # type: ignore[arg-type]
            tmdb,  # type: ignore[arg-type]
            1,
        )
