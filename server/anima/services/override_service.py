"""Lecture et écriture des corrections manuelles d'une fiche.

La correction vit dans sa propre table (voir :mod:`anima.models.override`) ;
ce module est la couture entre les deux : il la pose sur le catalogue à la
lecture, et la range à l'écriture.

Une correction ne modifie jamais le catalogue
---------------------------------------------
Les fonctions de ce module travaillent sur les schémas de **réponse**, pas
sur les entités SQLAlchemy. Écrire dans l'entité paraîtrait plus simple, et
c'est un piège : la session est en écriture, une entité modifiée serait
committée au premier ``flush`` venu, et le catalogue partagé porterait
soudain la correction d'un seul compte.
"""

from __future__ import annotations

import uuid
from collections.abc import Iterable, Sequence
from typing import Any

import httpx
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from anima.integrations.tmdb import backdrop_rank
from anima.models.catalog import Anime
from anima.models.override import FIELDS, UserAnimeOverride
from anima.schemas.catalog import (
    AnimeDetail,
    AnimeImageOut,
    AnimeImagesOut,
    AnimeOverrideIn,
    AnimeSearchHit,
    GenreOut,
    HomeCard,
)
from anima.services.media_store import MediaStore

#: Qualité des miniatures du sélecteur. Une affiche en 342 px de large pèse
#: une trentaine de kilo-octets là où l'original en fait trois mille : on ne
#: choisit pas une image en la téléchargeant en pleine résolution.
_THUMB_QUALITY = {"poster": "w342", "backdrop": "w780", "logo": "w300", "still": "w300"}


async def for_user(
    session: AsyncSession, user_id: uuid.UUID | None, anime_ids: Iterable[uuid.UUID]
) -> dict[uuid.UUID, UserAnimeOverride]:
    """Les corrections d'un compte pour un lot d'œuvres.

    Un lot et non une par une : l'accueil affiche une centaine de vignettes,
    et une requête par vignette est exactement le genre de détail qui rend
    une page lente sans qu'aucun profil ne le montre.
    """
    ids = [i for i in anime_ids if i is not None]
    if user_id is None or not ids:
        return {}

    rows = (
        (
            await session.execute(
                select(UserAnimeOverride).where(
                    UserAnimeOverride.user_id == user_id,
                    UserAnimeOverride.anime_id.in_(ids),
                )
            )
        )
        .scalars()
        .all()
    )
    return {row.anime_id: row for row in rows}


#: Champs qui portent le même nom des deux côtés. La correction s'y recopie
#: telle quelle, quand la réponse possède le champ — une vignette n'a pas
#: tout ce qu'a une fiche, et poser un champ absent ferait lever Pydantic.
_DIRECTS = (
    "tagline",
    "kind",
    "status",
    "season_year",
    "season_name",
    "number_of_episodes",
    "studios",
    "color_hex",
    "cover_image_url",
    "banner_image_url",
    "logo_image_url",
)


def score_on_ten(value: float | None) -> float | None:
    # Les anciens éditeurs permettaient encore de saisir une note sur cent.
    return value / 10 if value is not None and value > 10 else value


def apply_to(card: Any, override: UserAnimeOverride) -> None:
    """Pose une correction sur une réponse déjà construite."""
    if override.title:
        # Le titre corrigé remplace **toutes** les variantes de langue. Ne
        # remplacer que le canonique laisserait resurgir l'ancien nom partout
        # où l'affichage préfère le français ou le romaji — c'est-à-dire à
        # peu près partout.
        for champ in ("canonical_title", "title_fr", "title_romaji", "title_english", "title"):
            if hasattr(card, champ):
                setattr(card, champ, override.title)

    if override.synopsis:
        # La fiche expose `synopsis`, la vignette `synopsis_fr` : deux noms
        # pour la même chose, hérités de deux schémas écrits à des moments
        # différents. On écrit dans celui qui existe, plutôt que de choisir
        # et de laisser l'autre muet.
        for champ in ("synopsis", "synopsis_fr"):
            if hasattr(card, champ):
                setattr(card, champ, override.synopsis)

    if override.average_score is not None and hasattr(card, "average_score"):
        card.average_score = score_on_ten(override.average_score)
    if isinstance(card, HomeCard) and override.episode_run_time is not None:
        card.duration_minutes = override.episode_run_time
    if (
        isinstance(card, (HomeCard, AnimeDetail))
        and override.banner_image_url
        and override.banner_image_url != card.banner_image_url
    ):
        card.banner_uhd = False
    for champ in _DIRECTS:
        valeur = getattr(override, champ)
        if valeur is not None and hasattr(card, champ):
            setattr(card, champ, valeur)

    # La durée est un entier chez nous, une liste chez TMDB : une série peut
    # y annoncer plusieurs formats. Corriger à la main, c'est en imposer un.
    if override.episode_run_time is not None and hasattr(card, "episode_run_time"):
        card.episode_run_time = [override.episode_run_time]

    # `last_air_date` est la seule date que la fiche expose ; la date de
    # début n'y a pas de place, et l'inventer ferait diverger le schéma des
    # réponses selon qu'une correction existe ou non.
    if override.end_date is not None and hasattr(card, "last_air_date"):
        card.last_air_date = override.end_date

    if override.genres is not None and hasattr(card, "genres"):
        # Les genres du catalogue sont une relation partagée : on ne la
        # réécrit pas, on la remplace dans la réponse. Le slug est dérivé du
        # libellé — il ne sert qu'aux liens de navigation, et un genre
        # inventé à la main n'a de toute façon pas de page.
        card.genres = [GenreOut(slug=_slug(nom), name_fr=nom) for nom in override.genres if nom]


