"""Sélection de la source par défaut.

Les cas testés reprennent des chiffres **réellement observés** dans le flux :
sur *Chainsmoker Cat* S01E07 en 1080p, l'AV1 pèse 247 Mo pour 26 seeders,
le H.265 259 Mo pour 35, et le H.264 969 Mo pour 82. Un classement purement
technique servirait l'AV1 et l'utilisateur attendrait devant un tampon.
"""

from __future__ import annotations

import uuid
from typing import Any

import pytest

from anima.db.types import (
    AudioCodec,
    LanguageKind,
    Resolution,
    SourcePlatform,
    VideoCodec,
)
from anima.models.release import Release
from anima.services.catalog_service import _to_source_out
from anima.services.source_selector import (
    ScoredSource,
    group_for_player,
    score_release,
    select_sources,
)


def make_release(
    *,
    resolution: Resolution = Resolution.R_1080P,
    codec: VideoCodec = VideoCodec.H264,
    language: LanguageKind = LanguageKind.SUBFRENCH,
    audio: list[str] | None = None,
    subs: list[str] | None = None,
    seeders: int = 50,
    size_mb: int = 1_400,
    platform: SourcePlatform = SourcePlatform.CRUNCHYROLL,
) -> Release:
    release = Release()
    release.id = uuid.uuid4()
    release.episode_id = uuid.uuid4()
    release.info_hash = uuid.uuid4().hex[:40].ljust(40, "0")
    release.magnet_uri = "magnet:?xt=urn:btih:" + release.info_hash
    release.raw_title = "test"
    release.resolution = resolution
    release.video_codec = codec
    release.audio_codec = AudioCodec.AAC
    release.language_kind = language
    release.audio_langs = (
        audio if audio is not None else (["fr", "ja"] if language is LanguageKind.MULTI else ["ja"])
    )
    release.sub_langs = subs if subs is not None else ["fr"]
    release.source_platform = platform
    release.seeders = seeders
    release.leechers = 5
    release.size_bytes = size_mb * 1024 * 1024
    release.flags = []
    release.release_group = "Tsundere-Raws"
    release.published_at = None
    return release


def test_un_ancien_multi_sans_langue_ne_promet_pas_de_francais() -> None:
    release = make_release(language=LanguageKind.MULTI)
    release.raw_title = "Exemple S01E07 MULTi 1080p x264-Tsundere-Raws"
    release.parsed = {"audio_langs": ["fr", "ja"], "sub_langs": ["fr"]}
    result = _to_source_out(ScoredSource(release, 1.0))
    assert not result.audio_langs and not result.sub_langs
    assert not result.supports_inline_language_switch
    assert release.audio_langs == ["fr", "ja"]


# ── Le cas réel du flux ────────────────────────────────────────────────────
def test_le_swarm_l_emporte_sur_le_codec(preferences: Any) -> None:
    """Chiffres réels de *Chainsmoker Cat* S01E07.

    L'AV1 est objectivement le meilleur encodage — quatre fois plus léger —,
    mais avec 26 seeders contre 82 il démarre moins bien. En P2P, la source
    par défaut doit être celle qui **se lit**.
    """
    av1 = make_release(codec=VideoCodec.AV1, seeders=26, size_mb=247)
    h265 = make_release(codec=VideoCodec.H265, seeders=35, size_mb=259)
    h264 = make_release(codec=VideoCodec.H264, seeders=82, size_mb=969)

    selection = select_sources([av1, h265, h264], preferences)
    assert selection.default is not None
    assert selection.default.release is h264
    assert selection.default.is_default is True
    assert len(selection.alternatives) == 2


def test_une_source_sans_seeders_est_declassee(preferences: Any) -> None:
    """Sans plancher, on servirait par défaut une source impossible à lire."""
    morte = make_release(resolution=Resolution.R_1080P, seeders=1)
    vivante = make_release(resolution=Resolution.R_720P, seeders=120)

    selection = select_sources([morte, vivante], preferences)
    assert selection.default is not None
    assert selection.default.release is vivante
    assert "1 source" in selection.alternatives[0].reason


