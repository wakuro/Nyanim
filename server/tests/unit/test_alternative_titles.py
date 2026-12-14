"""Le nom sous lequel les groupes publient.

Les sources d'une œuvre restaient introuvables alors qu'elles existaient sur
Nyaa. La cause n'était pas la recherche mais le nom cherché : ``title_romaji``
ne contient pas de romaji. Quand l'original est en kanji, ce champ reçoit le
titre anglais faute de mieux — si bien que les trois noms essayés
(``canonical_title``, ``title_romaji``, ``title_english``) n'en faisaient
qu'un, en anglais, quand les groupes publient « Tensei Shitara Slime Datta
Ken ».

TMDB connaît ce nom : il le range dans ``alternative_titles``, avec un
``type`` explicite. Ces mesures fixent qu'il en ressort, et en tête.
"""

from __future__ import annotations

from typing import Any

from anima.ingestion.normalize import is_latin_script
from anima.integrations.tmdb import (
    _alternative_titles,
    _media_from_detail_node,
    _movie_node_as_tv,
)

# Extrait réel de la réponse TMDB pour l'œuvre citée.
NOMS_TMDB: dict[str, Any] = {
    "results": [
        {"iso_3166_1": "US", "title": "That Time I Got Reincarnated as a Slime", "type": ""},
        {"iso_3166_1": "JP", "title": "転生したらスライムだった件", "type": ""},
        {"iso_3166_1": "JP", "title": "Tensei shitara Slime Datta Ken", "type": "Romaji"},
        {"iso_3166_1": "JP", "title": "TenSura", "type": "Romaji (Short)"},
        {"iso_3166_1": "JP", "title": "転スラ", "type": "Nickname"},
    ]
}


def test_le_romaji_passe_devant() -> None:
    noms = _alternative_titles({"alternative_titles": NOMS_TMDB})

    # C'est le nom que porte la publication : le chercher en second ferait
    # dépendre la trouvaille du plafond de requêtes.
    assert noms[0] == "Tensei shitara Slime Datta Ken"
    assert "TenSura" in noms


def test_les_noms_en_kanji_sont_ecartes() -> None:
    noms = _alternative_titles({"alternative_titles": NOMS_TMDB})

    # Nyaa indexe en caractères latins : chercher « 転スラ » consommerait une
    # requête pour ne rien remonter.
    assert "転生したらスライムだった件" not in noms
    assert "転スラ" not in noms


def test_les_doublons_de_casse_ne_comptent_qu_une_fois() -> None:
    noms = _alternative_titles(
        {
            "alternative_titles": {
                "results": [
                    {"iso_3166_1": "JP", "title": "Tensei Slime", "type": "Romaji"},
                    {"iso_3166_1": "US", "title": "tensei slime", "type": ""},
                ]
            }
        }
    )
    assert noms == ["Tensei Slime"]


def test_les_noms_alternatifs_ne_deviennent_pas_des_alias() -> None:
    """La distinction qui a coûté une régression.

    Un alias ne désigne qu'une œuvre : ``normalized_title`` est unique sur
    toute la table. Or TMDB liste le nom de la franchise sur *chacune* de ses
    entrées — le film « Tears of the Azure Sea » porte lui aussi « Tensei
    Shitara Slime Datta Ken ». En faire un alias donnait au film le nom de la
    série, et avec lui les épisodes que ce nom désigne.

    Ils restent donc hors de ``all_titles``, qui alimente les alias, et vivent
    dans ``alt_titles``, qui n'alimente que la recherche.
    """
    node = {
        "id": 82684,
        "name": "That Time I Got Reincarnated as a Slime",
        "original_name": "転生したらスライムだった件",
        "alternative_titles": NOMS_TMDB,
    }
    media = _media_from_detail_node(node)

    assert "Tensei shitara Slime Datta Ken" in media.alt_titles
    assert "Tensei shitara Slime Datta Ken" not in media.all_titles
    assert "Tensei shitara Slime Datta Ken" not in media.synonyms


def test_le_film_range_ses_noms_sous_une_autre_cle() -> None:
    # TMDB nomme la liste ``titles`` pour un film et ``results`` pour une
    # série ; sans normalisation, les films n'auraient aucun nom alternatif.
    node = {
        "id": 1,
        "title": "Un film",
        "alternative_titles": {"titles": [{"title": "Eiga no Namae", "type": "Romaji"}]},
    }
    adapte = _movie_node_as_tv(node)
    assert _alternative_titles(adapte) == ["Eiga no Namae"]


def test_l_alphabet_latin_se_reconnait_malgre_quelques_kanji() -> None:
    # Un suffixe japonais ne doit pas disqualifier un nom par ailleurs
    # parfaitement cherchable.
    assert is_latin_script("Re:Zero kara Hajimeru Isekai Seikatsu 2nd Season 中編")
    assert not is_latin_script("転生したらスライムだった件")
    assert not is_latin_script("   ")
