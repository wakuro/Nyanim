"""Vérifie la sélection des candidats sur PostgreSQL avant le classement final."""

from __future__ import annotations

import pytest
from sqlalchemy.ext.asyncio import AsyncSession

from anima.models.catalog import Anime, AnimeAlias
from anima.services.catalog_service import CatalogService
from anima.services.discovery_service import search


async def test_catalogue_rapide_privilegie_un_titre_exact_francais(session: AsyncSession) -> None:
    session.add(Anime(canonical_title="Nana 2", popularity_score=100))
    session.add(Anime(canonical_title="Version originale", title_fr="Nana"))
    await session.flush()
    cards = await CatalogService(session).search("nana", limit=1)
    assert [card.title_fr for card in cards] == ["Nana"]


async def test_catalogue_rapide_normalise_accents_et_ponctuation(session: AsyncSession) -> None:
    session.add(Anime(canonical_title="Pokémon : Horizons"))
    await session.flush()
    catalog = CatalogService(session)
    assert len(await catalog.search("pokemon-horizons")) == 1
    assert not await catalog.search("%_")


async def test_faute_sur_un_mot_accentue_du_titre(session: AsyncSession) -> None:
    anime = Anime(canonical_title="Les aventures de Pokémon Horizons")
    session.add(anime)
    await session.flush()
    hits = await search(session, "pokmeon", None)
    assert [hit.anime_id for hit in hits] == [anime.id]


async def test_le_titre_exact_survit_a_la_popularite(session: AsyncSession) -> None:
    session.add_all(Anime(canonical_title=f"Nana {i}", popularity_score=i + 1) for i in range(150))
    session.add(Anime(canonical_title="Nana"))
    await session.flush()
    hits = await search(session, "nana", None, limit=1)
    assert [hit.title for hit in hits] == ["Nana"]


@pytest.mark.parametrize("term", ["nnaa", "naurto", "shingkei"])
async def test_une_faute_resiste_aux_fragments_trop_courants(
    term: str, session: AsyncSession
) -> None:
    session.add_all(
        Anime(canonical_title=f"Nature Shin {i}", popularity_score=i + 1) for i in range(150)
    )
    anime = Anime(canonical_title="Nana Naruto Shingeki")
    session.add(anime)
    await session.flush()
    hits = await search(session, term, None, limit=1)
    assert [hit.anime_id for hit in hits] == [anime.id]


@pytest.mark.parametrize(
    "term",
    [
        "lattaque-des titans",
        "attackontitan",
        "shingeki no kyojin",
        "進撃の巨人",
        "l'oeuvre",
        "les geants",
        "aot",
        "shingkei",
        "shingki",
        "shingekki",
        "shingeki no kyogin",
    ],
)
async def test_recherche_reelle_par_variante_et_faute(term: str, session: AsyncSession) -> None:
    anime = Anime(
        canonical_title="Attack on Titan",
        title_fr="L’Attaque des Titans",
        title_english="The Attack Titan",
        title_romaji="Shingeki no Kyojin",
        title_native="進撃の巨人",
        extra={"alt_titles": ["L’Œuvre"]},
        search_text="Les Géants",
        aliases=[AnimeAlias(raw_title="A.O.T.", normalized_title="a o t")],
    )
    session.add_all([anime, Anime(canonical_title="Autre film")])
    await session.flush()
    hits = await search(session, term, None)
    assert [hit.anime_id for hit in hits] == [anime.id]
