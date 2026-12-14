"""Normalisation des libellés issus des flux.

Tout le regroupement du catalogue repose sur ce module. Deux titres qui
désignent la même œuvre doivent produire la **même** chaîne normalisée, sinon
ils créeront deux fiches distinctes — exactement ce qu'on cherche à éviter.
"""

from __future__ import annotations

import re
import unicodedata

from anima.db.types import (
    AudioCodec,
    LanguageKind,
    Resolution,
    SourcePlatform,
    VideoCodec,
)

# ── Titres ─────────────────────────────────────────────────────────────────
#: Ponctuation, **underscore compris**.
#:
#: `\w` inclut l'underscore : sans le retirer explicitement, « masou_gakuen_hxh »
#: et « masou gakuen hxh » ne se rejoignaient pas, et les publications qui
#: emploient l'underscore comme espace — un usage courant — restaient
#: introuvables alors que l'œuvre était au catalogue.
_PUNCT_RE = re.compile(r"[^\w\s]|_", flags=re.UNICODE)
_SPACE_RE = re.compile(r"\s+")

#: Apostrophes, **supprimées** au lieu d'être remplacées par une espace.
#: Le flux écrit « The Worlds Strongest Rearguard », TMDB « The World's
#: Strongest Rearguard ». Remplacer par une espace donnerait « world s
#: strongest » d'un côté et « worlds strongest » de l'autre : deux clés
#: distinctes, donc deux fiches pour la même œuvre.
_APOSTROPHE_RE = re.compile(r"['’ʼ`´]")

#: Mots qui n'apportent aucune information d'identité et varient d'un
#: releaser à l'autre. « Season » en fait partie : le numéro de saison est
#: extrait séparément, le garder dans la clé casserait le rapprochement entre
#: « Xxx 3rd Season » et « Xxx ».
_TITLE_NOISE = {
    "the",
    "a",
    "an",
    "le",
    "la",
    "les",
    "un",
    "une",
    "des",
    "season",
    "saison",
    "part",
    "cour",
    "tv",
    "anime",
}

_ORDINAL_SEASON_RE = re.compile(
    r"\b(?:"
    r"(?P<num>\d{1,2})(?:st|nd|rd|th|e|ere|ère|eme|ème)?\s+(?:season|saison|cour|part)"
    r"|(?:season|saison)\s+(?P<num2>\d{1,2})"
    r"|s(?P<num3>\d{1,2})\b"
    r")",
    flags=re.IGNORECASE,
)


def is_latin_script(value: str) -> bool:
    """Ce libellé s'écrit-il en alphabet latin ?

    Sert à décider si un nom vaut la peine d'être cherché sur Nyaa, qui
    indexe en caractères latins : un titre en kanji, en hangeul ou en
    cyrillique n'y remonterait rien.

    Le seuil, plutôt que l'exigence du tout-latin : « Re:Zero kara Hajimeru
    Isekai Seikatsu 2nd Season 中編 » reste un nom utilisable.
    """
    lettres = [c for c in value if c.isalpha()]
    if not lettres:
        return False
    return sum(1 for c in lettres if "a" <= c.lower() <= "z") / len(lettres) >= 0.6


def strip_accents(value: str) -> str:
    decomposed = unicodedata.normalize("NFKD", value)
    return "".join(ch for ch in decomposed if not unicodedata.combining(ch))


def normalize_title(value: str, *, drop_noise: bool = True) -> str:
    """Réduit un titre à une clé de rapprochement stable.

    « The Worlds Strongest Rearguard » et « the world's strongest rearguard »
    convergent ; « Mushoku Tensei … 3rd Season » et « Mushoku Tensei … »
    aussi, puisque le numéro de saison est retiré et traité à part.
    """
    text = strip_accents(value).lower()
    text = _APOSTROPHE_RE.sub("", text)
    text = _ORDINAL_SEASON_RE.sub(" ", text)
    text = _PUNCT_RE.sub(" ", text)
    tokens = [t for t in _SPACE_RE.split(text) if t]
    if drop_noise:
        filtered = [t for t in tokens if t not in _TITLE_NOISE]
        # Garde-fou : un titre entièrement composé de « bruit » ne doit pas
        # se réduire à la chaîne vide, sinon toutes ces œuvres fusionneraient.
        tokens = filtered or tokens
    return " ".join(tokens)


