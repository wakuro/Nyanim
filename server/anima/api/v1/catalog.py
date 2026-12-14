"""Catalogue : fiche unique par œuvre, et sélecteur de source du lecteur."""

from __future__ import annotations

import uuid
from typing import Annotated, Literal

from fastapi import APIRouter, HTTPException, Query, Response
from fastapi.responses import JSONResponse
from sqlalchemy import select

from anima.api.deps import (
    ArqDep,
    CacheDep,
    CurrentUser,
    OptionalUser,
    PreferencesDep,
    RateLimitDep,
    SessionDep,
    SettingsDep,
)
from anima.core.exceptions import ParseError, ServiceUnavailableError, StreamSourceUnavailableError
from anima.db.types import AnimeKind
from anima.integrations.tmdb import TmdbClient, TmdbImage
from anima.models.catalog import Anime, Episode
from anima.models.override import UserAnimeOverride, UserEpisodeOverride
from anima.models.user import UserPreferences
from anima.schemas.catalog import (
    AnimeCard,
    AnimeDetail,
    AnimeImagesOut,
    AnimeImportIn,
    AnimeOverrideIn,
    AnimeOverrideOut,
    AnimeSearchHit,
    AnimeWatchedIn,
    AnimeWatchedOut,
    EpisodeImagesOut,
    EpisodeOverrideIn,
    EpisodeOverrideOut,
    EpisodeSkipsOut,
    EpisodeSourcesResponse,
    EpisodeStreamOut,
    SkipSegmentOut,
    StreamChoices,
)
from anima.services import (
    discovery_service,
    episode_override_service,
    override_service,
    skip_service,
    watch_service,
)
from anima.services.catalog_service import CatalogService
from anima.services.media_store import MediaStore, MediaStoreError
from anima.services.stream_service import (
    FileSelectionRequiredError,
    SourcePreparationError,
    StreamPreparationError,
    StreamService,
)

router = APIRouter(tags=["catalog"])


def _media_store(settings: SettingsDep) -> MediaStore:
    return MediaStore(
        settings.media_root,
        base_url=settings.media_url_prefix,
        tmdb_image_url=settings.tmdb_image_url,
    )


async def _anime_or_404(session: SessionDep, anime_id: uuid.UUID) -> Anime:
    anime = await session.get(Anime, anime_id)
    if anime is None:
        raise HTTPException(404, "Œuvre inconnue.")
    return anime


async def _episode_or_404(session: SessionDep, episode_id: uuid.UUID) -> Episode:
    episode = await session.get(Episode, episode_id)
    if episode is None:
        raise HTTPException(404, "Épisode inconnu.")
    return episode


def _default_preferences() -> UserPreferences:
    """Préférences d'un visiteur non authentifié : 1080p VOSTFR."""
    return UserPreferences(
        preferred_langs=["vostfr", "vf"],
        preferred_resolutions=["1080p", "720p"],
        preferred_codecs=["h264", "h265", "av1"],
        min_seeders=5,
        data_saver=False,
        prefer_multi_audio=True,
        onboarding_completed=False,
    )


@router.get("/anime/cards", response_model=list[AnimeCard])
async def get_anime_cards(
    session: SessionDep,
    user: CurrentUser,
    response: Response,
    ids: Annotated[list[uuid.UUID], Query(min_length=1, max_length=50)],
) -> list[AnimeCard]:
    """Titres et visuels d'un lot, lus localement sans chargement des fiches complètes."""
    columns = [getattr(Anime, field) for field in AnimeCard.model_fields]
    rows = await session.execute(select(*columns).where(Anime.id.in_(ids)))
    cards = {row.id: AnimeCard.model_validate(row) for row in rows.mappings()}
    ordered = [cards[anime_id] for anime_id in dict.fromkeys(ids) if anime_id in cards]
    await override_service.decorate(session, user.id, ordered)
    response.headers["Cache-Control"] = "private, no-store"
    return ordered


