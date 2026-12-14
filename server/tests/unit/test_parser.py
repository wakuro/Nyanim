"""Analyse des titres et regroupement du catalogue.

L'assertion centrale de ce fichier est le cœur du produit : sur le flux réel,
**75 releases doivent produire 35 épisodes et 32 œuvres**. Toute régression
qui ferait remonter ces nombres signifierait des fiches en double dans le
catalogue ; toute régression qui les ferait baisser signifierait des œuvres
fusionnées à tort — le défaut le plus visible des deux, puisque l'utilisateur
verrait les épisodes d'une série sous le titre d'une autre.
"""

from __future__ import annotations

import collections
import xml.etree.ElementTree as ET

import pytest

from anima.db.types import LanguageKind, Resolution, SourcePlatform, VideoCodec
from anima.ingestion.normalize import (
    is_technical_tag,
    normalize_title,
    parse_size_to_bytes,
)
from anima.ingestion.parser import ParseError, default_parser


def _titles(xml: str) -> list[str]:
    return [
        item.findtext("title") or ""
        for item in ET.fromstring(xml).findall(".//item")  # noqa: S314
    ]


# ── L'assertion qui compte ─────────────────────────────────────────────────
def test_le_flux_reel_se_regroupe_en_35_episodes_et_32_oeuvres(nyaa_feed_xml: str) -> None:
    titles = _titles(nyaa_feed_xml)
    parsed = [default_parser.parse(t) for t in titles]

    works = {p.grouping_key for p in parsed}
    episodes = {(p.grouping_key, p.effective_season, p.effective_episode) for p in parsed}

    assert len(titles) == 75
    assert len(episodes) == 35, "le regroupement par épisode a changé"
    assert len(works) == 32, "le regroupement par œuvre a changé"


def test_tous_les_titres_du_flux_sont_analysables(nyaa_feed_xml: str) -> None:
    for title in _titles(nyaa_feed_xml):
        parsed = default_parser.parse(title)
        assert parsed.work_title, title
        assert parsed.resolution is not Resolution.UNKNOWN, title
        assert parsed.language_kind is not LanguageKind.UNKNOWN, title


def test_chaque_episode_a_entre_une_et_quatre_variantes(nyaa_feed_xml: str) -> None:
    parsed = [default_parser.parse(t) for t in _titles(nyaa_feed_xml)]
    counts = collections.Counter(
        (p.grouping_key, p.effective_season, p.effective_episode) for p in parsed
    )
    assert set(counts.values()) <= {1, 2, 3, 4}
    # La médiane observée est de 2 : 1080p + 720p.
    assert collections.Counter(counts.values()).most_common(1)[0][0] == 2


# ── Cas particuliers réellement présents dans le flux ──────────────────────
def test_sxxexx() -> None:
    p = default_parser.parse(
        "The Worlds Strongest Rearguard S01E09 SUBFRENCH 1080p CR WEB-DL "
        "AAC2.0 x264-Tsundere-Raws (VOSTFR, Sekai Saikyou no Kouei Meikyuukoku "
        "no Shinjin Tansakusha)"
    )
    assert p.work_title == "The Worlds Strongest Rearguard"
    assert (p.season_number, p.episode_number) == (1, 9)
    assert p.resolution is Resolution.R_1080P
    assert p.video_codec is VideoCodec.H264
    assert p.source_platform is SourcePlatform.CRUNCHYROLL
    assert p.language_kind is LanguageKind.SUBFRENCH
    assert p.synonyms == ["Sekai Saikyou no Kouei Meikyuukoku no Shinjin Tansakusha"]
    assert p.release_group == "Tsundere-Raws"


def test_numerotation_absolue_detective_conan() -> None:
    """« EP1211 » n'indique ni saison ni numéro relatif."""
    p = default_parser.parse(
        "Detective Conan EP1211 SUBFRENCH 1080p ADN WEB-DL AAC2.0 "
        "x264-Tsundere-Raws (VOSTFR, Case Closed, Meitantei Conan, Detektiv Conan)"
    )
    assert p.work_title == "Detective Conan"
    assert p.absolute_number == 1211
    assert p.episode_number is None
    assert p.source_platform is SourcePlatform.ADN
    assert "Case Closed" in p.synonyms