def extract_season_hint(value: str) -> int | None:
    """Déduit un numéro de saison d'un libellé (« 3rd Season » → 3)."""
    match = _ORDINAL_SEASON_RE.search(value)
    if not match:
        return None
    for group in ("num", "num2", "num3"):
        if raw := match.group(group):
            number = int(raw)
            return number if 1 <= number <= 50 else None
    return None


# ── Tokens techniques ──────────────────────────────────────────────────────
_RESOLUTION_MAP = {
    "2160p": Resolution.R_2160P,
    "4k": Resolution.R_2160P,
    "uhd": Resolution.R_2160P,
    "1440p": Resolution.R_1080P,
    "1080p": Resolution.R_1080P,
    "fhd": Resolution.R_1080P,
    # Le flux contient bel et bien du 900p (« Jaadugar A Witch in Mongolia
    # S01E10 … 900p »). Les hauteurs intermédiaires sont rangées avec la
    # classe standard la plus proche par le bas, pour que le sélecteur de
    # source ne les considère jamais comme meilleures qu'elles ne sont.
    "900p": Resolution.R_720P,
    "720p": Resolution.R_720P,
    "hd": Resolution.R_720P,
    "576p": Resolution.R_480P,
    "540p": Resolution.R_480P,
    "480p": Resolution.R_480P,
    "sd": Resolution.R_480P,
    "360p": Resolution.R_480P,
}

#: ``x264`` et ``H.264`` désignent le même codec — le flux utilise les deux
#: indifféremment pour un même épisode. Sans cette table, une release x264 et
#: une release H.264 apparaîtraient comme deux variantes distinctes dans le
#: sélecteur de source alors qu'elles sont interchangeables.
_VIDEO_CODEC_MAP = {
    "x264": VideoCodec.H264,
    "h264": VideoCodec.H264,
    "h.264": VideoCodec.H264,
    "avc": VideoCodec.H264,
    "x265": VideoCodec.H265,
    "h265": VideoCodec.H265,
    "h.265": VideoCodec.H265,
    "hevc": VideoCodec.H265,
    "av1": VideoCodec.AV1,
    "vp9": VideoCodec.VP9,
}

_AUDIO_CODEC_MAP = {
    "aac": AudioCodec.AAC,
    "aac2.0": AudioCodec.AAC,
    "aac2": AudioCodec.AAC,
    "ddp5.1": AudioCodec.EAC3,
    "ddp": AudioCodec.EAC3,
    "eac3": AudioCodec.EAC3,
    "e-ac-3": AudioCodec.EAC3,
    "ac3": AudioCodec.AC3,
    "dd5.1": AudioCodec.AC3,
    "flac": AudioCodec.FLAC,
    "opus": AudioCodec.OPUS,
}

_PLATFORM_MAP = {
    "cr": SourcePlatform.CRUNCHYROLL,
    "crunchyroll": SourcePlatform.CRUNCHYROLL,
    "adn": SourcePlatform.ADN,
    "animationdigitalnetwork": SourcePlatform.ADN,
    "nf": SourcePlatform.NETFLIX,
    "netflix": SourcePlatform.NETFLIX,
    "dsnp": SourcePlatform.DISNEY_PLUS,
    "disney": SourcePlatform.DISNEY_PLUS,
    "amzn": SourcePlatform.AMAZON,
    "hulu": SourcePlatform.AMAZON,
    "hidive": SourcePlatform.HIDIVE,
    "wkn": SourcePlatform.HIDIVE,
    "bluray": SourcePlatform.BLURAY,
    "bd": SourcePlatform.BLURAY,
    "bdrip": SourcePlatform.BLURAY,
}