@router.get("/anime/by-tmdb/{media_type}/{tmdb_id}", response_model=AnimeCard)
async def resolve_tmdb(
    media_type: Literal["tv", "movie"], tmdb_id: int, session: SessionDep, user: OptionalUser
) -> AnimeCard:
    """Retrouve une fiche déjà indexée par une instance, sans import ni recherche par titre."""
    movie = Anime.kind == AnimeKind.MOVIE
    rows = (
        await session.scalars(
            select(Anime)
            .where(Anime.tmdb_id == tmdb_id, movie if media_type == "movie" else ~movie)
            .limit(2)
        )
    ).all()
    if len(rows) != 1 or tmdb_id <= 0:
        raise HTTPException(404, "Correspondance introuvable ou ambiguë.")
    card = AnimeCard.model_validate(rows[0])
    await override_service.decorate(session, user.id if user else None, [card])
    return card


@router.get("/anime/{anime_id}", response_model=AnimeDetail)
async def get_anime(
    anime_id: uuid.UUID,
    session: SessionDep,
    user: OptionalUser,
    arq: ArqDep,
    compact: Annotated[bool, Query(description="Sans distribution ni source par défaut.")] = False,
) -> AnimeDetail:
    """Une œuvre = **une** fiche.

    Les 2 à 4 variantes de chaque épisode sont réduites à la seule source
    recommandée pour ce visiteur. Les autres restent accessibles via
    ``/episodes/{id}/sources``, uniquement quand il ouvre le sélecteur — la
    fiche n'a donc jamais à exposer la combinatoire.

    La file sert à compléter les fiches incomplètes en arrière-plan ; son
    absence ne dégrade que l'enrichissement, jamais la lecture.
    """
    prefs = (user.preferences if user else None) or _default_preferences()
    enqueue = arq.enqueue_job if arq is not None else None
    detail = await CatalogService(session, enqueue=enqueue).get_anime(
        anime_id, prefs=prefs, user_id=user.id if user else None, compact=compact
    )
    # La correction du compte se pose *après* le service : celui-ci répond
    # depuis le catalogue partagé, qui ne doit connaître personne.
    await override_service.decorate(session, user.id if user else None, [detail])
    await episode_override_service.decorate(session, user.id if user else None, detail.episodes)
    return detail


@router.get(
    "/episodes/{episode_id}/sources",
    response_model=EpisodeSourcesResponse,
    responses={
        404: {"description": "Épisode inconnu ou aucune source indexée (no_episode_sources)."},
        503: {
            "description": "Recherche en cours (episode_source_search_pending, Retry-After) "
            "ou indisponible (episode_source_search_unavailable)."
        },
    },
)
async def get_episode_sources(
    episode_id: uuid.UUID, session: SessionDep, user: OptionalUser, arq: ArqDep
) -> EpisodeSourcesResponse:
    """Toutes les variantes lisibles d'un épisode, classées.

    La réponse distingue deux choses que l'interface ne doit surtout pas
    confondre : ``inline_audio_tracks`` liste les langues accessibles par
    simple bascule de piste dans le fichier courant, tandis que
    ``languages_requiring_switch`` liste celles qui imposent de télécharger
    une autre source.
    """
    prefs = (user.preferences if user else None) or _default_preferences()
    return await CatalogService(session).get_episode_sources(
        episode_id,
        prefs=prefs,
        user_id=user.id if user else None,
        queue=arq,
        search_if_missing=True,
    )


