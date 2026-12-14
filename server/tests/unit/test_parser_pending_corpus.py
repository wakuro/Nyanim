"""Les titres que le rapprochement n'a pas su résoudre en production.

Chaque cas vient de la table ``pending_matches`` du serveur, avec son nombre
d'occurrences réel. Ce ne sont donc pas des cas construits pour la
démonstration : ce sont exactement les releases que l'utilisateur retrouve à
la main sur Nyaa et que le catalogue ne lui montrait pas.

Le défaut commun tient à la coupe. Le titre d'œuvre est obtenu en coupant au
marqueur d'épisode ou au premier jeton technique, ce qui laissait derrière
lui des restes — crochet ouvert, « S01 », millésime — dont TMDB ne fait rien.
Interrogé avec « Fate Stay Night S01 MULTi 1080p ADN WEB-DL… », il ne répond
évidemment aucun candidat.
"""

from __future__ import annotations

import pytest

from anima.ingestion.parser import default_parser


@pytest.mark.parametrize(
    ("brut", "attendu"),
    [
        pytest.param(
            "LIAR GAME (2026) S01E22 SUBFRENCH 1080p CR WEB-DL AAC2.0 x264-Tsundere-Raws (VOSTFR)",
            "LIAR GAME",
            id="millesime-entre-parentheses",
        ),
        pytest.param(
            "[AnoZu] The Villager of Level 999 2026 S01E11 1080p CR WEB-DL "
            "AAC 2.0 H.264 | Lv999 no Murabito",
            "The Villager of Level 999",
            id="millesime-nu",
        ),
        pytest.param(
            "Fate Stay Night S01 MULTi 1080p ADN WEB-DL AAC2.0 "
            "x264-Tsundere-Raws (VF, FRENCH, SUBFRENCH, VOSTFR, Multi Subs, "
            "Fate Stay Night (2006))",
            "Fate Stay Night",
            id="lot-de-saison-sans-episode",
        ),
        pytest.param(
            "[FLE] Re ZERO Starting Life in Another World - S01 (BD 1080p HEVC FLAC) [Dual Audio]",
            "Re ZERO Starting Life in Another World",
            id="parenthese-technique-pendante",
        ),
        pytest.param(
            "[Judas] Youjo Senki (Saga of Tanya the Evil) (Season 01 + Movie) "
            "[BD 1080p][HEVC x265 10bit][Dual-Audio][Eng-Subs] (Batch)",
            "Youjo Senki",
            id="saison-et-crochet-pendant",
        ),
        pytest.param(
            "[SubsPlease] Hanazakari no Kimitachi e (01-12) (1080p) [Batch]",
            "Hanazakari no Kimitachi e",
            id="plage-d-episodes",
        ),
    ],
)
def test_le_titre_d_oeuvre_est_interrogeable(brut: str, attendu: str) -> None:
    assert default_parser.parse(brut).work_title == attendu


@pytest.mark.parametrize(
    ("brut", "synonyme"),
    [
        pytest.param(
            "[Yameii] Otomege Sekai wa Mob ni Kibishii Sekai Desu - 12 | "
            "Trapped in a Dating Sim - The World of Otome Games Is Tough for "
            "Mobs [English Dub] [WEB-DL 1080p] [6CEC53EC]",
            "Trapped in a Dating Sim - The World of Otome Games Is Tough for Mobs",
            id="barre-verticale-apres-l-episode",
        ),
        pytest.param(
            "[AnoZu] The Villager of Level 999 2026 S01E11 1080p CR WEB-DL "
            "AAC 2.0 H.264 | Lv999 no Murabito",
            "Lv999 no Murabito",
            id="barre-verticale-en-fin",
        ),
        pytest.param(
            "[Judas] Youjo Senki (Saga of Tanya the Evil) (Season 01 + Movie) "
            "[BD 1080p][HEVC x265 10bit][Dual-Audio][Eng-Subs] (Batch)",
            "Saga of Tanya the Evil",
            id="alias-entre-parentheses",
        ),
    ],
)
def test_les_noms_alternatifs_deviennent_des_synonymes(brut: str, synonyme: str) -> None:
    # TMDB indexe l'un **ou** l'autre de ces noms, jamais les deux accolés :
    # perdre l'alternative, c'est perdre le rapprochement une fois sur deux.
    assert synonyme in default_parser.parse(brut).synonyms


def test_un_lot_de_saison_n_est_pas_pris_pour_un_film() -> None:
    """« S01 » sans numéro d'épisode reste une saison.

    Le millésime cité parmi les synonymes — « Fate Stay Night (2006) » —
    déclenchait le motif film, qui coupait le titre au millésime et emportait
    donc toute la ligne technique avec lui.
    """
    p = default_parser.parse(
        "Fate Stay Night S01 MULTi 1080p ADN WEB-DL AAC2.0 "
        "x264-Tsundere-Raws (VF, FRENCH, SUBFRENCH, VOSTFR, Multi Subs, "
        "Fate Stay Night (2006))"
    )
    assert p.is_movie is False
    assert p.season_number == 1


def test_aucun_reste_de_ponctuation_dans_les_titres_du_corpus() -> None:
    """Garde-fou général : un titre ne finit pas sur un signe ouvrant.

    C'est la signature du défaut d'origine, toutes causes confondues.
    """
    corpus = [
        "MOBILE SUIT GUNDAM HATHAWAY The Sorcery of Nymph Circe (2026) MULTi "
        "1080p NF WEB-DL DDP5.1 x264-Tsundere-Raws (VF, FRENCH, VOSTFR)",
        "[Erai-raws] Crowned in a Hundred Days - 21 (CA) "
        "[480p CR WEB-DL AVC AAC][MultiSub][266B3E62]",
        "[PMR] Re ZERO Starting Life in Another World Season 3 "
        "(BD Remux 1080p AVC FLAC E-AC-3) [Dual Audio]",
        "[ok] Gekijouban Youjo Senki - Saga of Tanya the Evil the Movie - [Multi-Subs] [1080p].mkv",
        "[Anipakku] Re:ZERO kara Hajimeru Isekai Seikatsu (S03) Part 1 "
        "[WEB 1080p x265 DDP][DUAL][PT-BR]",
    ]
    for brut in corpus:
        titre = default_parser.parse(brut).work_title
        assert titre, f"titre vide pour « {brut} »"
        assert not titre.endswith(("(", "[", "-", ".", ",", "|")), (
            f"reste de découpe dans « {titre} »"
        )
