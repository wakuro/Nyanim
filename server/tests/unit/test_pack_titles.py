from __future__ import annotations

import pytest

from anima.ingestion.parser import default_parser


@pytest.mark.parametrize(
    ("marker", "season", "first", "last"),
    [
        ("S02", 2, 1, None),
        ("Saison 2 [Intégrale]", 2, 1, None),
        ("(Season 2) [Batch]", 2, 1, None),
        ("S02E03-E05", 2, 3, 5),
        ("S02E03-S02E05", 2, 3, 5),
        ("S02E03-05", 2, 3, 5),
        ("S02 (03-05)", 2, 3, 5),
        ("S02 03-05", 2, 3, 5),
        ("S02 MULTi 1080p AAC2.0 H.264-Groupe (VF)", 2, 1, None),
        ("S02 MULTi 1080p AC-3 (VF, Les Dunes (2006))", 2, 1, None),
        ("S02 [Episodes 03-05]", 2, 3, 5),
        ("03-05 [Batch]", None, 3, 5),
        ("Season 2 - 03 ~ 05", 2, 3, 5),
        ("(03–05) [Batch]", None, 3, 5),
        ("- 03-05", None, 3, 5),
        ("EP13-EP15", None, 13, 15),
    ],
)
def test_pack_identifies_work_and_bounds(
    marker: str, season: int | None, first: int, last: int | None
) -> None:
    parsed = default_parser.parse(f"[Groupe] Les Dunes {marker} MULTi 1080p")
    assert not parsed.is_movie
    assert parsed.work_title == "Les Dunes"
    assert parsed.season_number == season
    assert parsed.effective_episode == first
    assert "batch" in parsed.flags
    assert parsed.pack is not None
    assert (parsed.pack.first, parsed.pack.last) == (first, last)
    assert parsed.absolute_number == (first if marker.startswith("EP") else None)


@pytest.mark.parametrize(
    "marker",
    [
        "S02E03",
        "S02E03v2",
        "S02E03 (Batch)",
        "S02 - 03",
        "S02.E03",
        "S02 03",
        "S02.03.1080p",
        "S02E02 (01-12)",
        "S02E02 - 03-05",
        "- 03 (Season 2)",
        "S02 Episode 03",
        "Season 2 - 03",
        "S02 Part 1",
        "S02 Cour 2",
        "S02 OVA",
        "S02 Trailer",
        "S02E05-E03",
        "S02E01-S03E05",
        "S01 + S02",
        "S01-02",
        "S02 [PV]",
        "S02 NCOP - 01-03",
        "OVA (01-03)",
        "S02 Trailer (01-03)",
        "S02E03-05 + E07",
        "S02E03-05 + 07",
        "S02 [Part 2] (01-03)",
        "S02E01-E03-E05",
        "S02 [Sample]",
        "S02 (2026-03-05)",
        "S02 OST",
        "S00",
        "(2020-2022)",
        "- 03 [2026-12-11]",
        "(2024) [Batch]",
        "Batch",
        "REPACK",
    ],
)
def test_single_or_ambiguous_titles_never_cover_a_season(marker: str) -> None:
    assert default_parser.parse(f"Les Dunes {marker} VOSTFR 1080p").pack is None