@router.get(
    "/episodes/{episode_id}/stream",
    response_model=EpisodeStreamOut,
    responses={409: {"model": StreamChoices, "description": "Choix de fichier nécessaire"}},
)
async def get_episode_stream(
    episode_id: uuid.UUID,
    session: SessionDep,
    user: CurrentUser,
    settings: SettingsDep,
    limiter: RateLimitDep,
    release_id: Annotated[uuid.UUID | None, Query()] = None,
    file_index: Annotated[int | None, Query(ge=0, le=2**31 - 1)] = None,
    position: Annotated[float | None, Query(ge=0.0, le=1.0)] = None,
) -> EpisodeStreamOut | JSONResponse:
    """Prépare la lecture d'un épisode et renvoie une URL ouvrable.

    Le client ne reçoit jamais de lien ``magnet:`` à jouer : mpv ne sait pas
    les résoudre. La passerelle rejoint l'essaim, choisit le fichier vidéo,
    et l'expose en HTTP avec les requêtes ``Range`` — ce qui rend le
    déplacement dans la vidéo possible.

    Sans ``release_id``, on prend la source que le sélecteur a retenue pour
    les réglages du compte : c'est exactement celle que la fiche annonce.

    ``position`` dit où la lecture va commencer, en **fraction du fichier**
    et non en secondes — la passerelle ne connaît que sa taille en octets.
    Elle ne préchauffait que les deux extrémités, si bien que reprendre un
    épisode en son milieu tombait dans une zone que rien n'avait demandée :
    l'essaim ne s'y mettait qu'à l'ouverture de la connexion par mpv.

    **Authentifiée, contrairement au reste du catalogue.** Lire une fiche ne
    coûte qu'une requête ; préparer un flux fait rejoindre un essaim au NAS,
    y télécharger des gigaoctets et les servir. Laisser cette route ouverte
    revenait à offrir un téléchargeur BitTorrent public.
    """
    # Plafond volontairement large : changer de source ou relancer un épisode
    # sont des gestes normaux. Il ne borne que l'abus manifeste.
    await limiter.enforce(f"stream:{user.id}", limit=30, window_seconds=300)

    prefs = (user.preferences if user else None) or _default_preferences()
    sources = await CatalogService(session).get_episode_sources(
        episode_id, prefs=prefs, user_id=user.id if user else None
    )

    # Les variantes sont groupées par résolution pour l'affichage ; ici on ne
    # veut qu'une liste plate.
    every_source = [s for group in sources.sources_by_resolution.values() for s in group]

    if release_id is not None:
        chosen = next((s for s in every_source if s.id == release_id), None)
        if chosen is None:
            raise StreamSourceUnavailableError("Cette source n'existe plus pour cet épisode.")
    else:
        chosen = sources.default_source or (every_source[0] if every_source else None)

    if chosen is None:
        raise HTTPException(409, "Aucune source lisible n'est disponible pour cet épisode.")

    try:
        prepared = await StreamService(settings).prepare(
            chosen.magnet_uri,
            position=position,
            season=sources.season_number,
            episode=sources.episode_number,
            absolute=sources.absolute_number,
            file_index=file_index,
        )
    except FileSelectionRequiredError as exc:
        return JSONResponse(
            status_code=409, content={"files": exc.files, "release_id": str(chosen.id)}
        )
    except SourcePreparationError as exc:
        raise StreamSourceUnavailableError(str(exc)) from exc
    except StreamPreparationError as exc:
        raise ServiceUnavailableError(str(exc)) from exc

    return EpisodeStreamOut(**prepared)  # type: ignore[arg-type]


@router.get("/anime", response_model=list[AnimeCard])
async def search_anime(
    session: SessionDep,
    user: OptionalUser,
    q: Annotated[str, Query(min_length=1, max_length=100)],
    limit: Annotated[int, Query(ge=1, le=50)] = 24,
    offset: Annotated[int, Query(ge=0, le=5_000)] = 0,
) -> list[AnimeCard]:
    cards = await CatalogService(session).search(q, limit=limit, offset=offset)
    await override_service.decorate(session, user.id if user else None, cards)
    return cards


@router.get("/search", response_model=list[AnimeSearchHit])
async def search_everywhere(
    session: SessionDep,
    settings: SettingsDep,
    user: OptionalUser,
    q: Annotated[str, Query(min_length=2, max_length=100)],
    limit: Annotated[int, Query(ge=1, le=50)] = 24,
) -> list[AnimeSearchHit]:
    """Cherche au catalogue **et** chez TMDB.

    Route distincte de ``GET /api/anime`` plutôt qu'un paramètre : celle-ci
    peut rendre des œuvres sans identifiant chez nous, ce qu'un ``AnimeCard``
    ne sait pas représenter. Les deux formes ne devaient pas cohabiter sous
    la même URL.
    """
    tmdb = (
        TmdbClient(api_key=settings.tmdb_api_key, api_url=settings.tmdb_api_url)
        if settings.tmdb_api_key
        else None
    )
    hits = await discovery_service.search(session, q, tmdb, limit=limit)
    await override_service.decorate_search(session, user.id if user else None, hits)
    return hits


