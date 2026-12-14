"""Choix de la source à lire, parmi les variantes d'un même épisode.

Ce que ce module résout
-----------------------
Un épisode a 2 à 4 releases. L'utilisateur ne doit **jamais** avoir à les
comparer pour lancer une lecture : le serveur en désigne une, et n'expose les
autres que s'il ouvre le sélecteur du lecteur.

La qualité ne suffit pas à décider
----------------------------------
En streaming P2P, la lisibilité d'une source dépend d'abord du nombre de
pairs. Mesuré sur le flux réel, *Chainsmoker Cat* S01E07 en 1080p :

===== ========= ========= ==================================
Codec Taille    Seeders   Lecture réelle
===== ========= ========= ==================================
AV1    247 Mo      26     compression superbe, swarm fragile
H.265  259 Mo      35     intermédiaire
H.264  969 Mo      82     4× plus lourd, mais ça démarre
===== ========= ========= ==================================

Un classement purement technique servirait l'AV1 par défaut et l'utilisateur
attendrait devant un tampon. Le score est donc un **produit** : pertinence
vis-à-vis des préférences × santé du swarm. Une source hors préférences ne
remonte jamais grâce à ses seeders, mais une source parfaite qui n'a personne
pour la servir redescend.
"""

from __future__ import annotations

import math
from collections.abc import Iterable, Sequence
from dataclasses import dataclass

from anima.db.types import LanguageKind, Resolution
from anima.ingestion.parser import default_parser
from anima.models.release import Release
from anima.models.user import UserPreferences

# Poids relatifs. La langue domine délibérément : regarder en japonais quand
# on a demandé du français est un échec fonctionnel, alors qu'un 720p au lieu
# d'un 1080p n'est qu'une gêne.
WEIGHT_LANGUAGE = 100.0
WEIGHT_RESOLUTION = 40.0
WEIGHT_CODEC = 12.0
WEIGHT_PLATFORM = 4.0

#: En dessous du plancher de seeders, la source est fortement déclassée sans
#: être masquée : l'utilisateur peut toujours la choisir en connaissance de
#: cause depuis le sélecteur.
STARVED_SWARM_PENALTY = 0.15

DEFAULT_LANG_ORDER = ("vostfr", "vf")
DEFAULT_RESOLUTION_ORDER = ("1080p", "720p")


@dataclass(frozen=True, slots=True)
class ScoredSource:
    release: Release
    score: float
    is_default: bool = False
    #: Raison lisible du classement, affichée en info-bulle du sélecteur.
    reason: str = ""

    @property
    def swarm_health(self) -> str:
        return self.release.swarm_health


@dataclass(frozen=True, slots=True)
class SourceSelection:
    """Résultat complet pour un épisode."""

    default: ScoredSource | None
    alternatives: list[ScoredSource]

    @property
    def all_sources(self) -> list[ScoredSource]:
        return ([self.default] if self.default else []) + self.alternatives


def _rank_bonus(value: str, ordered: Sequence[str], weight: float) -> float:
    """Score décroissant selon la position dans une liste de préférences.

    Une valeur absente de la liste n'est pas éliminatoire — elle rapporte
    simplement zéro. Éliminer produirait des épisodes « sans source »
    lorsqu'un utilisateur a des réglages étroits, ce qui serait bien pire.
    """
    try:
        position = list(ordered).index(value)
    except ValueError:
        return 0.0
    return weight * (1.0 - position / max(len(ordered), 1))


def source_tracks(release: Release) -> tuple[list[str], list[str]]:
    """Relire l'ancienne déduction MULTI sans écraser une correction manuelle."""
    if (
        release.language_kind is LanguageKind.MULTI
        and release.audio_langs == ["fr", "ja"]
        and release.sub_langs == ["fr"]
        and release.parsed
        and release.parsed.get("audio_langs") == release.audio_langs
        and release.parsed.get("sub_langs") == release.sub_langs
    ):
        return default_parser.multi_tracks(release.raw_title)
    return release.audio_langs, release.sub_langs


def _language_score(release: Release, prefs: Sequence[str]) -> tuple[float, str]:
    """Note la correspondance linguistique d'après les pistes annoncées."""
    wanted = list(prefs) or list(DEFAULT_LANG_ORDER)
    kind = release.language_kind.value
    if release.language_kind is LanguageKind.MULTI:
        audio, subs = source_tracks(release)
        vo = "fr" in subs and any(lang != "fr" for lang in audio)
        if "fr" in audio and vo:
            return WEIGHT_LANGUAGE, "VF et VOSTFR dans le même fichier"
        kind = "vf" if "fr" in audio else "vostfr" if vo else "unknown"

    # SUBFRENCH et VOSTFR désignent la même chose côté utilisateur.
    equivalents = {"subfrench": "vostfr", "vostfr": "vostfr", "vf": "vf", "vosta": "vosta"}
    normalized = equivalents.get(kind, kind)

    bonus = _rank_bonus(normalized, wanted, WEIGHT_LANGUAGE)
    label = "VOSTFR" if normalized == "vostfr" else normalized.upper()
    return bonus, f"langue {label}"


