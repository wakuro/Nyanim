"""Schémas du catalogue, de la page d'accueil et du sélecteur de source."""

from __future__ import annotations

import uuid
from datetime import date, datetime

from pydantic import BaseModel, ConfigDict, Field


class GenreOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    slug: str
    name_fr: str


class VoiceActorOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    name: str
    image_url: str | None = None
    #: Code langue de la prestation (« ja », « en »…). Presque toujours
    #: japonais — TMDB fournit quasiment aucune voix française.
    language: str


class CharacterOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    name: str
    image_url: str | None = None
    #: MAIN | SUPPORTING | BACKGROUND.
    role: str
    voice_actors: list[VoiceActorOut] = Field(default_factory=list)


class TasteSelectionIn(BaseModel):
    """Les œuvres de référence d'un utilisateur.

    ``disliked`` peut rester vide : le rejet est facultatif, et les seuls
    « j'aime » suffisent à orienter les recommandations.
    """

    loved: list[uuid.UUID] = Field(default_factory=list)
    disliked: list[uuid.UUID] = Field(default_factory=list)


class TasteSelectionOut(BaseModel):
    """La sélection, en vignettes complètes.

    Renvoyer des identifiants nus obligerait le client à les résoudre un par
    un pour afficher un titre et une affiche — or l'écran de modification les
    montre tous, et rien ne garantit qu'ils soient encore en cache local.
    """

    loved: list[AnimeCard] = Field(default_factory=list)
    disliked: list[AnimeCard] = Field(default_factory=list)


class TasteSuggestion(BaseModel):
    """Une œuvre proposée à la saisie du goût, cataloguée ou non.

    Limiter la recherche au catalogue local serait demander « citez cinq
    œuvres que vous aimez, parmi celles que nous connaissons déjà » — or ce
    que le serveur a ingéré dépend de ce qui a été publié ces derniers jours,
    pas de ce que la personne a vu dans sa vie. On interroge donc TMDB, et
    ``anime_id`` dit simplement si l'œuvre est déjà chez nous.
    """

    tmdb_id: int
    title: str
    year: int | None = None
    cover_image_url: str | None = None
    #: Renseigné quand l'œuvre est déjà au catalogue ; sinon il faut
    #: l'importer avant de pouvoir la citer.
    anime_id: uuid.UUID | None = None


class TastePickIn(BaseModel):
    tmdb_id: int


class AnimeSearchHit(BaseModel):
    """Un résultat de recherche, catalogué ou seulement connu de TMDB.

    Les deux origines partagent volontairement une seule forme : l'interface
    ne devrait pas trier ses résultats selon ce que notre ingestion a
    rencontré cette semaine. ``anime_id`` est la seule différence visible —
    renseigné, la fiche s'ouvre ; nul, il faut d'abord importer l'œuvre,
    ce que fait ``POST /api/anime/import``.
    """

    anime_id: uuid.UUID | None = None
    tmdb_id: int | None = None
    #: « tv » ou « movie » : indispensable pour importer, TMDB rangeant les
    #: deux sous des identifiants indépendants.
    media_type: str = "tv"
    title: str
    #: Variante qui a déterminé le classement, même si le titre affiché est traduit.
    matched_title: str | None = None
    title_romaji: str | None = None
    year: int | None = None
    cover_image_url: str | None = None
    banner_image_url: str | None = None
    logo_image_url: str | None = None
    color_hex: str | None = None
    kind: str = "tv"
    status: str | None = None
    average_score: float | None = None


class AnimeImportIn(BaseModel):
    tmdb_id: int
    media_type: str = "tv"


class StreamFile(BaseModel):
    index: int = Field(ge=0, strict=True)
    name: str = Field(min_length=1, max_length=1024)
    length: int = Field(gt=0, strict=True)


class StreamChoices(BaseModel):
    release_id: uuid.UUID | None = None
    files: list[StreamFile] = Field(min_length=1, max_length=4096)


class EpisodeStreamOut(BaseModel):
    """Une URL que le lecteur peut ouvrir telle quelle.

    Pas un lien ``magnet:`` : mpv ne sait pas les résoudre. La passerelle a
    déjà rejoint l'essaim quand cette réponse arrive, et l'URL est signée
    pour une durée limitée.
    """

    url: str
    info_hash: str
    file_name: str | None = None
    size_bytes: int | None = None
    #: Horodatage Unix au-delà duquel l'URL cesse d'être acceptée.
    expires_at: int