#: Étiquettes linguistiques, dans l'ordre de spécificité décroissante.
_LANGUAGE_MAP = {
    "multi": LanguageKind.MULTI,
    "subfrench": LanguageKind.SUBFRENCH,
    "vostfr": LanguageKind.VOSTFR,
    "vosta": LanguageKind.VOSTA,
    "vfq": LanguageKind.VF,
    "vf": LanguageKind.VF,
    "french": LanguageKind.VF,
    "truefrench": LanguageKind.VF,
    "raw": LanguageKind.RAW,
    "vo": LanguageKind.RAW,
}

#: Étiquettes de la parenthèse finale qui sont des **drapeaux**, pas des
#: synonymes de titre. Tout ce qui n'est pas dans cet ensemble ni dans
#: :data:`TECHNICAL_TAGS` est considéré comme un titre alternatif — et c'est
#: la meilleure clé de rapprochement qu'offre le flux.
LANGUAGE_TAGS = frozenset(
    {
        "multi",
        "multi.",
        "subfrench",
        "vostfr",
        "vosta",
        "vf",
        "vfq",
        "vff",
        "french",
        "truefrench",
        "vo",
        "raw",
        "readnfo",
        "ad",
        "repack",
        "uncensored",
        "uncut",
        "nfo",
        "proper",
        "final",
        "complete",
    }
)

#: Mentions techniques multi-mots que le flux glisse au milieu des synonymes.
#:
#: Leur oubli ne produit pas un simple alias inutile mais une **fusion
#: erronée** : « Multi Subs » apparaît dans la parenthèse de RILAKKUMA *et* de
#: HELL MODE, deux œuvres sans rapport. Traité comme un synonyme, il les ferait
#: converger vers une seule fiche — un défaut bien plus visible qu'un doublon,
#: puisque l'utilisateur verrait les épisodes d'une série sous le titre d'une
#: autre.
TECHNICAL_TAGS = frozenset(
    {
        "multi subs",
        "multi sub",
        "multisubs",
        "multi audio",
        "dual audio",
        "subs",
        "sub",
        "dub",
        "dubbed",
        "softsub",
        "softsubs",
        "hardsub",
        "hardsubs",
        "web dl",
        "web-dl",
        "webrip",
        "bdrip",
        "batch",
        "v2",
        "v3",
        # Cadence de publication. « (Weekly) » clôt chaque titre de Judas et
        # de Trix, toutes séries confondues : c'est la mention la plus
        # partagée du flux, donc la plus dangereuse en synonyme. Enregistrée
        # une fois comme alias, elle a rattaché six séries à une septième.
        "weekly",
        "daily",
        "monthly",
        "ongoing",
        "airing",
        "seasonal",
        # Plateformes d'origine. « (CR) », « (ADN) », « (NF) » désignent d'où
        # vient le fichier, jamais comment s'appelle l'œuvre — et elles se
        # retrouvaient pourtant à la fois enregistrées comme synonymes et
        # **envoyées à TMDB comme requête**. « Shin no Nakama (CR) » cherchait
        # donc « CR », qui rend Sailor Moon Crystal.
        "cr",
        "crunchyroll",
        "adn",
        "animationdigitalnetwork",
        "nf",
        "netflix",
        "amzn",
        "amazon",
        "dsnp",
        "disney",
        "hidive",
        "wkn",
        "wakanim",
        "viki",
        "bili",
        "bilibili",
        "b global",
        "baha",
        "at x",
        "abema",
        "u next",
        "unext",
        "tver",
        "hulu",
        "max",
        "sentai",
        "funi",
        "funimation",
    }
)


