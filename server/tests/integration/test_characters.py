"""Personnages et acteurs vocaux, contre un vrai Postgres.

Ce que ces tests prouvent
--------------------------
Que le rapprochement peuple bien les deux tables à l'ingestion, dans l'ordre
renvoyé par TMDB (rôles principaux en tête), et que l'idempotence tient : un
re-scrape de la même œuvre ne duplique ni personnages ni interprètes, même
quand le rôle ou la liste des voix change entre deux passages.
"""

from __future__ import annotations

from typing import Any

import pytest
from sqlalchemy import func, select
from sqlalchemy.orm import selectinload

from anima.ingestion.matcher import AnimeMatcher
from anima.ingestion.parser import default_parser
from anima.integrations.tmdb import TmdbCharacter, TmdbMedia, TmdbVoiceActor
from anima.models.catalog import Character, CharacterVoiceActor
from anima.models.user import UserPreferences
from anima.services.catalog_service import CatalogService

pytestmark = pytest.mark.asyncio


class _StubTmdb:
    def __init__(self, by_term: dict[str, TmdbMedia]) -> None:
        self._by_term = by_term

    async def get_by_id(self, tmdb_id: int, *, media_type: str = "tv") -> TmdbMedia | None:
        return None

    async def search(self, term: str, *, per_page: int = 5) -> list[TmdbMedia]:
        media = self._by_term.get(term)
        return [media] if media else []

    async def search_movies(self, term: str, *, per_page: int = 5) -> list[TmdbMedia]:
        return []


def _media(tmdb_id: int, title: str, characters: list[TmdbCharacter]) -> TmdbMedia:
    return TmdbMedia(
        tmdb_id=tmdb_id,
        media_type="tv",
        mal_id=None,
        title_romaji=title,
        title_english=title,
        title_native=None,
        format="TV",
        status="FINISHED",
        characters=characters,
    )


def _makima() -> TmdbCharacter:
    return TmdbCharacter(
        tmdb_character_id=137080,
        name="Makima",
        image_url="https://example.test/makima.png",
        role="MAIN",
        voice_actors=[
            TmdbVoiceActor(tmdb_person_id=1, name="Tomori Kusunoki", language="Japanese")
        ],
    )


def _power() -> TmdbCharacter:
    return TmdbCharacter(
        tmdb_character_id=137079,
        name="Power",
        role="MAIN",
        voice_actors=[TmdbVoiceActor(tmdb_person_id=2, name="Fairouz Ai")],
    )


# ── L'ingestion peuple les deux tables, dans l'ordre TMDB ──────────────
async def test_l_ingestion_enregistre_personnages_et_voix(session: Any, settings: Any) -> None:
    media = _media(127230, "Chainsaw Man", [_makima(), _power()])
    matcher = AnimeMatcher(
        session,
        settings,
        _StubTmdb({"Chainsaw Man": media}),  # type: ignore[arg-type]
    )

    result = await matcher.match(
        default_parser.parse("Chainsaw Man S01E01 MULTi 1080p WEB-DL AAC2.0 x264-Tsundere-Raws")
    )
    await session.commit()
    assert result.anime_id is not None

    characters = (
        (
            await session.execute(
                select(Character)
                .options(selectinload(Character.voice_actors))
                .where(Character.anime_id == result.anime_id)
                .order_by(Character.sort_order)
            )
        )
        .scalars()
        .all()
    )

    assert [c.name for c in characters] == ["Makima", "Power"], "ordre TMDB préservé"
    assert characters[0].role == "MAIN"
    assert [va.name for va in characters[0].voice_actors] == ["Tomori Kusunoki"]
    assert characters[0].voice_actors[0].language == "Japanese"


# ── Idempotence : un re-scrape ne duplique rien ────────────────────────────
async def test_un_second_scrape_ne_duplique_ni_personnage_ni_voix(
    session: Any, settings: Any
) -> None:
    media = _media(127230, "Chainsaw Man", [_makima()])
    stub = _StubTmdb({"Chainsaw Man": media})
    matcher = AnimeMatcher(session, settings, stub)  # type: ignore[arg-type]
    raw_title = "Chainsaw Man S01E01 MULTi 1080p WEB-DL AAC2.0 x264-Tsundere-Raws"

    result = await matcher.match(default_parser.parse(raw_title))
    await session.commit()
    assert result.anime_id is not None

    # Deuxième occurrence, avec une voix supplémentaire (un remplacement de
    # comédien, cas réel — Aki Hayakawa dans Chainsaw Man en a deux).
    second_makima = TmdbCharacter(
        tmdb_character_id=137080,
        name="Makima",
        role="MAIN",
        voice_actors=[
            TmdbVoiceActor(tmdb_person_id=1, name="Tomori Kusunoki"),
            TmdbVoiceActor(tmdb_person_id=3, name="Une autre voix"),
        ],
    )
    await matcher._register_characters(result.anime_id, [second_makima])
    await session.commit()

    total_characters = await session.scalar(
        select(func.count()).select_from(Character).where(Character.anime_id == result.anime_id)
    )
    assert total_characters == 1, "toujours un seul Makima, pas un doublon"

    voice_actors = (
        (
            await session.execute(
                select(CharacterVoiceActor)
                .join(Character)
                .where(Character.anime_id == result.anime_id)
            )
        )
        .scalars()
        .all()
    )
    assert {va.name for va in voice_actors} == {"Tomori Kusunoki", "Une autre voix"}


# ── La fiche anime expose les personnages ──────────────────────────────────
async def test_la_fiche_anime_expose_les_personnages(session: Any, settings: Any) -> None:
    media = _media(127230, "Chainsaw Man", [_makima(), _power()])
    matcher = AnimeMatcher(
        session,
        settings,
        _StubTmdb({"Chainsaw Man": media}),  # type: ignore[arg-type]
    )
    result = await matcher.match(
        default_parser.parse("Chainsaw Man S01E01 MULTi 1080p WEB-DL AAC2.0 x264-Tsundere-Raws")
    )
    await session.commit()
    assert result.anime_id is not None

    prefs = UserPreferences(
        preferred_langs=["vostfr"],
        preferred_resolutions=["1080p"],
        preferred_codecs=["h264"],
        min_seeders=0,
        data_saver=False,
        prefer_multi_audio=True,
    )
    detail = await CatalogService(session).get_anime(result.anime_id, prefs=prefs, user_id=None)

    assert len(detail.characters) == 2
    assert detail.characters[0].name == "Makima"
    assert detail.characters[0].voice_actors[0].name == "Tomori Kusunoki"


# ── Une œuvre sans personnages renvoyés par TMDB ne casse rien ─────────
async def test_une_oeuvre_sans_personnages_ne_pose_pas_probleme(
    session: Any, settings: Any
) -> None:
    media = _media(999, "Œuvre Sans Fiche Personnages", [])
    matcher = AnimeMatcher(
        session,
        settings,
        _StubTmdb({"Oeuvre Sans Fiche Personnages": media}),  # type: ignore[arg-type]
    )
    result = await matcher.match(
        default_parser.parse(
            "Oeuvre Sans Fiche Personnages S01E01 MULTi 1080p WEB-DL AAC2.0 x264-Tsundere-Raws"
        )
    )
    await session.commit()

    assert result.anime_id is not None
    total = await session.scalar(
        select(func.count()).select_from(Character).where(Character.anime_id == result.anime_id)
    )
    assert total == 0