@router.post("/anime/import", response_model=AnimeCard, status_code=201)
async def import_anime(
    payload: AnimeImportIn,
    session: SessionDep,
    settings: SettingsDep,
    arq: ArqDep,
) -> AnimeCard:
    """Fait entrer au catalogue une œuvre trouvée par la recherche.

    Appelé au moment d'ouvrir la fiche, jamais avant : importer les vingt
    résultats d'une recherche remplirait la base de ce que personne n'a
    demandé. L'ouverture, elle, est un choix.

    La réponse arrive dès la fiche TMDB écrite — épisodes et liens suivent en
    arrière-plan. Attendre ici tiendrait le clic plusieurs dizaines de
    secondes pour un écran qui, de toute façon, sait se remplir en direct.
    """
    if not settings.tmdb_api_key:
        raise HTTPException(503, "L'import d'œuvres est indisponible.")

    tmdb = TmdbClient(api_key=settings.tmdb_api_key, api_url=settings.tmdb_api_url)
    try:
        anime_id = await discovery_service.import_from_tmdb(
            session,
            settings,
            tmdb,
            payload.tmdb_id,
            media_type=payload.media_type,
            arq=arq,
        )
    except LookupError as exc:
        raise HTTPException(404, str(exc)) from exc
    except ParseError as exc:
        raise HTTPException(422, str(exc)) from exc

    anime = await session.get(Anime, anime_id)
    if anime is None:  # pragma: no cover - l'import vient de l'écrire
        raise HTTPException(500, "L'œuvre importée est introuvable.")
    return AnimeCard.model_validate(anime)


# Rendu explicite : la dépendance n'est utilisée que pour les routes
# authentifiées et ne doit pas rendre le catalogue privé.
_ = PreferencesDep


# ─────────────────────────────────────────────────────────────────────────
# Corrections manuelles d'une fiche
# ─────────────────────────────────────────────────────────────────────────
@router.get("/anime/{anime_id}/images", response_model=AnimeImagesOut)
async def get_anime_images(
    anime_id: uuid.UUID, session: SessionDep, settings: SettingsDep, user: CurrentUser
) -> AnimeImagesOut:
    """Toutes les illustrations connues d'une œuvre, à proposer au choix.

    Rendues depuis ce qu'on a rangé à l'ingestion, jamais rappelées à TMDB :
    ouvrir un sélecteur d'affiches ne doit pas dépendre d'un tiers joignable
    à l'instant du clic.
    """
    anime = await _anime_or_404(session, anime_id)
    correction = await override_service.get(session, user.id, anime_id)
    return override_service.images_of(anime, _media_store(settings), override=correction)


@router.patch("/anime/{anime_id}/override", response_model=AnimeOverrideOut)
async def patch_anime_override(
    anime_id: uuid.UUID,
    payload: AnimeOverrideIn,
    session: SessionDep,
    settings: SettingsDep,
    user: CurrentUser,
) -> AnimeOverrideOut:
    """Corrige une fiche pour ce compte, et rapatrie l'image retenue."""
    await _anime_or_404(session, anime_id)
    try:
        correction = await override_service.upsert(
            session, user.id, anime_id, payload, store=_media_store(settings)
        )
    except MediaStoreError as exc:
        # 502 et non 500 : notre code va bien, c'est la source de l'image qui
        # n'a pas répondu. Réessayer a du sens, et le message le dit.
        raise HTTPException(502, str(exc)) from exc

    await session.commit()
    return _override_out(anime_id, correction)


def _override_out(anime_id: uuid.UUID, correction: UserAnimeOverride | None) -> AnimeOverrideOut:
    """Ce qui reste corrigé — rien, quand la ligne a disparu."""
    if correction is None:
        return AnimeOverrideOut(anime_id=anime_id)
    result = AnimeOverrideOut.model_validate(correction)
    result.average_score = override_service.score_on_ten(result.average_score)
    return result


