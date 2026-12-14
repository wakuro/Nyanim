"""Heure de diffusion d'une œuvre, déduite de ses sorties passées.

TMDB ne donne qu'une **date** de diffusion, jamais une heure. Nyaa, lui,
horodate chaque publication à la minute — mais quelques minutes après la
diffusion réelle, le temps de l'encodage et de la mise en ligne. Les deux mis
ensemble donnent l'heure que l'utilisateur attend : « 14 h », et non
« 14 h 03 », « 14 h 07 » ou « 14 h 12 » selon l'épisode qu'on regarde.

Le calcul repose sur deux choix, tous deux dictés par la nature du retard.

La **médiane** plutôt que la moyenne : une republication tardive, un
correctif posté le lendemain, et une moyenne se déplace de plusieurs heures.
La médiane, elle, ne bouge pas tant que la moitié des relevés reste groupée.

Un arrondi **vers le bas**, jamais au plus proche : le retard de Nyaa est à
sens unique. Un épisode diffusé à 14 h ne peut pas apparaître à 13 h 55, donc
14 h 05 se lit 14 h — alors qu'un arrondi au plus proche donnerait 14 h pour
13 h 50 comme pour 14 h 10, et se tromperait une fois sur deux.
"""

from __future__ import annotations

from datetime import datetime, time, timedelta

#: Granularité de l'arrondi. Les grilles japonaises placent leurs cases à
#: l'heure ou à la demie ; descendre plus fin ne ferait que ré-exposer le
#: retard qu'on cherche justement à gommer.
SLOT = timedelta(minutes=30)

#: Nombre de relevés en deçà duquel on préfère ne rien affirmer. Deux points
#: suffisent à donner une médiane, mais pas à distinguer une habitude d'un
#: hasard.
MIN_SAMPLES = 3

#: Fenêtre, en jours, pendant laquelle une publication compte encore comme
#: celle de la diffusion. Un jour et non quelques heures : TMDB ne donne que
#: des *dates*, sans heure ni fuseau, alors qu'un passage à 14 h JST tombe la
#: veille en UTC. Compter en heures depuis un minuit fictif écarterait des
#: relevés parfaitement valides.
MAX_LAG_DAYS = 1


def estimate_broadcast_time(
    published: list[datetime], *, air_dates: list[datetime] | None = None
) -> time | None:
    """L'heure à laquelle cette œuvre paraît, ou ``None`` si on l'ignore.

    ``published`` : les horodatages de publication observés, en UTC.
    ``air_dates`` : les dates de diffusion connues, quand elles existent ;
    elles servent uniquement à écarter les publications trop tardives pour
    représenter une diffusion.
    """
    retenus = _within_lag(published, air_dates)
    if len(retenus) < MIN_SAMPLES:
        return None

    minutes = sorted(stamp.hour * 60 + stamp.minute for stamp in retenus)
    median = _circular_median(minutes)
    floored = int(median // (SLOT.seconds // 60) * (SLOT.seconds // 60))
    return time(hour=(floored // 60) % 24, minute=floored % 60)


def _within_lag(
    published: list[datetime], air_dates: list[datetime] | None
) -> list[datetime]:
    """Écarte les publications trop éloignées de leur diffusion."""
    if not air_dates:
        return list(published)

    jours = {d.date() for d in air_dates}
    retenus = [
        stamp
        for stamp in published
        # Une publication compte si elle tombe le jour de diffusion ou dans
        # la fenêtre qui suit : un lot du surlendemain n'apprend rien.
        if any(
            (stamp - timedelta(days=decalage)).date() in jours
            for decalage in range(MAX_LAG_DAYS + 1)
        )
    ]
    # Tout écarter reviendrait à ne rien conclure alors qu'on tient des
    # relevés : mieux vaut les garder tous que d'en garder zéro.
    return retenus or list(published)


def _circular_median(minutes: list[int]) -> int:
    """Médiane sur un cadran de 24 h.

    Une médiane ordinaire se trompe autour de minuit : des relevés à 23 h 50
    et 00 h 10 donneraient midi, l'exact opposé. On cherche donc la rotation
    du cadran qui resserre le plus les valeurs avant de médianiser.
    """
    if not minutes:
        raise ValueError("Aucun relevé.")
    if len(minutes) == 1:
        return minutes[0]

    jour = 24 * 60
    meilleur_decalage = 0
    meilleure_etendue = jour
    for pivot in minutes:
        tournes = sorted((m - pivot) % jour for m in minutes)
        etendue = tournes[-1] - tournes[0]
        if etendue < meilleure_etendue:
            meilleure_etendue = etendue
            meilleur_decalage = pivot

    tournes = sorted((m - meilleur_decalage) % jour for m in minutes)
    milieu = tournes[len(tournes) // 2]
    return (milieu + meilleur_decalage) % jour
