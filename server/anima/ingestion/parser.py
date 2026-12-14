"""Analyse des titres de releases.

Les règles sont **des données, pas du code**
--------------------------------------------
Un profil de parsing est un document JSON stocké en base
(:class:`~anima.models.ingestion.ParserProfile`). Ajouter un releaser qui nomme
ses fichiers autrement se fait donc depuis le panel d'administration, sans
redéploiement. Le profil ``nyaa-tsundere-raws`` ci-dessous est livré en dur et
sert de défaut ainsi que de modèle à dupliquer.

Grammaire observée sur le flux de référence (100 % des 75 items) ::

    <Titre> <SxxExx|EPxxxx|(Année)> <LANG> [AD] <RES> <SRC> WEB-DL
      <AUDIO> <CODEC>-<Groupe> (<tags + synonymes>)

    The Worlds Strongest Rearguard S01E09 SUBFRENCH 1080p CR WEB-DL AAC2.0
      x264-Tsundere-Raws (VOSTFR, Sekai Saikyou no Kouei Meikyuukoku no Shinjin Tansakusha)

La parenthèse finale est la partie la plus précieuse : une fois les étiquettes
de langue retirées, il reste les **titres romaji officiels**. C'est une clé de
rapprochement TMDB bien plus fiable que le titre commercial anglais, et
elle est fournie gratuitement par le flux.
"""

from __future__ import annotations

import re
from dataclasses import dataclass, field
from typing import Any

from anima.core.exceptions import ParseError
from anima.db.types import (
    AudioCodec,
    LanguageKind,
    ReleaseFlag,
    Resolution,
    SourcePlatform,
    VideoCodec,
)
from anima.ingestion.normalize import (
    LANGUAGE_TAGS,
    derive_tracks,
    extract_season_hint,
    is_latin_script,
    is_technical_tag,
    normalize_title,
    resolve_audio_codec,
    resolve_language_kind,
    resolve_platform,
    resolve_resolution,
    resolve_video_codec,
)
from anima.ingestion.packs import EpisodePack, detect_pack, pack_title

# ── Profil livré par défaut ────────────────────────────────────────────────
DEFAULT_PARSER_RULES: dict[str, Any] = {
    "version": 1,
    "trailing_parenthesis": r"\(([^()]*)\)\s*$",
    "episode_patterns": [
        # S03E09 — le cas courant (66 items sur 75).
        {"name": "sxxexx", "regex": r"\bS(?P<season>\d{1,2})E(?P<episode>\d{1,4})\b"},
        # EP1211 — numérotation absolue des séries au long cours
        # (Detective Conan). La saison sera déduite via TMDB.
        {"name": "absolute", "regex": r"\bEP(?P<absolute>\d{2,5})\b"},
        # « Titre - 09 » — convention d'autres releasers. La fin de chaîne
        # compte autant qu'une espace : « [Judas] Grand Blue - 09 » n'a rien
        # après le numéro, et exiger une espace laissait l'épisode indétecté.
        {"name": "dash", "regex": r"\s-\s(?P<episode>\d{1,4})(?:v\d)?(?=\s|$)"},
        # Lot d'une saison entière : « ... S01 MULTi 1080p ... », sans
        # numéro d'épisode. Doit passer avant le motif film, sinon un
        # millésime cité parmi les synonymes fait prendre la saison pour
        # un long métrage et emporte tout le titre avec lui.
        {"name": "season_only", "regex": r"\bS(?P<season>\d{1,2})(?![0-9Ee])"},
        # Film : millésime entre parenthèses, sans marqueur d'épisode.
        {"name": "movie", "regex": r"\((?P<year>(?:19|20)\d{2})\)"},
    ],
    "resolution": r"\b(2160p|1440p|1080p|900p|720p|576p|540p|480p|360p|4K|UHD)\b",
    "video_codec": r"\b(x264|x265|H\.?264|H\.?265|HEVC|AV1|VP9|AVC)\b",
    "audio_codec": r"\b(AAC(?:2\.0)?|DDP?5\.1|EAC3|AC3|FLAC|Opus)\b",
    "platform": r"\b(CR|ADN|NF|AMZN|DSNP|HULU|WKN|HIDIVE|BluRay|BDRip)\b",
    "language": r"\b(MULTi|MULTI|SUBFRENCH|VOSTFR|VOSTA|TRUEFRENCH|FRENCH|VFQ|VFF|VF|RAW)\b",
    "flags": {
        "AD": ReleaseFlag.AUDIO_DESCRIPTION.value,
        "REPACK": ReleaseFlag.REPACK.value,
        "READNFO": ReleaseFlag.READNFO.value,
        "UNCENSORED": ReleaseFlag.UNCENSORED.value,
        "BATCH": ReleaseFlag.BATCH.value,
    },
    "release_group": r"-(?P<group>[A-Za-z][A-Za-z0-9_.\-]{1,40}?)\s*(?:\(|$)",
}