@router.get("/anime/{anime_id}/override", response_model=AnimeOverrideOut)
async def get_anime_override(
    anime_id: uuid.UUID, session: SessionDep, user: CurrentUser
) -> AnimeOverrideOut:
    """Ce que ce compte a corrigé sur cette fiche, et rien d'autre.

    L'éditeur en a besoin pour distinguer un champ **corrigé** d'un champ qui
    vient du catalogue : sans cette distinction, rouvrir la boîte de dialogue
    et enregistrer transformerait toute la fiche de TMDB en corrections
    manuelles, qu'aucune resynchronisation ne pourrait plus rafraîchir.
    """
    await _anime_or_404(session, anime_id)
    return _override_out(anime_id, await override_service.get(session, user.id, anime_id))


@router.delete("/anime/{anime_id}/override", response_model=AnimeOverrideOut)
async def delete_anime_override(
    anime_id: uuid.UUID, session: SessionDep, user: CurrentUser
) -> AnimeOverrideOut:
    """Restaure la fiche d'origine : la couche de correction disparaît."""
    await _anime_or_404(session, anime_id)
    await override_service.clear(session, user.id, anime_id)
    await session.commit()
    return AnimeOverrideOut(anime_id=anime_id)


# ─────────────────────────────────────────────────────────────────────────
# Corrections manuelles d'un épisode
# ─────────────────────────────────────────────────────────────────────────
#: Délai accordé à TMDB pour lister les vignettes d'un épisode. Court : sans
#: réponse, le sélecteur s'ouvre quand même, avec la vignette en place et
#: les bannières de l'œuvre.
_EPISODE_IMAGES_TIMEOUT = 6.0


@router.get("/episodes/{episode_id}/images", response_model=EpisodeImagesOut)
async def get_episode_images(
    episode_id: uuid.UUID, session: SessionDep, settings: SettingsDep, user: CurrentUser
) -> EpisodeImagesOut:
    """Les vignettes proposées pour un épisode.

    Contrairement aux affiches, elles sont demandées à TMDB à l'instant :
    les ranger toutes à l'ingestion coûterait un appel par épisode du
    catalogue. Un TMDB injoignable n'empêche pas d'ouvrir le sélecteur.
    """
    episode = await _episode_or_404(session, episode_id)
    anime = await _anime_or_404(session, episode.anime_id)

    stills: list[TmdbImage] = []
    # Jamais pour un film : TMDB range films et séries sous des identifiants
    # indépendants, et le même nombre y désigne une autre œuvre.
    if (
        settings.tmdb_api_key
        and anime.tmdb_id is not None
        and discovery_service.media_type_of(anime) == "tv"
    ):
        tmdb = TmdbClient(
            api_key=settings.tmdb_api_key,
            api_url=settings.tmdb_api_url,
            timeout=_EPISODE_IMAGES_TIMEOUT,
        )
        stills = await tmdb.get_episode_images(
            anime.tmdb_id, episode.season_number, episode.episode_number
        )

    correction = await episode_override_service.get(session, user.id, episode_id)
    return episode_override_service.images_of(
        episode, anime, _media_store(settings), stills=stills, override=correction
    )


def _episode_override_out(
    episode_id: uuid.UUID, correction: UserEpisodeOverride | None
) -> EpisodeOverrideOut:
    if correction is None:
        return EpisodeOverrideOut(episode_id=episode_id)
    return EpisodeOverrideOut.model_validate(correction)


@router.get("/episodes/{episode_id}/override", response_model=EpisodeOverrideOut)
async def get_episode_override(
    episode_id: uuid.UUID, session: SessionDep, user: CurrentUser
) -> EpisodeOverrideOut:
    """Ce que ce compte a corrigé sur cet épisode, et rien d'autre."""
    await _episode_or_404(session, episode_id)
    return _episode_override_out(
        episode_id, await episode_override_service.get(session, user.id, episode_id)
    )