class AnimeCard(BaseModel):
    """Vignette : le strict nécessaire pour une grille, rien de plus."""

    model_config = ConfigDict(from_attributes=True)

    id: uuid.UUID
    tmdb_id: int | None = None
    canonical_title: str
    title_romaji: str | None = None
    #: Titre francais quand TMDB en connait un. L'app le prefere a tout le
    #: reste ; nul, elle retombe sur le romaji comme avant.
    title_fr: str | None = None
    cover_image_url: str | None = None
    # Le carrousel de la page d'accueil se peint sur le bandeau, jamais sur
    # l'affiche : une image 2:3 étirée en pleine largeur se voit tout de
    # suite. La vignette porte donc les deux images.
    banner_image_url: str | None = None
    logo_image_url: str | None = None
    color_hex: str | None = None
    kind: str
    status: str
    season_year: int | None = None
    average_score: float | None = None
    #: Horodatage UTC exact du prochain épisode — ``None`` hors diffusion.
    #: Alimente le planning de simulcast ; voir ``GET /api/simulcast``.
    next_airing_at: datetime | None = None
    next_airing_episode: int | None = None


class SeasonOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    season_number: int
    title: str | None = None
    episode_count: int | None = None


class SourceOut(BaseModel):
    """Une variante lisible d'un épisode."""

    model_config = ConfigDict(from_attributes=True)

    id: uuid.UUID
    info_hash: str
    magnet_uri: str
    resolution: str
    video_codec: str
    audio_codec: str
    language_kind: str
    #: Pistes présentes **dans le fichier**. Plus d'une entrée signifie que le
    #: lecteur peut changer de langue sans rien retélécharger.
    audio_langs: list[str] = Field(default_factory=list)
    sub_langs: list[str] = Field(default_factory=list)
    source_platform: str
    size_bytes: int
    seeders: int
    leechers: int
    flags: list[str] = Field(default_factory=list)
    release_group: str | None = None
    published_at: datetime | None = None

    # Champs calculés par le sélecteur.
    score: float = 0.0
    is_default: bool = False
    swarm_health: str = "poor"
    reason: str = ""
    #: Vrai si la langue se change sans changer de source.
    supports_inline_language_switch: bool = False


class EpisodeOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: uuid.UUID
    season_number: int
    episode_number: int
    absolute_number: int | None = None
    title: str | None = None
    title_fr: str | None = None
    thumbnail_url: str | None = None
    still_image_url: str | None = None
    overview: str | None = None
    overview_fr: str | None = None
    synopsis: str | None = None
    duration_seconds: int | None = None
    air_date: date | None = None
    published_at: datetime | None = None
    tmdb_vote_average: float | None = None
    tmdb_vote_count: int | None = None
    #: Nombre de variantes disponibles — l'UI n'affiche le sélecteur que si
    #: ce nombre dépasse 1.
    source_count: int = 0
    #: Uniquement la source recommandée : la fiche reste lisible.
    default_source: SourceOut | None = None
    #: Progression personnelle, si l'utilisateur est authentifié.
    progress_seconds: int | None = None
    is_completed: bool = False


class AnimeDetail(BaseModel):
    """**Une seule** fiche par œuvre, toutes saisons et versions confondues."""

    model_config = ConfigDict(from_attributes=True)

    id: uuid.UUID
    tmdb_id: int | None = None
    media_type: str | None = None
    canonical_title: str
    title_romaji: str | None = None
    title_english: str | None = None
    title_native: str | None = None
    title_fr: str | None = None
    synopsis: str | None = None
    cover_image_url: str | None = None
    banner_image_url: str | None = None
    banner_uhd: bool = False
    logo_image_url: str | None = None
    color_hex: str | None = None
    kind: str
    status: str
    season_year: int | None = None
    season_name: str | None = None
    average_score: float | None = None
    vote_count: int | None = None
    external_popularity: int | None = None
    tagline: str | None = None
    homepage: str | None = None
    in_production: bool | None = None
    original_language: str | None = None
    origin_country: list[str] = Field(default_factory=list)
    languages: list[str] = Field(default_factory=list)
    number_of_episodes: int | None = None
    number_of_seasons: int | None = None
    episode_run_time: list[int] = Field(default_factory=list)
    tmdb_type: str | None = None
    last_air_date: date | None = None
    networks: list[str] = Field(default_factory=list)
    created_by: list[str] = Field(default_factory=list)
    studios: list[str] = Field(default_factory=list)
    genres: list[GenreOut] = Field(default_factory=list)
    seasons: list[SeasonOut] = Field(default_factory=list)
    episodes: list[EpisodeOut] = Field(default_factory=list)
    #: Ordre du cast TMDB préservé (rôles principaux en tête).
    characters: list[CharacterOut] = Field(default_factory=list)
    #: Langues disponibles toutes releases confondues, pour l'affichage des
    #: pastilles « VF » / « VOSTFR » sur la fiche.
    available_languages: list[str] = Field(default_factory=list)
    available_resolutions: list[str] = Field(default_factory=list)