#: La suite de crochets qui ouvre certains titres — « [Judas][1080p] Titre ».
_LEADING_BRACKETS = re.compile(r"^\s*(?:\[[^\]]*\]\s*)+")
_BRACKET = re.compile(r"\[([^\]]*)\]")

#: Parenthèse ou crochet ouverts mais jamais refermés, en fin de titre.
#:
#: La coupe au premier jeton technique tombe très souvent au milieu d'un
#: groupe — « Youjo Senki (Season 01 + Movie) [BD 1080p… » devient
#: « Youjo Senki (Season 01 + Movie) [BD ». Ce reste part avec l'ouvrant.
_DANGLING_OPENER = re.compile(r"[\[(][^\[\]()]*$")

#: Marqueur de saison resté collé au titre : « - S01 », « (Season 01 + Movie) »,
#: « [Season 1] », « Season 3 ». TMDB indexe l'œuvre, pas la saison.
_SEASON_MARKER = re.compile(
    r"\s*(?:[-–—]\s*)?(?:[\[(]\s*)?(?:S(?:eason)?\s*\d{1,2}|\d{1,2}(?:st|nd|rd|th)\s+Season)"
    r"[^\[\]()]*(?:[\])])?\s*$",
    re.IGNORECASE,
)

#: Millésime en fin de titre, entre parenthèses ou nu.
_TRAILING_YEAR = re.compile(r"\s*\(?\b(19|20)\d{2}\b\)?\s*$")

#: Groupes techniques accolés en fin de titre : « … [English Dub] [1080p] ».
#: Fermés, donc invisibles pour ``_DANGLING_OPENER``.
_TRAILING_BRACKETS = re.compile(r"(?:\s*\[[^\]]*\])+\s*$")

#: Plage d'épisodes d'un lot : « Hanazakari no Kimitachi e (01-12) ».
_EPISODE_RANGE = re.compile(r"\s*\(\s*\d{1,4}\s*[-–]\s*\d{1,4}\s*\)\s*$")

#: Titre alternatif entre parenthèses : « Youjo Senki (Saga of Tanya the Evil) ».
_TRAILING_PAREN = re.compile(r"\s*\(([^()]{3,})\)\s*$")

#: Titres alternatifs séparés par une barre verticale, hors de tout groupe.
#: « Otomege Sekai … - 12 | Trapped in a Dating Sim … » : le second nom est
#: souvent celui que TMDB indexe, le perdre coûte le rapprochement.
_ALT_SEPARATOR = "|"

#: Les groupes sinophones séparent leurs titres par une barre oblique
#: **entourée d'espaces** : « 关于我转生变成史莱姆这档事 / Tensura Nikki ».
#:
#: Les espaces sont ce qui rend la découpe sûre : « Fate/stay night » et
#: « Re:Zero » n'en ont pas autour de leur barre, et découper dessus les
#: aurait coupés en deux. Un tiers des titres en attente venait de là.
_SLASH_SEPARATOR_RE = re.compile(r"\s+/\s+")