def _slug(libelle: str) -> str:
    return "-".join(libelle.lower().split())


async def decorate(session: AsyncSession, user_id: uuid.UUID | None, cards: Sequence[Any]) -> None:
    """Pose les corrections d'un compte sur un lot de réponses."""
    if user_id is None or not cards:
        return
    par_anime = await for_user(session, user_id, [c.id for c in cards if c.id is not None])
    if not par_anime:
        return
    changed = {
        c.id
        for c in cards
        if isinstance(c, (HomeCard, AnimeDetail))
        and c.id in par_anime
        and par_anime[c.id].banner_image_url
    }
    custom_uhd = set()
    if changed:
        for anime in (await session.scalars(select(Anime).where(Anime.id.in_(changed)))).all():
            if any(
                img["kind"] == "backdrop"
                and backdrop_rank(img)[0] == -1
                and MediaStore.is_copy_of(par_anime[anime.id].banner_image_url, img["path"])
                for img in variants_of(anime)
            ):
                custom_uhd.add(anime.id)
    for card in cards:
        correction = par_anime.get(card.id)
        if correction is not None:
            apply_to(card, correction)
            if isinstance(card, (HomeCard, AnimeDetail)) and card.id in changed:
                card.banner_uhd = card.id in custom_uhd


async def decorate_search(
    session: AsyncSession, user_id: uuid.UUID | None, hits: Sequence[AnimeSearchHit]
) -> None:
    corrections = await for_user(session, user_id, (hit.anime_id for hit in hits if hit.anime_id))
    for hit in hits:
        if hit.anime_id and (correction := corrections.get(hit.anime_id)) is not None:
            apply_to(hit, correction)
            if correction.season_year is not None:
                hit.year = correction.season_year


def best_banner(anime: Anime) -> tuple[str | None, bool]:
    current = anime.banner_image_url
    if current and not current.startswith("https://image.tmdb.org/t/p/"):
        return current, False
    best = min(
        (
            img
            for img in variants_of(anime)
            if img["kind"] == "backdrop"
            and img["path"].startswith("/")
            and backdrop_rank(img)[0] <= 0
        ),
        key=backdrop_rank,
        default=None,
    )
    if best is None:
        return current, False
    return "https://image.tmdb.org/t/p/original" + best["path"], backdrop_rank(best)[0] == -1


def images_of(
    anime: Anime, store: MediaStore, *, override: UserAnimeOverride | None
) -> AnimeImagesOut:
    """Toutes les illustrations connues d'une œuvre, prêtes à être choisies.

    Les vignettes viennent de TMDB, les URLs retenues de chez nous : c'est
    la seule combinaison qui rende le sélecteur léger sans rendre le choix
    fragile.
    """
    banner, _ = best_banner(anime)
    courantes = {
        "poster": (override.cover_image_url if override else None) or anime.cover_image_url,
        "backdrop": (override.banner_image_url if override else None) or banner,
        "logo": (override.logo_image_url if override else None) or anime.logo_image_url,
    }
    variantes = [
        variante(entree, store, courante=courantes.get(entree["kind"]))
        for entree in variants_of(anime)
    ]

    return AnimeImagesOut(
        anime_id=anime.id,
        images=variantes,
        cover_image_url=courantes["poster"],
        banner_image_url=courantes["backdrop"],
        logo_image_url=courantes["logo"],
        # Ce que « restaurer » remettra. L'interface s'en sert pour griser le
        # bouton quand il n'y a rien à restaurer, plutôt que de proposer un
        # geste sans effet.
        default_cover_image_url=anime.cover_image_url,
        default_banner_image_url=banner,
        default_logo_image_url=anime.logo_image_url,
    )