def _swarm_multiplier(release: Release, min_seeders: int) -> tuple[float, str]:
    """Facteur multiplicatif dérivé de la santé du swarm.

    Croissance **logarithmique** : passer de 5 à 50 seeders change tout, de
    500 à 5 000 ne change rien de perceptible. Une échelle linéaire ferait
    gagner les torrents populaires quelles que soient les préférences.
    """
    seeders = max(0, release.seeders)
    if seeders < max(1, min_seeders):
        return STARVED_SWARM_PENALTY, f"seulement {seeders} source(s) disponible(s)"
    # 5 seeders → ~0,72 · 50 → ~1,0 · 500 → ~1,28
    factor = 0.5 + 0.28 * math.log10(seeders + 1)
    return min(1.4, factor), f"{seeders} sources"


def _size_penalty(release: Release, prefs: UserPreferences) -> tuple[float, str]:
    if prefs.max_file_size_mb:
        limit = prefs.max_file_size_mb * 1024 * 1024
        if release.size_bytes > limit:
            return 0.4, "fichier plus lourd que votre limite"
    if prefs.data_saver and release.resolution is Resolution.R_1080P:
        return 0.7, "mode économie de données"
    return 1.0, ""


def score_release(release: Release, prefs: UserPreferences) -> ScoredSource:
    lang_score, lang_reason = _language_score(release, prefs.preferred_langs)
    res_score = _rank_bonus(
        release.resolution.value,
        prefs.preferred_resolutions or DEFAULT_RESOLUTION_ORDER,
        WEIGHT_RESOLUTION,
    )
    codec_score = _rank_bonus(release.video_codec.value, prefs.preferred_codecs, WEIGHT_CODEC)
    # Départage à qualité égale : une source officielle FR (Crunchyroll, ADN)
    # est plus régulière qu'un encodage tiers.
    platform_score = (
        WEIGHT_PLATFORM
        if release.source_platform.value in {"crunchyroll", "adn", "netflix"}
        else 0.0
    )

    relevance = lang_score + res_score + codec_score + platform_score
    swarm_factor, swarm_reason = _swarm_multiplier(release, prefs.min_seeders)
    size_factor, size_reason = _size_penalty(release, prefs)

    # Le produit garantit qu'aucun facteur ne peut compenser à lui seul une
    # inadéquation totale : une source hors préférences reste basse même avec
    # un swarm massif.
    score = relevance * swarm_factor * size_factor

    reasons = [r for r in (lang_reason, swarm_reason, size_reason) if r]
    if prefs.prefer_multi_audio and len(source_tracks(release)[0]) > 1:
        # Bonus discret : pouvoir changer de langue sans retélécharger est un
        # confort réel, pas une caractéristique technique de plus.
        score *= 1.05

    return ScoredSource(release=release, score=round(score, 3), reason=" · ".join(reasons))


def select_sources(releases: Iterable[Release], prefs: UserPreferences) -> SourceSelection:
    """Classe les variantes et désigne celle à lire par défaut."""
    scored = sorted(
        (score_release(r, prefs) for r in releases),
        key=lambda s: (-s.score, -s.release.seeders, s.release.size_bytes),
    )
    if not scored:
        return SourceSelection(default=None, alternatives=[])

    best = ScoredSource(
        release=scored[0].release,
        score=scored[0].score,
        is_default=True,
        reason=scored[0].reason,
    )
    return SourceSelection(default=best, alternatives=scored[1:])


def group_for_player(selection: SourceSelection) -> dict[str, list[ScoredSource]]:
    """Regroupe les variantes par axe, tel que le lecteur les présente.

    L'axe « langue » n'est pas listé ici : sur une release MULTI, changer de
    langue est une bascule de piste audio dans le lecteur, pas un changement
    de source. Les mélanger dans la même liste laisserait croire à
    l'utilisateur qu'il doit retélécharger pour passer en français.
    """
    groups: dict[str, list[ScoredSource]] = {}
    for source in selection.all_sources:
        key = source.release.resolution.value
        groups.setdefault(key, []).append(source)
    for bucket in groups.values():
        bucket.sort(key=lambda s: -s.score)
    return dict(sorted(groups.items(), key=lambda kv: -Resolution(kv[0]).height))


def available_audio_tracks(selection: SourceSelection) -> list[str]:
    """Langues audio atteignables **sans changer de source**."""
    if selection.default is None:
        return []
    return list(source_tracks(selection.default.release)[0])