def test_une_source_moribonde_reste_proposee(preferences: Any) -> None:
    """Déclassée, jamais masquée : l'utilisateur garde le choix."""
    morte = make_release(seeders=0)
    selection = select_sources([morte], preferences)
    assert selection.default is not None
    assert selection.default.release is morte
    assert selection.default.swarm_health == "poor"


# ── Langue ─────────────────────────────────────────────────────────────────
def test_la_langue_prime_sur_la_resolution(preferences: Any) -> None:
    """Regarder en japonais quand on a demandé du français est un échec.

    Un 720p au lieu d'un 1080p n'est qu'une gêne : les poids reflètent cet
    écart d'importance.
    """
    preferences.preferred_langs = ["vf"]
    vf_720 = make_release(
        resolution=Resolution.R_720P, language=LanguageKind.VF, audio=["fr"], seeders=40
    )
    vostfr_1080 = make_release(
        resolution=Resolution.R_1080P, language=LanguageKind.SUBFRENCH, seeders=40
    )
    selection = select_sources([vostfr_1080, vf_720], preferences)
    assert selection.default is not None
    assert selection.default.release is vf_720


def test_multi_satisfait_toutes_les_preferences(preferences: Any) -> None:
    """Un MULTi contient VF et VOSTFR : il ne peut pas être « la mauvaise langue »."""
    multi = make_release(language=LanguageKind.MULTI, seeders=40)
    for langue in (["vostfr"], ["vf"]):
        preferences.preferred_langs = langue
        assert score_release(multi, preferences).score > 0
        assert "même fichier" in score_release(multi, preferences).reason


def test_bascule_de_langue_sans_retelechargement(preferences: Any) -> None:
    """La distinction que le lecteur doit absolument faire.

    Sur un MULTi, changer de langue est une bascule de piste locale ; sur un
    SUBFRENCH, c'est un autre torrent à télécharger.
    """
    multi = make_release(language=LanguageKind.MULTI)
    subfrench = make_release(language=LanguageKind.SUBFRENCH)
    assert multi.supports_inline_language_switch is True
    assert subfrench.supports_inline_language_switch is False


# ── Préférences de qualité ─────────────────────────────────────────────────
def test_un_compte_regle_en_720p_recoit_du_720p(preferences: Any) -> None:
    preferences.preferred_resolutions = ["720p", "1080p"]
    p1080 = make_release(resolution=Resolution.R_1080P, seeders=50)
    p720 = make_release(resolution=Resolution.R_720P, seeders=50)
    selection = select_sources([p1080, p720], preferences)
    assert selection.default is not None
    assert selection.default.release is p720


def test_mode_economie_de_donnees(preferences: Any) -> None:
    preferences.data_saver = True
    p1080 = make_release(resolution=Resolution.R_1080P, seeders=60)
    p720 = make_release(resolution=Resolution.R_720P, seeders=60)
    selection = select_sources([p1080, p720], preferences)
    assert selection.default is not None
    assert selection.default.release is p720


def test_limite_de_taille_respectee(preferences: Any) -> None:
    preferences.max_file_size_mb = 800
    lourd = make_release(size_mb=4_200, seeders=90)
    leger = make_release(size_mb=600, seeders=40)
    selection = select_sources([lourd, leger], preferences)
    assert selection.default is not None
    assert selection.default.release is leger


def test_aucune_source_ne_fait_pas_planter(preferences: Any) -> None:
    selection = select_sources([], preferences)
    assert selection.default is None
    assert selection.all_sources == []


# ── Présentation ───────────────────────────────────────────────────────────
def test_groupement_par_resolution_decroissante(preferences: Any) -> None:
    sources = [
        make_release(resolution=Resolution.R_720P),
        make_release(resolution=Resolution.R_1080P),
        make_release(resolution=Resolution.R_1080P, codec=VideoCodec.AV1),
    ]
    groups = group_for_player(select_sources(sources, preferences))
    assert list(groups) == ["1080p", "720p"]
    assert len(groups["1080p"]) == 2


@pytest.mark.parametrize(
    ("seeders", "attendu"),
    [(0, "poor"), (4, "poor"), (5, "fair"), (20, "good"), (100, "excellent")],
)
def test_libelles_de_sante_du_swarm(seeders: int, attendu: str) -> None:
    assert make_release(seeders=seeders).swarm_health == attendu