@dataclass(slots=True)
class ParsedRelease:
    """Résultat structuré d'un titre brut."""

    raw_title: str
    work_title: str
    normalized_title: str
    synonyms: list[str] = field(default_factory=list)
    normalized_synonyms: list[str] = field(default_factory=list)

    season_number: int | None = None
    episode_number: int | None = None
    absolute_number: int | None = None
    year: int | None = None
    is_movie: bool = False

    language_kind: LanguageKind = LanguageKind.UNKNOWN
    audio_langs: list[str] = field(default_factory=list)
    sub_langs: list[str] = field(default_factory=list)
    resolution: Resolution = Resolution.UNKNOWN
    video_codec: VideoCodec = VideoCodec.UNKNOWN
    audio_codec: AudioCodec = AudioCodec.UNKNOWN
    source_platform: SourcePlatform = SourcePlatform.UNKNOWN
    flags: list[str] = field(default_factory=list)
    release_group: str | None = None
    pack: EpisodePack | None = None

    #: Numérotation retenue pour la clé d'épisode. Une numérotation absolue
    #: non encore résolue est provisoirement rangée en saison 1.
    @property
    def effective_season(self) -> int:
        if self.is_movie:
            return 0
        return self.season_number or 1

    @property
    def effective_episode(self) -> int:
        if self.is_movie:
            return 1
        return self.episode_number or self.absolute_number or 1

    @property
    def grouping_key(self) -> str:
        """Clé locale déterministe de l'œuvre.

        Toujours le titre principal normalisé, **jamais** un synonyme : les
        synonymes sont fournis de façon irrégulière par le flux (présents sur
        une release, absents sur la suivante du même épisode). S'appuyer sur
        eux ferait dépendre l'identité d'une œuvre de la release qu'on regarde.
        """
        return self.normalized_title

    @property
    def match_candidates(self) -> list[str]:
        """Toutes les clés à confronter à la table d'alias, par autorité.

        L'ordre compte, et le rapprochement le respecte : le titre principal
        d'abord, les synonymes ensuite. Un synonyme n'est qu'un indice —
        souvent le titre anglais, parfois une étiquette de publication qui a
        pris l'apparence d'un nom. Le laisser primer sur le titre principal
        suffit à ranger une série sous une autre.
        """
        seen: list[str] = []
        for candidate in (self.normalized_title, *self.normalized_synonyms):
            if candidate and candidate not in seen:
                seen.append(candidate)
        return seen

    @property
    def tmdb_query_titles(self) -> list[str]:
        """Libellés à soumettre à TMDB, du plus discriminant au moins.

        Ici l'ordre s'inverse : les synonymes romaji arrivent en tête car ils
        correspondent aux titres officiels indexés par TMDB, alors que le
        titre commercial anglais varie d'un distributeur à l'autre.
        """
        seen: list[str] = []
        for candidate in (*self.synonyms, self.work_title):
            if candidate and candidate not in seen:
                seen.append(candidate)
        return seen

    def to_dict(self) -> dict[str, Any]:
        return {
            "work_title": self.work_title,
            "normalized_title": self.normalized_title,
            "synonyms": self.synonyms,
            "season_number": self.season_number,
            "episode_number": self.episode_number,
            "absolute_number": self.absolute_number,
            "episode_end": self.pack.last if self.pack else None,
            "year": self.year,
            "is_movie": self.is_movie,
            "language_kind": self.language_kind.value,
            "audio_langs": self.audio_langs,
            "sub_langs": self.sub_langs,
            "resolution": self.resolution.value,
            "video_codec": self.video_codec.value,
            "audio_codec": self.audio_codec.value,
            "source_platform": self.source_platform.value,
            "flags": self.flags,
            "release_group": self.release_group,
        }


_FRENCH_SUBS = re.compile(
    r"\b(?:subs?(?:titles?)?[ :_-]*(?:french|fra?)|(?:french|fra?)[ :_-]*subs?(?:titles?)?)\b",
    re.IGNORECASE,
)