class EpisodeSourcesResponse(BaseModel):
    """Ce que le sélecteur du lecteur affiche."""

    episode_id: uuid.UUID
    season_number: int | None = None
    episode_number: int | None = None
    absolute_number: int | None = None
    default_source: SourceOut | None = None
    #: Variantes groupées par résolution — l'axe que l'utilisateur comprend
    #: immédiatement.
    sources_by_resolution: dict[str, list[SourceOut]] = Field(default_factory=dict)
    #: Pistes audio atteignables **sans** changer de source.
    inline_audio_tracks: list[str] = Field(default_factory=list)
    #: Langues qui demandent, elles, un changement de source.
    languages_requiring_switch: list[str] = Field(default_factory=list)
    total_sources: int = 0


class AnimeImageOut(BaseModel):
    """Une illustration proposée au choix.

    Deux URLs et non une : la miniature sert à choisir, l'originale à être
    rapatriée. Le sélecteur qui téléchargerait quarante affiches en pleine
    résolution pour en faire retenir une serait plus lent que le service
    qu'il rend.
    """

    kind: str
    #: Chemin TMDB. C'est lui qu'on renvoie pour retenir l'image — jamais
    #: l'URL, qui dépend de la qualité demandée.
    path: str
    thumb_url: str
    full_url: str
    lang: str | None = None
    width: int | None = None
    height: int | None = None
    vote_average: float | None = None
    vote_count: int | None = None
    #: Celle qui est affichée aujourd'hui. Calculé ici et non par
    #: l'interface : l'image retenue est rapatriée sous un nom dérivé d'une
    #: empreinte du chemin TMDB, que rien côté client ne permet de relier à
    #: la vignette. Comparer les URLs ne reconnaissait donc jamais un choix
    #: — le sélecteur restait figé après chaque clic.
    selected: bool = False


class AnimeImagesOut(BaseModel):
    """Le sélecteur d'images d'une œuvre, et son état courant."""

    anime_id: uuid.UUID
    images: list[AnimeImageOut] = Field(default_factory=list)
    cover_image_url: str | None = None
    banner_image_url: str | None = None
    logo_image_url: str | None = None
    #: Ce que restaurerait un retour aux valeurs d'origine.
    default_cover_image_url: str | None = None
    default_banner_image_url: str | None = None
    default_logo_image_url: str | None = None


class AnimeOverrideIn(BaseModel):
    """Une correction à appliquer.

    Un champ absent ne veut pas dire « à vider » mais « ne pas y toucher » :
    corriger un titre ne doit pas effacer l'affiche choisie la semaine
    précédente. Pour vider, on le nomme dans ``reset`` — le geste destructeur
    est explicite, jamais déduit d'une omission.
    """

    title: str | None = None
    synopsis: str | None = None
    tagline: str | None = None
    kind: str | None = None
    status: str | None = None
    season_year: int | None = Field(default=None, ge=1900, le=2200)
    season_name: str | None = None
    start_date: date | None = None
    end_date: date | None = None
    number_of_episodes: int | None = Field(default=None, ge=0, le=10_000)
    #: Durée d'un épisode, en minutes.
    episode_run_time: int | None = Field(default=None, ge=0, le=1_000)
    average_score: float | None = Field(default=None, ge=0, le=100)
    studios: list[str] | None = None
    genres: list[str] | None = None
    #: Teinte d'ambiance, en « #RRGGBB ».
    color_hex: str | None = None
    #: Chemins TMDB retenus. Le serveur les rapatrie avant de les enregistrer.
    cover_path: str | None = None
    banner_path: str | None = None
    logo_path: str | None = None
    reset: list[str] = Field(default_factory=list)


class AnimeOverrideOut(BaseModel):
    """Ce qui reste corrigé après l'écriture. Vide, plus rien ne l'est.

    Sert aussi à **remplir** l'éditeur : l'interface doit distinguer un champ
    corrigé d'un champ qui vient du catalogue, faute de quoi rouvrir la boîte
    de dialogue transformerait toute la fiche de TMDB en correction manuelle
    au premier enregistrement.
    """

    model_config = ConfigDict(from_attributes=True)

    anime_id: uuid.UUID
    title: str | None = None
    synopsis: str | None = None
    tagline: str | None = None
    kind: str | None = None
    status: str | None = None
    season_year: int | None = None
    season_name: str | None = None
    start_date: date | None = None
    end_date: date | None = None
    number_of_episodes: int | None = None
    episode_run_time: int | None = None
    average_score: float | None = None
    studios: list[str] | None = None
    genres: list[str] | None = None
    color_hex: str | None = None
    cover_image_url: str | None = None
    banner_image_url: str | None = None
    logo_image_url: str | None = None


