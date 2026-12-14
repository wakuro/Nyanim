"""Référentiel des genres TMDB.

TMDB rend ses genres traduits dans la langue demandée — c'est donc lui qui
fournit le libellé français, et non une table écrite à la main qui dériverait
au fil de ses révisions.

Ne restent ici que les deux informations qu'une réponse ``fr-FR`` ne porte
pas : un **identifiant stable** pour la base, et le nom anglais. Les
identifiants numériques de TMDB tiennent ce rôle depuis l'origine de son API
v3 ; s'en servir évite de reconstruire la table à chaque changement de
libellé.

Les deux jeux — séries et films — sont fusionnés : ils partagent leurs
identifiants sans jamais se contredire (16 vaut « Animation » des deux
côtés), et notre catalogue mélange les deux formes sous une seule fiche.
"""

from __future__ import annotations

from typing import Final

#: ``id TMDB -> (slug, nom anglais)``. Le slug est la clé d'unicité en base :
#: il ne doit jamais changer, sous peine de dupliquer un genre existant.
TMDB_GENRES: Final[dict[int, tuple[str, str]]] = {
    # Séries.
    10759: ("action-adventure", "Action & Adventure"),
    10762: ("kids", "Kids"),
    10763: ("news", "News"),
    10764: ("reality", "Reality"),
    10765: ("sci-fi-fantasy", "Sci-Fi & Fantasy"),
    10766: ("soap", "Soap"),
    10767: ("talk", "Talk"),
    10768: ("war-politics", "War & Politics"),
    # Films.
    28: ("action", "Action"),
    12: ("adventure", "Adventure"),
    14: ("fantasy", "Fantasy"),
    36: ("history", "History"),
    27: ("horror", "Horror"),
    10402: ("music", "Music"),
    10749: ("romance", "Romance"),
    878: ("science-fiction", "Science Fiction"),
    10770: ("tv-movie", "TV Movie"),
    53: ("thriller", "Thriller"),
    10752: ("war", "War"),
    # Communs aux deux.
    16: ("animation", "Animation"),
    35: ("comedy", "Comedy"),
    80: ("crime", "Crime"),
    99: ("documentary", "Documentary"),
    18: ("drama", "Drama"),
    10751: ("family", "Family"),
    9648: ("mystery", "Mystery"),
    37: ("western", "Western"),
}

#: L'identifiant TMDB du genre « Animation ». Tout anime le porte, japonais
#: comme chinois : c'est le filtre qui écarte les talk-shows et les adaptations
#: en prises de vues réelles d'un même titre.
ANIMATION_ID: Final = 16


def slug_and_english(tmdb_id: int) -> tuple[str, str] | None:
    """Le couple ``(slug, nom anglais)`` d'un genre, ou ``None`` s'il est
    inconnu.

    Rendre ``None`` plutôt que d'inventer un slug : un genre que TMDB
    ajouterait après coup entrerait sinon en base sous un identifiant
    fabriqué, que la révision suivante de cette table dupliquerait.
    """
    return TMDB_GENRES.get(tmdb_id)
