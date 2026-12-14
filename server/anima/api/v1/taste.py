"""Goûts déclarés : les œuvres qui servent de repère aux recommandations."""

from __future__ import annotations

from typing import Annotated

from fastapi import APIRouter, HTTPException, Query

from anima.api.deps import ArqDep, CurrentUser, SessionDep, SettingsDep
from anima.core.exceptions import ParseError
from anima.db.types import TasteSentiment
from anima.integrations.tmdb import TmdbClient
from anima.models.catalog import Anime
from anima.schemas.catalog import (
    AnimeCard,
    TastePickIn,
    TasteSelectionIn,
    TasteSelectionOut,
    TasteSuggestion,
)
from anima.services import discovery_service
from anima.services.taste_service import TasteService

router = APIRouter(prefix="/me/taste", tags=["taste"])

#: Cinq de chaque côté. Assez pour dessiner un goût, assez peu pour que la
#: saisie reste un plaisir plutôt qu'un formulaire.
MAX_PER_SIDE = 5


@router.get("/search", response_model=list[TasteSuggestion])
async def search_taste(
    session: SessionDep,
    settings: SettingsDep,
    user: CurrentUser,
    q: Annotated[str, Query(min_length=2, max_length=120)],
) -> list[TasteSuggestion]:
    """Cherche une œuvre à citer, au catalogue comme sur TMDB.

    Se limiter au catalogue reviendrait à demander « citez ce que vous aimez
    parmi ce que nous avons ingesté récemment » — le profil de goût serait
    alors dessiné par notre couverture plutôt que par le vôtre.
    """
    _ = user
    tmdb = (
        TmdbClient(api_key=settings.tmdb_api_key, api_url=settings.tmdb_api_url)
        if settings.tmdb_api_key
        else None
    )
    return await TasteService(session).suggest(q, tmdb)


@router.post("/pick", response_model=AnimeCard, status_code=201)
async def pick_taste(
    payload: TastePickIn,
    session: SessionDep,
    settings: SettingsDep,
    user: CurrentUser,
    arq: ArqDep,
) -> AnimeCard:
    """Fait entrer au catalogue une œuvre citée mais pas encore connue.

    Citer une œuvre est le meilleur signal qu'on puisse recevoir : la
    personne dit qu'elle compte pour elle. On l'importe donc pour de bon —
    fiche TMDB tout de suite, puis épisodes et liens en arrière-plan — plutôt
    que de retenir un simple identifiant qui ne donnerait rien à regarder.
    """
    _ = user
    if not settings.tmdb_api_key:
        raise HTTPException(503, "L'import d'œuvres est indisponible.")

    tmdb = TmdbClient(api_key=settings.tmdb_api_key, api_url=settings.tmdb_api_url)
    try:
        # Même chemin que l'import déclenché par la recherche : citer une
        # œuvre et l'ouvrir doivent produire exactement la même fiche.
        anime_id = await discovery_service.import_from_tmdb(
            session, settings, tmdb, payload.tmdb_id, arq=arq
        )
    except LookupError as exc:
        raise HTTPException(404, str(exc)) from exc
    except ParseError as exc:
        raise HTTPException(422, str(exc)) from exc

    anime = await session.get(Anime, anime_id)
    if anime is None:  # pragma: no cover - l'import vient de l'écrire
        raise HTTPException(500, "L'œuvre importée est introuvable.")
    return AnimeCard.model_validate(anime)


@router.get("", response_model=TasteSelectionOut)
async def get_taste(user: CurrentUser, session: SessionDep) -> TasteSelectionOut:
    selections = await TasteService(session).selections(user.id)
    return TasteSelectionOut(
        loved=[AnimeCard.model_validate(a) for a in selections[TasteSentiment.LOVED]],
        disliked=[AnimeCard.model_validate(a) for a in selections[TasteSentiment.DISLIKED]],
    )


@router.put("", response_model=TasteSelectionOut)
async def set_taste(
    payload: TasteSelectionIn, user: CurrentUser, session: SessionDep
) -> TasteSelectionOut:
    """Remplace la sélection complète.

    Un remplacement et non une fusion : l'écran d'édition montre l'état
    entier, donc en retirer une œuvre doit la retirer du profil.

    Les œuvres rejetées restent facultatives. Exiger cinq titres détestés
    pour ouvrir un compte transformerait une mise en route en corvée, alors
    que les seuls « j'aime » suffisent déjà à orienter les recommandations.
    """
    if len(payload.loved) > MAX_PER_SIDE or len(payload.disliked) > MAX_PER_SIDE:
        raise HTTPException(422, "Cinq œuvres au maximum de chaque côté.")

    service = TasteService(session)
    await service.replace(user.id, loved=list(payload.loved), disliked=list(payload.disliked))
    await session.commit()

    selections = await service.selections(user.id)
    return TasteSelectionOut(
        loved=[AnimeCard.model_validate(a) for a in selections[TasteSentiment.LOVED]],
        disliked=[AnimeCard.model_validate(a) for a in selections[TasteSentiment.DISLIKED]],
    )