class EpisodeImagesOut(BaseModel):
    """Le sélecteur d'image d'un épisode, et son état courant.

    Deux familles dans ``images`` : les vignettes de l'épisode (``still``),
    demandées à TMDB à l'ouverture, et les bannières de l'œuvre
    (``backdrop``). Ces dernières ne sont pas un pis-aller décoratif : un
    épisode tout juste diffusé n'a souvent **aucune** vignette chez TMDB, et
    sans elles le sélecteur n'aurait rien à proposer.
    """

    episode_id: uuid.UUID
    images: list[AnimeImageOut] = Field(default_factory=list)
    still_image_url: str | None = None
    #: Ce que restaurerait un retour à l'origine.
    default_still_image_url: str | None = None


class EpisodeOverrideIn(BaseModel):
    """Une correction d'épisode. Mêmes règles que :class:`AnimeOverrideIn` :
    un champ absent n'est pas touché, un champ à vider se nomme dans
    ``reset``."""

    title: str | None = None
    synopsis: str | None = None
    air_date: date | None = None
    duration_minutes: int | None = Field(default=None, ge=0, le=1_000)
    #: Chemin TMDB retenu. Le serveur le rapatrie avant de l'enregistrer.
    still_path: str | None = None
    reset: list[str] = Field(default_factory=list)


class EpisodeOverrideOut(BaseModel):
    """Ce qui reste corrigé sur un épisode. Vide, plus rien ne l'est."""

    model_config = ConfigDict(from_attributes=True)

    episode_id: uuid.UUID
    title: str | None = None
    synopsis: str | None = None
    air_date: date | None = None
    duration_minutes: int | None = None
    still_image_url: str | None = None


class AnimeWatchedIn(BaseModel):
    """Marquer toute une œuvre vue, ou aucune."""

    watched: bool
    #: Restreint à une saison. Nul, toute l'œuvre est concernée.
    season_number: int | None = None


class AnimeWatchedOut(BaseModel):
    episodes_changed: int
    episodes_total: int


class SkipSegmentOut(BaseModel):
    """Un générique, avec ses bornes en secondes."""

    kind: str
    start: float
    end: float


class EpisodeSkipsOut(BaseModel):
    """Ce qu'on sait sauter dans un épisode.

    Vide quand on ne sait rien — et c'est le cas le plus fréquent. Le lecteur
    n'affiche alors aucun bouton, plutôt qu'un bouton qui ne marche pas.
    """

    episode_id: uuid.UUID
    segments: list[SkipSegmentOut] = Field(default_factory=list)


class HomeCard(AnimeCard):
    """Informations du carrousel sans télécharger les fiches et leurs épisodes."""

    banner_uhd: bool = False
    synopsis: str | None = None
    duration_minutes: int | None = None
    number_of_episodes: int | None = None
    genres: list[GenreOut] = Field(default_factory=list)


class HomeSection(BaseModel):
    key: str
    title: str
    items: list[HomeCard] = Field(default_factory=list)


class HomeResponse(BaseModel):
    generated_at: datetime
    season_year: int
    season_name: str
    sections: list[HomeSection] = Field(default_factory=list)


class RecommendationsResponse(BaseModel):
    generated_at: datetime
    items: list[AnimeCard] = Field(default_factory=list)
    #: Explication courte affichée sous le carrousel.
    rationale: str = ""


class SimulcastEntry(BaseModel):
    """Une case du planning : l'œuvre, quand elle passe, et quel épisode.

    L'affiche voyage avec l'entrée parce que le planning la montre : aller
    la rechercher fiche par fiche ferait une requête par case.
    """

    anime: AnimeCard
    #: Date et heure de la prochaine diffusion, en UTC.
    airs_at: datetime
    episode_number: int | None = None
    #: Vrai quand l'heure vient des publications observées, faux quand seule
    #: la date est connue et que l'heure est celle, arbitraire, de TMDB.
    time_is_estimated: bool = False


class SimulcastResponse(BaseModel):
    """Planning des œuvres en diffusion, triées par prochaine sortie.

    Remplace le calendrier local que le client devait reconstruire lui-même
    à partir des œuvres déjà ouvertes une fois : ici la liste couvre tout ce
    qui diffuse, avec une heure exacte plutôt qu'une simple date.
    """

    generated_at: datetime
    #: Conservé pour les clients antérieurs au planning par jour.
    items: list[AnimeCard] = Field(default_factory=list)
    #: Le planning proprement dit : une case par diffusion, affiche
    #: comprise, du plus proche au plus lointain.
    schedule: list[SimulcastEntry] = Field(default_factory=list)