def is_technical_tag(tag: str) -> bool:
    """Vrai si l'étiquette est une mention technique, pas un titre."""
    lowered = " ".join(strip_accents(tag).lower().replace("-", " ").split())
    return lowered in TECHNICAL_TAGS or lowered in LANGUAGE_TAGS


def resolve_resolution(token: str) -> Resolution:
    return _RESOLUTION_MAP.get(token.lower(), Resolution.UNKNOWN)


def resolve_video_codec(token: str) -> VideoCodec:
    return _VIDEO_CODEC_MAP.get(token.lower().replace(" ", ""), VideoCodec.UNKNOWN)


def resolve_audio_codec(token: str) -> AudioCodec:
    key = token.lower().replace(" ", "")
    if hit := _AUDIO_CODEC_MAP.get(key):
        return hit
    for prefix, codec in _AUDIO_CODEC_MAP.items():
        if key.startswith(prefix):
            return codec
    return AudioCodec.UNKNOWN


def resolve_platform(token: str) -> SourcePlatform:
    return _PLATFORM_MAP.get(token.lower(), SourcePlatform.UNKNOWN)


def resolve_language_kind(tokens: list[str]) -> LanguageKind:
    """Détermine la nature linguistique à partir des étiquettes trouvées.

    ``MULTI`` décrit un conteneur ; les langues sont déduites séparément.
    """
    lowered = [t.lower().strip(".") for t in tokens]
    if "multi" in lowered:
        return LanguageKind.MULTI
    for token in lowered:
        if kind := _LANGUAGE_MAP.get(token):
            return kind
    return LanguageKind.UNKNOWN


def derive_tracks(kind: LanguageKind, tokens: list[str]) -> tuple[list[str], list[str]]:
    """Déduit les pistes audio et de sous-titres réellement disponibles.

    C'est ce qui permet au lecteur de distinguer deux gestes très différents :

    - sur un ``MULTI`` confirmé (audio ``['fr', 'ja']``), passer en français est une
      bascule de piste **locale et instantanée** ;
    - sur un ``SUBFRENCH`` (audio ``['ja']``), il faut **changer de torrent**.

    Confondre les deux donnerait, au mieux, un rechargement inutile de
    plusieurs centaines de mégaoctets.
    """
    lowered = {t.lower().strip(".") for t in tokens}
    match kind:
        case LanguageKind.MULTI:
            dub = bool(lowered & {"vf", "vff", "vfq", "french", "truefrench"})
            sub = bool(lowered & {"subfrench", "vostfr"})
            audio = (["fr"] if dub else []) + (["ja"] if sub else [])
            subs = ["fr"] if sub else []
        case LanguageKind.VF:
            audio = ["fr"]
            subs = ["fr"] if "subfrench" in lowered or "vostfr" in lowered else []
        case LanguageKind.SUBFRENCH | LanguageKind.VOSTFR:
            audio = ["ja"]
            subs = ["fr"]
        case LanguageKind.VOSTA:
            audio = ["ja"]
            subs = ["en"]
        case LanguageKind.RAW:
            audio = ["ja"]
            subs = []
        case _:
            audio = []
            subs = []
    # Une étiquette VF explicite à côté d'un MULTI confirme la piste française.
    if ("vf" in lowered or "french" in lowered) and "fr" not in audio:
        audio.append("fr")
    return audio, subs


def parse_size_to_bytes(value: str) -> int:
    """« 1.3 GiB » → nombre d'octets."""
    match = re.match(r"\s*([\d.,]+)\s*([KMGT]?i?B)\s*$", value.strip(), flags=re.IGNORECASE)
    if not match:
        return 0
    amount = float(match.group(1).replace(",", "."))
    unit = match.group(2).upper().replace("I", "")
    factor = {"B": 1, "KB": 1024, "MB": 1024**2, "GB": 1024**3, "TB": 1024**4}
    return int(amount * factor.get(unit, 1))