def test_film_millesime() -> None:
    p = default_parser.parse(
        "Mobile Suit Gundam Hathaway (2021) MULTi 1080p NF WEB-DL DDP5.1 "
        "AV1-Tsundere-Raws (VF, FRENCH, SUBFRENCH, VOSTFR, Kidou Senshi Gundam "
        "Senkou no Hathaway)"
    )
    assert p.is_movie is True
    assert p.year == 2021
    assert p.work_title == "Mobile Suit Gundam Hathaway"
    assert p.video_codec is VideoCodec.AV1


@pytest.mark.parametrize(
    ("tags", "audio", "subs"),
    [("", [], []), (" (VF)", ["fr"], []), (" (VOSTFR)", ["ja"], ["fr"])],
)
def test_multi_exige_des_indications_de_langue(
    tags: str, audio: list[str], subs: list[str]
) -> None:
    p = default_parser.parse(f"Exemple S01E07 MULTi 1080p x264-Tsundere-Raws{tags}")
    assert (p.audio_langs, p.sub_langs) == (audio, subs)


@pytest.mark.parametrize("tags", ["French Subs", "FRENCH SUBS", "(French Subs)", "Subs FR"])
def test_multi_french_subs_n_est_pas_une_vf(tags: str) -> None:
    title = f"Exemple S01E07 MULTi 1080p {tags}"
    p = default_parser.parse(title)
    assert (p.audio_langs, p.sub_langs) == (["ja"], ["fr"])
    assert default_parser.multi_tracks(title) == (["ja"], ["fr"])
    assert not p.synonyms


def test_multi_expose_deux_pistes_audio() -> None:
    """MULTi n'est pas « une autre langue » mais un conteneur multi-pistes.

    C'est cette information qui permet au lecteur de basculer en français
    sans retélécharger quoi que ce soit.
    """
    p = default_parser.parse(
        "Chainsmoker Cat S01E07 MULTi 1080p NF WEB-DL AAC2.0 x264-Tsundere-Raws "
        "(READNFO, VF, FRENCH, SUBFRENCH, VOSTFR, Yani Neko)"
    )
    assert p.language_kind is LanguageKind.MULTI
    assert set(p.audio_langs) == {"fr", "ja"}
    assert p.sub_langs == ["fr"]
    assert "readnfo" in p.flags


def test_subfrench_n_a_qu_une_piste_audio() -> None:
    p = default_parser.parse(
        "Iron Wok Jan S01E09 SUBFRENCH 1080p CR WEB-DL AAC2.0 "
        "x264-Tsundere-Raws (VOSTFR, Tetsunabe no Jan)"
    )
    assert p.audio_langs == ["ja"]
    assert p.sub_langs == ["fr"]


def test_900p_est_reconnu(nyaa_feed_xml: str) -> None:
    """Le flux contient bien du 900p — une hauteur non standard."""
    p = default_parser.parse(
        "Jaadugar A Witch in Mongolia S01E10 SUBFRENCH 900p CR WEB-DL AAC2.0 "
        "H.264-Tsundere-Raws (READNFO, VOSTFR, Tenmaku no Jaadugar)"
    )
    # Rangé avec la classe standard inférieure : le sélecteur de source ne
    # doit jamais le considérer comme meilleur qu'il ne l'est.
    assert p.resolution is Resolution.R_720P
    assert any("900p" in t for t in _titles(nyaa_feed_xml))


def test_multi_subs_n_est_pas_un_synonyme() -> None:
    """Régression : « Multi Subs » apparaît dans plusieurs œuvres sans rapport.

    Traité comme un synonyme, il ferait converger RILAKKUMA et HELL MODE vers
    une seule fiche — une fusion erronée, bien plus grave qu'un doublon.
    """
    a = default_parser.parse(
        "RILAKKUMA S01E22 SUBFRENCH 720p ADN WEB-DL AAC2.0 x264-Tsundere-Raws (VOSTFR, Multi Subs)"
    )
    b = default_parser.parse(
        "HELL MODE The Hardcore Gamer Dominates in Another World with Garbage "
        "Balancing S02E09 SUBFRENCH 1080p ADN WEB-DL AAC2.0 "
        "x264-Tsundere-Raws (VOSTFR, Multi Subs)"
    )
    assert "Multi Subs" not in a.synonyms
    assert "Multi Subs" not in b.synonyms
    assert a.grouping_key != b.grouping_key


