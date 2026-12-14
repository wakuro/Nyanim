"""Portée explicite d'un torrent, commune au flux et aux anciens titres du catalogue."""

from __future__ import annotations

import re
from dataclasses import dataclass


@dataclass(frozen=True, slots=True)
class EpisodePack:
    season: int | None
    first: int
    last: int | None  # None : saison complète
    absolute: bool = False

    def covers(
        self,
        season: int,
        number: int,
        absolute_number: int | None,
        *,
        first_local: int,
        offset: int | None,
    ) -> bool:
        """L'appelant limite déjà les candidats à la saison d'ancrage en base."""
        if season <= 0 or number <= 0 or self.season not in (None, season):
            return False
        # « - 14-15 » peut avoir été converti en S02E02 à l'ingestion.
        converted = self.season is None and offset and first_local + offset == self.first
        target = absolute_number if self.absolute or converted else number
        if target is None and (offset is not None or season == 1):
            target = (offset or 0) + number
        return (
            target is not None
            and self.first <= target
            and (self.last is None or target <= self.last)
        )


_SEASON = re.compile(r"\b(?:s|season\s+|saison\s+)(\d{1,2})(?=\b|e\d)", re.I)
_RANGE = re.compile(
    r"(?:\bS\d{1,2}(?:E|\s+)|\b(?P<prefix>EP?)|\bepisodes?\s+|\s[-–—]\s+|[\[(]\s*|"
    r"(?P<bare>\s+)(?=\d{1,5}\s*[-–—~]\s*\d{1,5}\s+[\[(]?batch\b))"
    r"(?P<first>\d{1,5})(?:v\d+)?\s*[-–—~]\s*"
    r"(?:S(?P<end_season>\d{1,2})E|EP?)?(?P<last>\d{1,5})(?:v\d+)?\b"
    r"(?!\s*[-–—~]\s*\d)",
    re.I,
)
_EXTRA = re.compile(
    r"\b(?:part|cour|vol(?:ume)?|disc|ova|oav|specials?|movie|film|extras?|sample|"
    r"trailer|teaser|preview|pv|ost|ncop|nced|op|ed|sp)\d*\b",
    re.I,
)
# Un numéro isolé, une partie de saison ou un bonus ne promet pas la saison.
_PARTIAL = re.compile(
    r"\b(?:ep?|episodes?)\s*\d|^\.\d{1,4}\b|(?<![\w.])\d{1,5}(?:v\d+)?\b(?!\.\d)",
    re.I,
)
_TECHNICAL = re.compile(r"\((?:19|20)\d{2}\)|\b(?:e-?)?ac-3\b", re.I)
_NUMBERED = re.compile(r"(?:\b(?:s\d{1,2}e|ep?)|\s[-–—]\s+)\d{1,5}(?:v\d+)?\b", re.I)


def detect_pack(title: str) -> EpisodePack | None:
    """Ne jamais déduire une saison du seul mot Batch, ni d'une date ou d'un CRC."""
    season_marker = _SEASON.search(title)
    season = int(season_marker[1]) if season_marker else None
    if season == 0:
        return None
    if match := _RANGE.search(title):
        first, last = int(match["first"]), int(match["last"])
        if not 0 < first < last or (1900 <= first <= 2099 and not match["prefix"]):
            return None
        if match["end_season"] and int(match["end_season"]) != season:
            return None
        if any(int(m[1]) != season for m in _SEASON.finditer(title)):
            return None
        rest = title[: match.start()] + " " + title[match.end() :]
        if _RANGE.search(rest) or _NUMBERED.search(rest) or _EXTRA.search(rest):
            return None
        if re.match(r"\s*[,/+&-]\s*(?:ep?)?\d", title[match.end() :], re.I):
            return None
        absolute = season is None and (match["prefix"] or "").lower() == "ep"
        return EpisodePack(season, first, last, absolute)
    if season_marker and not _NUMBERED.search(title):
        tail = _TECHNICAL.sub("", title[season_marker.end() :])
        if not (_SEASON.search(tail) or _EXTRA.search(tail) or _PARTIAL.search(tail)):
            return EpisodePack(season, 1, None)
    return None


def pack_title(title: str) -> str:
    """Couper avant le marqueur, y compris « - 03-05 » sans saison."""
    marker = _SEASON.search(title) or _RANGE.search(title)
    assert marker is not None
    return title[: marker.start()].rstrip(" -–—([")