def variants_of(anime: Anime) -> list[dict[str, Any]]:
    """Les variantes rangées à l'ingestion, revalidées.

    ``extra`` est un JSONB : typé ``object`` côté SQLAlchemy, et donc rien
    de ce qu'on y range n'est garanti. On revalide, comme pour toute donnée
    venue d'un stockage sans schéma.
    """
    brut = (anime.extra or {}).get("images")
    if not isinstance(brut, list):
        return []
    return [
        entree
        for entree in brut
        if isinstance(entree, dict)
        and isinstance(entree.get("path"), str)
        and entree.get("kind") in ("poster", "backdrop", "logo")
    ]


def variante(entree: dict[str, Any], store: MediaStore, *, courante: str | None) -> AnimeImageOut:
    """Une variante prête à être proposée, marquée si c'est celle en place."""
    chemin: str = entree["path"]
    kind: str = entree["kind"]
    return AnimeImageOut(
        kind=kind,
        path=chemin,
        thumb_url=store.source_url(chemin, quality=_THUMB_QUALITY[kind]),
        full_url=store.source_url(chemin),
        lang=entree.get("lang"),
        width=entree.get("width"),
        height=entree.get("height"),
        vote_average=entree.get("vote_average"),
        vote_count=entree.get("vote_count"),
        selected=store.is_copy_of(courante, chemin),
    )


async def get(
    session: AsyncSession, user_id: uuid.UUID, anime_id: uuid.UUID
) -> UserAnimeOverride | None:
    return (
        await session.execute(
            select(UserAnimeOverride).where(
                UserAnimeOverride.user_id == user_id,
                UserAnimeOverride.anime_id == anime_id,
            )
        )
    ).scalar_one_or_none()


async def upsert(
    session: AsyncSession,
    user_id: uuid.UUID,
    anime_id: uuid.UUID,
    payload: AnimeOverrideIn,
    *,
    store: MediaStore,
    client: httpx.AsyncClient | None = None,
) -> UserAnimeOverride | None:
    """Applique une correction, et rapatrie les images qu'elle retient.

    Rend ``None`` quand il ne reste plus rien à corriger : restaurer champ
    par champ finit par vider la ligne, et une ligne vide n'est plus qu'une
    jointure à payer à chaque lecture du catalogue.
    """
    correction = await get(session, user_id, anime_id)
    if correction is None:
        correction = UserAnimeOverride(user_id=user_id, anime_id=anime_id)
        session.add(correction)

    for champ in payload.reset:
        if champ in FIELDS:
            setattr(correction, champ, None)

    for champ in ("title", "synopsis", "tagline", "kind", "status", "season_name", "color_hex"):
        valeur = getattr(payload, champ)
        if valeur is not None:
            # Une chaîne vide vaut « rien à dire », pas « corrigé en vide » :
            # un champ qu'on efface doit rendre la main au catalogue, sinon
            # on ne pourrait plus jamais revenir en arrière sans passer par
            # la restauration complète.
            setattr(correction, champ, valeur.strip() or None)

    for champ in (
        "season_year",
        "start_date",
        "end_date",
        "number_of_episodes",
        "episode_run_time",
        "average_score",
    ):
        valeur = getattr(payload, champ)
        if valeur is not None:
            setattr(correction, champ, valeur)

    for champ in ("studios", "genres"):
        valeur = getattr(payload, champ)
        if valeur is not None:
            propre = [v.strip() for v in valeur if v.strip()]
            setattr(correction, champ, propre or None)

    # Le rapatriement se fait ici, pas au moment de l'affichage : choisir une
    # affiche est un geste rare et volontaire, l'afficher ne l'est pas.
    for champ, chemin in (
        ("cover_image_url", payload.cover_path),
        ("banner_image_url", payload.banner_path),
        ("logo_image_url", payload.logo_path),
    ):
        if chemin:
            setattr(correction, champ, await store.fetch(chemin, client=client))

    await session.flush()

    if correction.is_empty():
        await session.delete(correction)
        await session.flush()
        return None
    return correction


async def clear(session: AsyncSession, user_id: uuid.UUID, anime_id: uuid.UUID) -> None:
    """Restauration complète : la couche du dessus disparaît."""
    correction = await get(session, user_id, anime_id)
    if correction is not None:
        await session.delete(correction)
        await session.flush()
