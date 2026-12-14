"""Où commencent et finissent générique de début et de fin.

Deux sources, et l'ordre compte
-------------------------------
Le fichier lui-même est la meilleure : beaucoup de releases embarquent des
chapitres nommés (« Opening », « ED », « Intro »), et ces bornes-là sont
exactes à l'image près puisqu'elles décrivent *ce fichier*. Le client les lit
directement dans mpv ; le serveur n'a rien à en dire.

Reste tout le reste — la majorité des raws, qui n'ont aucun chapitre. Pour
celles-là, AniSkip publie des bornes proposées et votées par des gens qui ont
regardé l'épisode. C'est ce que ce module interroge.

Pourquoi passer par le serveur
------------------------------
Trois raisons, dans l'ordre d'importance : le cache est partagé — deux
appareils qui regardent la même série n'interrogent le service qu'une fois ;
la correspondance MAL vit déjà ici ; et un service tiers qui change de forme
se corrige alors à un seul endroit.

Ce que ces bornes ne sont pas
-----------------------------
Exactes. AniSkip est indexé par identifiant MAL et **numéro d'épisode de
cette entrée** : sur une œuvre dont les saisons partagent un même
identifiant, la numérotation dérive. On rend donc ce qu'on trouve, et
l'interface propose — elle n'impose jamais un saut.
"""

from __future__ import annotations

import logging
from dataclasses import dataclass

import httpx

logger = logging.getLogger(__name__)

_ANISKIP = "https://api.aniskip.com/v2/skip-times"

#: Les bornes d'un épisode ne changent plus une fois votées : un jour de
#: cache est court, comparé à la durée de vie de la donnée.
CACHE_TTL = 86_400

#: Un épisode sans bornes connues est le cas le plus fréquent. Le mémoriser
#: aussi — moins longtemps, la base d'AniSkip se remplit — évite de rappeler
#: le service à chaque ouverture d'une œuvre qu'il ne connaît pas.
CACHE_TTL_ABSENT = 3_600

_TYPES = ("op", "ed")


@dataclass(slots=True)
class SkipSegment:
    """Un passage qu'on peut sauter."""

    kind: str
    start: float
    end: float


async def fetch(
    mal_id: int,
    episode_number: int,
    *,
    episode_length: int = 0,
    client: httpx.AsyncClient | None = None,
) -> list[SkipSegment]:
    """Interroge AniSkip. Rend une liste vide plutôt que de lever.

    Un générique qu'on ne sait pas sauter n'est pas une panne : c'est le cas
    ordinaire. Faire échouer l'ouverture d'un épisode pour cela serait
    disproportionné — d'où le silence, journalisé mais sans conséquence.
    """
    ferme = client is None
    client = client or httpx.AsyncClient(timeout=8)
    try:
        reponse = await client.get(
            f"{_ANISKIP}/{mal_id}/{episode_number}",
            # Une liste de couples et non un dictionnaire : `types` apparaît
            # deux fois, ce qu'un dictionnaire ne sait pas exprimer.
            params=httpx.QueryParams(
                [*[("types", t) for t in _TYPES], ("episodeLength", str(episode_length))]
            ),
            headers={"accept": "application/json"},
        )
        if reponse.status_code == 404:
            return []
        if reponse.status_code != 200:
            logger.info("skip.http", extra={"status": reponse.status_code})
            return []
        charge = reponse.json()
    except (httpx.HTTPError, ValueError) as exc:
        logger.info("skip.unreachable", extra={"error": str(exc)})
        return []
    finally:
        if ferme:
            await client.aclose()

    return _parse(charge)


def _parse(charge: object) -> list[SkipSegment]:
    """Extrait les bornes d'une réponse dont on ne garantit rien.

    Un service tiers change de forme sans prévenir ; une réponse qu'on lit
    sans la vérifier est une exception à retardement dans le lecteur.
    """
    if not isinstance(charge, dict) or not charge.get("found"):
        return []
    resultats = charge.get("results")
    if not isinstance(resultats, list):
        return []

    segments: list[SkipSegment] = []
    for entree in resultats:
        if not isinstance(entree, dict):
            continue
        kind = entree.get("skipType")
        bornes = entree.get("interval")
        if kind not in _TYPES or not isinstance(bornes, dict):
            continue
        debut, fin = bornes.get("startTime"), bornes.get("endTime")
        if not isinstance(debut, int | float) or not isinstance(fin, int | float):
            continue
        # Un intervalle nul ou inversé ne décrit rien de sautable, et ferait
        # apparaître un bouton qui n'avance à rien.
        if fin - debut < 1:
            continue
        segments.append(SkipSegment(kind=kind, start=float(debut), end=float(fin)))

    segments.sort(key=lambda s: s.start)
    return segments