class ReleaseTitleParser:
    """Applique un profil de règles à un titre brut."""

    def __init__(self, rules: dict[str, Any] | None = None) -> None:
        self._rules = {**DEFAULT_PARSER_RULES, **(rules or {})}
        self._trailing = re.compile(self._rules["trailing_parenthesis"])
        self._episode_patterns = [
            (p["name"], re.compile(p["regex"], re.IGNORECASE))
            for p in self._rules["episode_patterns"]
        ]
        self._resolution = re.compile(self._rules["resolution"], re.IGNORECASE)
        self._video_codec = re.compile(self._rules["video_codec"], re.IGNORECASE)
        self._audio_codec = re.compile(self._rules["audio_codec"], re.IGNORECASE)
        self._platform = re.compile(self._rules["platform"])
        self._language = re.compile(self._rules["language"])
        self._group = re.compile(self._rules["release_group"])
        self._flags: dict[str, str] = self._rules["flags"]

    # ─────────────────────────────────────────────────────────────────────
    def _leading_group(self, title: str) -> str | None:
        """Le nom de groupe parmi les crochets de tête, s'il y en a un.

        Tous les crochets de tête ne nomment pas un auteur : « [1080p] Titre »
        et « [VOSTFR] Titre » sont courants, et « [Judas][1080p] Titre » mêle
        les deux. On retient le premier qui ne décrive pas le fichier.
        """
        run = _LEADING_BRACKETS.match(title)
        if run is None:
            return None
        for match in _BRACKET.finditer(run.group(0)):
            tag = match.group(1).strip(" .-")
            if tag and not self._looks_technical(tag):
                return tag
        return None

    def _looks_technical(self, tag: str) -> bool:
        """L'étiquette décrit-elle le fichier plutôt que son auteur ?

        On interroge les règles du profil elles-mêmes plutôt qu'une liste
        tenue à part : ajouter un codec au profil suffit alors à ce que le
        crochet correspondant cesse d'être pris pour un groupe.
        """
        candidate = tag.strip()
        if not candidate:
            return True
        if is_technical_tag(candidate):
            return True
        if any(
            pattern.fullmatch(candidate)
            for pattern in (
                self._resolution,
                self._video_codec,
                self._audio_codec,
                self._platform,
                self._language,
            )
        ):
            return True
        # Empreinte CRC32 que beaucoup de groupes accolent au titre.
        return bool(re.fullmatch(r"[0-9A-Fa-f]{8}", candidate))

    def _clean_work_title(self, title: str) -> str:
        """Ramène le titre coupé à un nom d'œuvre interrogeable.

        La coupe au marqueur d'épisode ou au premier jeton technique laisse
        régulièrement des restes qui font échouer la recherche TMDB : un
        crochet ouvert, un « S01 », un millésime. Ils sont retirés ici, une
        fois pour toutes, plutôt que dans chaque appelant.
        """
        cleaned = _LEADING_BRACKETS.sub("", title).strip()
        # Deux passes : « ... (Season 01 + Movie) [BD » perd d'abord son
        # crochet pendant, puis la saison qu'il masquait.
        for _ in range(2):
            cleaned = _TRAILING_BRACKETS.sub("", cleaned).strip(" -–—.,;:|")
            cleaned = _DANGLING_OPENER.sub("", cleaned).strip(" -–—.,;:|")
            cleaned = _SEASON_MARKER.sub("", cleaned).strip(" -–—.,;:|")
        cleaned = _EPISODE_RANGE.sub("", cleaned).strip(" -–—.,;:|")
        cleaned = _TRAILING_YEAR.sub("", cleaned).strip(" -–—.,;:|")
        return cleaned

    def _split_trailing_alias(self, title: str) -> tuple[str, list[str]]:
        """Détache un titre alternatif entre parenthèses.

        « Youjo Senki (Saga of Tanya the Evil) » interrogé tel quel ne
        correspond à aucune fiche : TMDB indexe l'un **ou** l'autre. Les deux
        deviennent donc des clés distinctes.
        """
        match = _TRAILING_PAREN.search(title)
        if match is None:
            return title, []
        inside = match.group(1).strip()
        # Une mention technique ou une énumération de langues n'est pas un
        # titre : la retirer suffit, l'ajouter en synonyme polluerait les
        # clés de rapprochement.
        if self._looks_technical(inside) or not re.search(r"[A-Za-z]{3}", inside):
            return title[: match.start()].strip(), []
        return title[: match.start()].strip(), [inside]

    def _split_alternatives(self, title: str) -> tuple[str, list[str]]:
        """Sépare « Titre japonais | Titre anglais » en principal et variantes.

        Le premier segment reste le titre : c'est celui que le releaser met en
        avant. Les suivants deviennent des synonymes, et non l'inverse — un
        même épisode publié par deux groupes doit se ranger sous la même
        œuvre, ce que seul un choix stable garantit.
        """
        parts = [
            p.strip()
            for bloc in _SLASH_SEPARATOR_RE.split(title)
            for p in bloc.split(_ALT_SEPARATOR)
        ]
        parts = [p for p in parts if p]
        if len(parts) < 2:
            return title, []

        # Le titre **latin** passe devant, quel que soit son rang.
        #
        # Le premier segment reste le titre par défaut : c'est celui que le
        # releaser met en avant, et un choix stable est ce qui range deux
        # publications d'une même œuvre au même endroit.
        #
        # Mais quand ce premier segment est en idéogrammes, ce choix ne range
        # plus rien : nos alias, nos titres canoniques et les requêtes TMDB
        # sont en écriture latine. Le segment latin, lui, est exactement le
        # nom sous lequel l'œuvre est déjà connue.
        principal = parts[0]
        if not is_latin_script(principal):
            latin = next((p for p in parts[1:] if is_latin_script(p)), None)
            if latin is not None:
                reste = [p for p in parts if p is not latin]
                parts = [latin, *reste]

        main = parts[0]
        alternatives = [
            cleaned
            for part in parts[1:]
            if (cleaned := self._clean_work_title(part)) and not self._looks_technical(cleaned)
        ]
        return main, alternatives

    def _language_tokens(self, core: str, tail: list[str]) -> list[str]:
        # Lire la mention entière avant que FRENCH seul soit interprété comme une VF.
        return self._language.findall(_FRENCH_SUBS.sub("SUBFRENCH", core)) + [
            "SUBFRENCH" if _FRENCH_SUBS.fullmatch(tag) else tag for tag in tail
        ]

    def multi_tracks(self, title: str) -> tuple[list[str], list[str]]:
        """Reconstitue les langues d'une ancienne entrée sans réimporter le flux."""
        tail, core = self._split_trailing_parenthesis(title)
        return derive_tracks(LanguageKind.MULTI, self._language_tokens(core, tail))

    def parse(self, raw_title: str) -> ParsedRelease:
        title = raw_title.strip()
        if not title:
            raise ParseError("Titre vide.")

        # Groupe en préfixe [Group], très courant hors Tsundere-Raws
        # (« [Judas] Grand Blue Dreaming - S03E09 ... », « [ToonsHub] ... »).
        # Le profil historique ne gérait que le suffixe « -Groupe ».
        leading_group = self._leading_group(title)

        tail_tags, core = self._split_trailing_parenthesis(title)
        flags_from_tail, synonyms = self._classify_tail(tail_tags)

        # Les crochets restent dans ``core`` : ils portent souvent la
        # résolution ou le codec, que l'analyse technique lit plus bas. Seul
        # le titre d'œuvre doit en être débarrassé.
        pack = detect_pack(title)
        if pack:
            work_title = pack_title(title)
            marks: dict[str, Any] = {"season": pack.season}
            if pack.last is not None:
                marks["absolute" if pack.absolute else "episode"] = pack.first
            flags_from_tail.append(ReleaseFlag.BATCH.value)
            # Une plage finale entre parenthèses n'est pas un alias.
            synonyms = [s for s in synonyms if not detect_pack(f"({s})")]
        else:
            work_title, marks = self._extract_episode(core)
        work_title, alternatives = self._split_alternatives(work_title)
        # Les noms alternatifs vivent parfois **après** le marqueur
        # d'épisode — « … - 12 | Trapped in a Dating Sim … » — donc hors du
        # titre déjà coupé. On relit la ligne entière pour les récupérer.
        _, from_core = self._split_alternatives(core)
        work_title = self._clean_work_title(work_title)
        work_title, from_paren = self._split_trailing_alias(work_title)
        alternatives = [*alternatives, *from_core, *from_paren]
        if not work_title:
            raise ParseError(f"Aucun titre d'œuvre extrait de « {raw_title} ».")

        # Les noms alternatifs valent des synonymes : ce sont souvent eux que
        # TMDB indexe.
        for alt in alternatives:
            if alt not in synonyms:
                synonyms.append(alt)

        language_tokens = self._language_tokens(core, tail_tags)
        language_kind = resolve_language_kind(language_tokens)
        audio_langs, sub_langs = derive_tracks(language_kind, language_tokens)

        season = marks.get("season")
        if season is None:
            # « 3rd Season » apparaît parfois dans les synonymes plutôt que
            # dans le titre principal.
            for candidate in (core, *synonyms):
                if hint := extract_season_hint(candidate):
                    season = hint
                    break

        parsed = ParsedRelease(
            raw_title=raw_title,
            work_title=work_title,
            normalized_title=normalize_title(work_title),
            synonyms=synonyms,
            normalized_synonyms=[normalize_title(s) for s in synonyms],
            season_number=season,
            episode_number=marks.get("episode"),
            absolute_number=marks.get("absolute"),
            year=marks.get("year"),
            is_movie=marks.get("is_movie", False),
            language_kind=language_kind,
            audio_langs=audio_langs,
            sub_langs=sub_langs,
            resolution=self._first(self._resolution, core, resolve_resolution, Resolution.UNKNOWN),
            video_codec=self._first(
                self._video_codec, core, resolve_video_codec, VideoCodec.UNKNOWN
            ),
            audio_codec=self._first(
                self._audio_codec, core, resolve_audio_codec, AudioCodec.UNKNOWN
            ),
            source_platform=self._first(
                self._platform, core, resolve_platform, SourcePlatform.UNKNOWN
            ),
            flags=sorted(set(flags_from_tail) | self._extract_flags(core)),
            pack=pack,
            release_group=leading_group or self._extract_group(title),
        )
        return parsed

    # ─────────────────────────────────────────────────────────────────────
    def _split_trailing_parenthesis(self, title: str) -> tuple[list[str], str]:
        """Sépare la parenthèse finale du reste du titre."""
        match = self._trailing.search(title)
        if not match:
            return [], title
        tags = [part.strip() for part in match.group(1).split(",") if part.strip()]
        return tags, title[: match.start()].strip()

    @staticmethod
    def _classify_tail(tags: list[str]) -> tuple[list[str], list[str]]:
        """Répartit les étiquettes finales entre drapeaux et synonymes.

        Tout ce qui n'est pas une étiquette de langue ou de statut connue est
        traité comme un titre alternatif. C'est délibérément permissif : un
        faux synonyme coûte un alias inutile, alors qu'un synonyme manqué
        coûte une fiche en double dans le catalogue.
        """
        flags: list[str] = []
        synonyms: list[str] = []
        for tag in tags:
            lowered = tag.lower().strip(".")
            if lowered in LANGUAGE_TAGS:
                if lowered in {"readnfo", "ad", "repack", "uncensored", "proper"}:
                    flags.append(lowered)
                continue
            if is_technical_tag(tag) or _FRENCH_SUBS.fullmatch(tag):
                continue
            if re.fullmatch(r"(?:19|20)\d{2}", tag):
                continue
            synonyms.append(tag)
        return flags, synonyms

    def _extract_episode(self, core: str) -> tuple[str, dict[str, Any]]:
        """Trouve le marqueur d'épisode et coupe le titre juste avant."""
        for name, pattern in self._episode_patterns:
            match = pattern.search(core)
            if not match:
                continue
            groups = {k: v for k, v in match.groupdict().items() if v is not None}
            work_title = core[: match.start()].strip(" -–—")
            marks: dict[str, Any] = {}
            if "season" in groups:
                marks["season"] = int(groups["season"])
            if "episode" in groups:
                marks["episode"] = int(groups["episode"])
            if "absolute" in groups:
                marks["absolute"] = int(groups["absolute"])
                marks["season"] = None
            if name == "movie":
                marks["year"] = int(groups["year"])
                marks["is_movie"] = True
            return work_title, marks

        # Aucun marqueur : on retombe sur le titre nettoyé de sa queue
        # technique, en supposant un contenu unitaire (film, OAV).
        cleaned = self._strip_technical_tail(core)
        return cleaned, {"is_movie": True}

    def _strip_technical_tail(self, core: str) -> str:
        """Coupe le titre au premier jeton technique rencontré.

        Les crochets de tête partent d'abord : « [1080p] Kimi no Na wa »
        couperait sinon dès le deuxième caractère et ne laisserait qu'un
        crochet ouvrant en guise de titre.
        """
        core = _LEADING_BRACKETS.sub("", core)
        earliest = len(core)
        for pattern in (self._language, self._resolution, self._platform):
            if match := pattern.search(core):
                earliest = min(earliest, match.start())
        return core[:earliest].strip(" -–—")

    def _extract_flags(self, core: str) -> set[str]:
        found: set[str] = set()
        for token, flag in self._flags.items():
            if re.search(rf"\b{re.escape(token)}\b", core):
                found.add(flag)
        return found

    def _extract_group(self, title: str) -> str | None:
        match = self._group.search(title)
        if not match:
            return None
        group = match.group("group").strip(" .-")
        return group or None

    @staticmethod
    def _first(
        pattern: re.Pattern[str],
        text: str,
        resolver: Any,
        default: Any,
    ) -> Any:
        match = pattern.search(text)
        return resolver(match.group(1)) if match else default


#: Analyseur par défaut, réutilisable — la compilation des regex n'est faite
#: qu'une fois.
default_parser = ReleaseTitleParser()