def test_x264_et_h264_sont_le_meme_codec() -> None:
    """Sans normalisation, la même release paraîtrait exister en deux versions."""
    a = default_parser.parse("Foo S01E01 SUBFRENCH 1080p CR WEB-DL AAC2.0 x264-Grp (VOSTFR)")
    b = default_parser.parse("Foo S01E01 SUBFRENCH 1080p CR WEB-DL AAC2.0 H.264-Grp (VOSTFR)")
    assert a.video_codec is b.video_codec is VideoCodec.H264


def test_titre_vide_est_refuse() -> None:
    with pytest.raises(ParseError):
        default_parser.parse("   ")


# ── Normalisation ──────────────────────────────────────────────────────────
@pytest.mark.parametrize(
    ("gauche", "droite"),
    [
        ("The World's Strongest Rearguard", "the worlds strongest rearguard"),
        ("Mushoku Tensei 3rd Season", "Mushoku Tensei"),
        ("Détective Conan", "detective conan"),
        ("You and I Are Polar Opposites Season 2", "You and I Are Polar Opposites"),
    ],
)
def test_titres_equivalents_convergent(gauche: str, droite: str) -> None:
    assert normalize_title(gauche) == normalize_title(droite)


def test_normalisation_ne_vide_jamais_un_titre() -> None:
    """Un titre entièrement composé de mots vides ne doit pas devenir "".

    Sinon toutes ces œuvres partageraient la même clé et fusionneraient.
    """
    assert normalize_title("The Season") != ""


@pytest.mark.parametrize(
    ("tag", "attendu"),
    [
        ("Multi Subs", True),
        ("VOSTFR", True),
        ("Dual Audio", True),
        ("Yani Neko", False),
        ("Case Closed", False),
    ],
)
def test_detection_des_mentions_techniques(tag: str, attendu: bool) -> None:
    assert is_technical_tag(tag) is attendu


@pytest.mark.parametrize(
    ("texte", "octets"),
    [
        ("1.3 GiB", int(1.3 * 1024**3)),
        ("707.8 MiB", int(707.8 * 1024**2)),
        ("247.5 MiB", int(247.5 * 1024**2)),
        ("", 0),
        ("n/a", 0),
    ],
)
def test_conversion_des_tailles(texte: str, octets: int) -> None:
    assert parse_size_to_bytes(texte) == octets


# ── Crochets en tête de titre ──────────────────────────────────────────────
def test_le_groupe_en_prefixe_est_reconnu() -> None:
    """« [Judas] » et consorts nomment l'auteur de la release."""
    p = default_parser.parse("[Judas] Grand Blue Dreaming - S02E09 [1080p][HEVC x265]")
    assert p.release_group == "Judas"
    assert p.work_title == "Grand Blue Dreaming"
    assert (p.season_number, p.episode_number) == (2, 9)


@pytest.mark.parametrize(
    "prefixe",
    ["1080p", "VOSTFR", "x265", "BluRay", "AAC", "1A2B3C4D"],
)
def test_un_crochet_technique_n_est_pas_un_groupe(prefixe: str) -> None:
    """Une mention technique en tête ne doit pas passer pour un auteur.

    L'erreur coûte deux fois : le groupe devient « 1080p », et le marqueur
    disparaît du titre avant que l'analyse technique ne le lise — la release
    finirait en résolution inconnue, donc jamais proposée par le sélecteur.
    """
    p = default_parser.parse(f"[{prefixe}] Grand Blue Dreaming - S02E09 1080p x264")
    assert p.release_group != prefixe
    assert p.work_title == "Grand Blue Dreaming"


def test_un_crochet_technique_en_tete_laisse_lire_la_resolution() -> None:
    p = default_parser.parse("[1080p] Grand Blue Dreaming - S02E09 x264")
    assert p.resolution is Resolution.R_1080P


def test_un_film_prefixe_d_une_mention_technique_garde_son_titre() -> None:
    """Sans marqueur d'épisode, la coupe au premier jeton technique
    tombait dans le crochet de tête et ne laissait qu'un « [ »."""
    p = default_parser.parse("[1080p] Kimi no Na wa VOSTFR")
    assert p.work_title == "Kimi no Na wa"
    assert p.resolution is Resolution.R_1080P


def test_le_numero_en_fin_de_titre_est_detecte() -> None:
    """« Titre - 09 » sans rien derrière : la fin de chaîne vaut une espace."""
    p = default_parser.parse("[Judas] Grand Blue Dreaming - 09")
    assert p.work_title == "Grand Blue Dreaming"
    assert p.episode_number == 9
    assert p.release_group == "Judas"