@router.patch("/episodes/{episode_id}/override", response_model=EpisodeOverrideOut)
async def patch_episode_override(
    episode_id: uuid.UUID,
    payload: EpisodeOverrideIn,
    session: SessionDep,
    settings: SettingsDep,
    user: CurrentUser,
) -> EpisodeOverrideOut:
    """Corrige un épisode pour ce compte, et rapatrie la vignette retenue."""
    await _episode_or_404(session, episode_id)
    try:
        correction = await episode_override_service.upsert(
            session, user.id, episode_id, payload, store=_media_store(settings)
        )
    except MediaStoreError as exc:
        raise HTTPException(502, str(exc)) from exc

    await session.commit()
    return _episode_override_out(episode_id, correction)


@router.delete("/episodes/{episode_id}/override", response_model=EpisodeOverrideOut)
async def delete_episode_override(
    episode_id: uuid.UUID, session: SessionDep, user: CurrentUser
) -> EpisodeOverrideOut:
    """Restaure l'épisode d'origine."""
    await _episode_or_404(session, episode_id)
    await episode_override_service.clear(session, user.id, episode_id)
    await session.commit()
    return EpisodeOverrideOut(episode_id=episode_id)


@router.post("/anime/{anime_id}/watched", response_model=AnimeWatchedOut)
async def set_anime_watched(
    anime_id: uuid.UUID,
    payload: AnimeWatchedIn,
    session: SessionDep,
    user: CurrentUser,
) -> AnimeWatchedOut:
    """Marque toute l'œuvre vue — ou la démarque entièrement.

    Écriture serveur autoritaire, et non un lot poussé par la
    synchronisation : celle-ci traite « terminé » comme un drapeau collant, ce
    qui rendrait le démarquage impossible. Voir :mod:`anima.services.watch_service`.
    """
    await _anime_or_404(session, anime_id)
    resultat = await watch_service.set_watched(
        session,
        user.id,
        anime_id,
        watched=payload.watched,
        season_number=payload.season_number,
    )
    await session.commit()
    return resultat


@router.get("/episodes/{episode_id}/skips", response_model=EpisodeSkipsOut)
async def get_episode_skips(
    episode_id: uuid.UUID, session: SessionDep, cache: CacheDep
) -> EpisodeSkipsOut:
    """Les bornes du générique de début et de fin, si on les connaît.

    Le fichier prime — le lecteur lit d'abord ses chapitres, exacts pour ce
    fichier-là. Cette route ne sert qu'ensuite, pour la majorité des releases
    qui n'en ont aucun.

    Réponse vide plutôt qu'un 404 : ne rien savoir sauter est l'état normal
    d'un épisode, pas une ressource absente.
    """
    ligne = (
        await session.execute(
            select(Episode.episode_number, Episode.duration_seconds, Anime.mal_id)
            .join(Anime, Episode.anime_id == Anime.id)
            .where(Episode.id == episode_id)
        )
    ).first()
    if ligne is None:
        raise HTTPException(404, "Épisode inconnu.")

    numero, duree, mal_id = ligne
    if mal_id is None:
        return EpisodeSkipsOut(episode_id=episode_id)

    cle = f"skips:{mal_id}:{numero}"
    connu = await cache.get_json(cle)
    if isinstance(connu, list):
        # Revalidé et non déballé tel quel : ce qui sort de Redis a été écrit
        # par une version de ce code, pas forcément celle-ci.
        return EpisodeSkipsOut(
            episode_id=episode_id,
            segments=[SkipSegmentOut.model_validate(s) for s in connu],
        )

    segments = await skip_service.fetch(mal_id, numero, episode_length=int(duree or 0))
    charge = [{"kind": s.kind, "start": s.start, "end": s.end} for s in segments]
    await cache.set_json(
        cle,
        charge,
        ttl=skip_service.CACHE_TTL if charge else skip_service.CACHE_TTL_ABSENT,
    )
    return EpisodeSkipsOut(
        episode_id=episode_id,
        segments=[SkipSegmentOut(kind=s.kind, start=s.start, end=s.end) for s in segments],
    )
