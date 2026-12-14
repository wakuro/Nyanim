"""Client TMDB v3 pour l'enrichissement et le rapprochement des œuvres.

Remplace l'intégration AniList d'origine. TMDB exige une clé API (v3) passée
en paramètre ``api_key`` ; les réponses sont du JSON plat, pas du GraphQL.

Limites : ~50 requêtes/seconde par clé. Le pipeline d'ingestion ne l'appelle
donc **que** lorsque la table d'alias n'a rien trouvé : après quelques jours
de fonctionnement, la quasi-totalité des titres se résout sur un index local,
sans le moindre appel réseau.

Deux appels seulement :
- ``GET /search/tv`` — recherche par titre (résultat maigre : id, nom, dates) ;
- ``GET /tv/{id}?append_to_response=…`` — fiche complète en un seul round-trip
  (credits, external_ids, translations, similar, content_ratings).

La saison « actuelle » d'une œuvre TMDB est une entité distincte ; notre
modèle conserve un ``tmdb_id`` par saison, tout en les rattachant à une
œuvre parente — la correspondance se fait par numéro de saison.
"""

from __future__ import annotations

import asyncio
from dataclasses import dataclass, field
from datetime import UTC, datetime
from typing import Any

import httpx

from anima.core.logging import get_logger
from anima.core.metrics import tmdb_requests_total
from anima.ingestion.normalize import is_latin_script

log = get_logger(__name__)

_IMAGE_BASE = "https://image.tmdb.org/t/p/"
#: Toutes les métadonnées sont demandées pour la France. ``language`` choisit
#: la langue des textes (synopsis, genres, titres d'épisodes) *et* celle des
#: images renvoyées ; ``region`` choisit le marché dont TMDB rapporte dates de
#: sortie et classifications. Les deux sont nécessaires : demander le français
#: sans préciser le pays donnerait les dates de sortie américaines traduites.
_LANGUAGE = "fr-FR"
_REGION = "FR"
#: Langue des *recherches* d'appariement. Distincte de :data:`_LANGUAGE` :
#: voir :meth:`TmdbClient.search`.
_MATCH_LANGUAGE = "en-US"

#: Ordre de préférence des logos par langue. Le français passe devant parce
#: que c'est la langue de l'interface ; le logo sans langue ferme la marche,
#: car c'est souvent le logotype original — illisible pour qui ne lit pas
#: les kana.
_LOGO_LANGUAGE_RANK = {"fr": 0, "en": 1, "ja": 2}

#: Plafond des noms alternatifs retenus. TMDB en liste parfois trente, un par
#: marché ; au-delà d'une douzaine ce sont des variantes de ponctuation qui
#: n'apportent rien de plus à une recherche.
_MAX_ALTERNATIVE_TITLES = 12

# Qualité maximale : on sert l'original pour affiche/bannière/logo. Le
# stockage est une URL, pas un blob : la taille n'impacte que le cache CDN
# et le décodage client, pas la base. Un poster original fait 2-4 Mo, un
# backdrop 4-8 Mo — négligeable devant une release vidéo, et unidimensionnel
# pour la netteté (pas de sur-échantillonnage côté app).
_POSTER_QUALITY = "original"
_BACKDROP_QUALITY = "original"
_LOGO_QUALITY = "original"
_PROFILE_QUALITY = "original"


@dataclass(slots=True)
class TmdbEpisodeMeta:
    season_number: int
    episode_number: int
    name: str | None
    name_fr: str | None
    overview: str | None
    overview_fr: str | None
    air_date: str | None
    still_path: str | None
    vote_average: float | None
    vote_count: int | None
    runtime: int | None


@dataclass(slots=True)
class TmdbImage:
    """Une variante d'illustration proposée par TMDB.

    TMDB en publie couramment vingt à cinquante par œuvre : l'affiche
    japonaise, la française, celle du coffret, celle du streaming. On n'en
    retenait qu'une, choisie par un classement automatique — donc jamais
    discutable. Les garder toutes est ce qui permet d'en proposer le choix.

    ``file_path`` est le chemin TMDB (« /abc.jpg ») et non une URL complète :
    c'est lui qui sert de clé, et c'est ce qui laisse composer la miniature
    du sélecteur et l'original du téléchargement à partir de la même entrée.
    """

    kind: str
    file_path: str
    lang: str | None = None
    width: int | None = None
    height: int | None = None
    vote_average: float | None = None
    vote_count: int | None = None


@dataclass(slots=True)
class TmdbGenre:
    """Un genre tel que TMDB le rend : son identifiant et son libellé.

    Le libellé arrive dans la langue demandée — donc en français. C'est bien
    TMDB qui traduit, pas nous : une table de libellés écrite à la main
    dériverait au fil de ses révisions.
    """

    tmdb_id: int
    name: str


@dataclass(slots=True)
class TmdbRelation:
    """Un lien entre deux œuvres, tel que fourni par TMDB.

    TMDB n'expose pas de graphe de relations typé comme AniList (SOURCE,
    PARENT, SIDE_STORY…) : ``similar`` est le plus proche disponible — des
    recommandations éditoriales, majoritairement la même franchise. On s'en
    sert comme piste de rattachement des OAV/spéciaux, sans garantie de sens.
    """

    relation_type: str
    tmdb_id: int
    media_type: str = "tv"
    format: str | None = None
    title_romaji: str | None = None
    season_year: int | None = None


@dataclass(slots=True)
class TmdbVoiceActor:
    tmdb_person_id: int
    name: str
    image_url: str | None = None
    #: Code langue de la prestation (« ja » presque toujours).
    language: str = "ja"


@dataclass(slots=True)
class TmdbCharacter:
    tmdb_character_id: int
    name: str
    image_url: str | None = None
    #: ``main`` | ``supporting`` — dérivé de ``order`` dans le cast TMDB.
    role: str = "supporting"
    voice_actors: list[TmdbVoiceActor] = field(default_factory=list)


@dataclass(slots=True)
class TmdbMedia:
    """Fiche œuvre unifiée — même forme que l'ancienne ``AniListMedia`` pour
    limiter l'impact du remplacement dans le matcher."""

    tmdb_id: int
    #: « tv » ou « movie ». TMDB range les deux sous des identifiants
    #: indépendants : le même nombre désigne une série et un film sans
    #: rapport, d'où la nécessité de retenir lequel on tient.
    media_type: str
    mal_id: int | None
    title_romaji: str | None
    title_english: str | None
    title_native: str | None
    #: Titre d'exploitation français, quand TMDB en connaît un. Volontairement
    #: tiré des ``translations`` et non du champ ``name`` de la réponse : ce
    #: dernier retombe silencieusement sur l'anglais faute de traduction, et
    #: l'on croirait alors avoir un titre français là où il n'y en a pas.
    title_fr: str | None = None
    synonyms: list[str] = field(default_factory=list)
    #: Autres noms connus de TMDB, romaji en tête. Volontairement **hors** de
    #: :attr:`all_titles` : ce sont des pistes pour chercher, pas des
    #: identités. Un film porte dans cette liste le nom de la série dont il
    #: est tiré ; en faire un alias donnerait au film les épisodes de la
    #: série, puisqu'un alias ne désigne qu'une œuvre.
    alt_titles: list[str] = field(default_factory=list)
    format: str | None = None
    status: str | None = None
    # ``description`` reste en français par défaut (compat historique) ; les
    # deux champs explicites permettent au matcher de remplir synopsis_fr /
    # synopsis_en séparément — TMDB possède les deux langues.
    description: str | None = None
    synopsis_fr: str | None = None
    synopsis_en: str | None = None
    episodes: int | None = None
    duration: int | None = None
    season_year: int | None = None
    season: str | None = None
    average_score: float | None = None
    popularity: int | None = None
    cover_image_url: str | None = None
    banner_image_url: str | None = None
    logo_image_url: str | None = None
    color_hex: str | None = None
    genres: list[str] = field(default_factory=list)
    #: Les mêmes genres, avec leur identifiant TMDB. C'est cette forme que le
    #: matcher range en base ; ``genres`` ne sert qu'au filtrage par nom.
    genres_meta: list[TmdbGenre] = field(default_factory=list)
    #: Toutes les variantes d'illustration, affiches puis bannières puis
    #: logos. Ce que l'interface offre au choix.
    images: list[TmdbImage] = field(default_factory=list)
    studios: list[str] = field(default_factory=list)
    # ── Champs TMDB complets (même stockés en extra si colonne dédiée manquante)
    homepage: str | None = None
    tagline: str | None = None
    in_production: bool | None = None
    original_language: str | None = None
    origin_country: list[str] = field(default_factory=list)
    languages: list[str] = field(default_factory=list)
    number_of_episodes: int | None = None
    number_of_seasons: int | None = None
    vote_count: int | None = None
    episode_run_time: list[int] = field(default_factory=list)
    type: str | None = None
    last_air_date: str | None = None
    networks: list[str] = field(default_factory=list)
    created_by: list[str] = field(default_factory=list)
    seasons_meta: list[dict[str, Any]] = field(default_factory=list)
    episodes_meta: list[TmdbEpisodeMeta] = field(default_factory=list)
    #: Horodatage UTC exact du prochain épisode ; ``None`` si l'œuvre n'est
    #: pas en diffusion ou que TMDB n'a pas encore la date.
    next_airing_at: datetime | None = None
    next_airing_episode: int | None = None
    relations: list[TmdbRelation] = field(default_factory=list)
    characters: list[TmdbCharacter] = field(default_factory=list)
    raw: dict[str, Any] = field(default_factory=dict)

    @property
    def all_titles(self) -> list[str]:
        titles = [self.title_romaji, self.title_english, self.title_native]
        return [t for t in (*titles, *self.synonyms) if t]


def _parse_date(value: Any) -> datetime | None:
    if not value:
        return None
    try:
        return datetime.strptime(str(value), "%Y-%m-%d").replace(tzinfo=UTC)
    except ValueError:
        return None


def _season_name(month: int | None) -> str | None:
    """TMDB donne une date, pas un trimestre : le nom de saison (hiver/
    printemps/été/automne) est déduit du mois de première diffusion."""
    if month is None:
        return None
    if month in (12, 1, 2):
        return "winter"
    if month in (3, 4, 5):
        return "spring"
    if month in (6, 7, 8):
        return "summer"
    return "fall"


#: Statuts TMDB → statuts internes (mêmes valeurs que l'ancien STATUS_MAP
#: AniList : RELEASING / FINISHED / NOT_YET_RELEASED).
_STATUS_MAP = {
    "Returning Series": "RELEASING",
    "In Production": "RELEASING",
    "Planned": "NOT_YET_RELEASED",
    "Ended": "FINISHED",
    "Canceled": "FINISHED",
    "Pilot": "NOT_YET_RELEASED",
    # Statuts propres aux films.
    "Released": "FINISHED",
    "Post Production": "NOT_YET_RELEASED",
}


# ── Titres : TMDB ne fournit pas de romaji. L'ancien AniList distinguait
# romaji (latinisé) / english / native (kanji). Chez TMDB, `original_name`
# est en japonais pour les animes japonais, `name` est la traduction
# anglaise (en-US). Mettre le japonais dans `title_romaji` casse l'affichage
# `displayTitle = titleRomaji ?? canonical` côté Flutter.
def _contains_cjk(text: str | None) -> bool:
    if not text:
        return False
    return any(
        "\u3040" <= ch <= "\u30ff"  # hiragana/katakana
        or "\u4e00" <= ch <= "\u9fff"  # kanji han unifié
        or "\u3400" <= ch <= "\u4dbf"
        for ch in text
    )


def _alternative_titles(node: dict[str, Any]) -> list[str]:
    """Les autres noms d'une œuvre, le romaji en tête.

    C'est **le** manque qui empêchait de trouver les sources. Le champ
    ``title_romaji`` ne contient pas de romaji : quand l'original est en
    kanji, il reçoit le titre anglais faute de mieux. Or les groupes publient
    sous le nom japonais translittéré — « Tensei Shitara Slime Datta Ken » —
    que rien dans notre base ne portait.

    TMDB le connaît, sous ``alternative_titles`` avec un ``type`` explicite.
    Les formes courtes (« TenSura ») sont gardées : elles servent de repli
    quand le titre long ne remonte rien.
    """
    bloc = node.get("alternative_titles") or {}
    # TMDB nomme la liste ``results`` pour une série et ``titles`` pour un
    # film ; les deux portent la même forme.
    entrees = bloc.get("results") or bloc.get("titles") or []

    romaji: list[str] = []
    autres: list[str] = []
    for entree in entrees:
        titre = (entree.get("title") or "").strip()
        if not titre or not is_latin_script(titre):
            continue
        genre = (entree.get("type") or "").lower()
        if "romaji" in genre or "romanization" in genre:
            romaji.append(titre)
        else:
            autres.append(titre)

    vus: set[str] = set()
    sortie: list[str] = []
    for titre in (*romaji, *autres):
        cle = titre.casefold()
        if cle in vus:
            continue
        vus.add(cle)
        sortie.append(titre)
    return sortie[:_MAX_ALTERNATIVE_TITLES]


def _media_from_search_node(node: dict[str, Any]) -> TmdbMedia | None:
    """Fiche maigre, issue de ``/search/tv`` — assez pour proposer des
    candidats, pas pour importer : l'import complet passe par ``get_by_id``.

    Ne retient que les œuvres d'animation : TMDB référence films, talk-shows
    et live-action sous le même endpoint ``/search/tv`` ; sans filtre,
    ``Weekly Idol`` (Talk) ou ``One Piece`` live-action (111110) passent
    devant l'anime (37854) simplement parce qu'ils sont plus populaires.
    """
    genre_ids = node.get("genre_ids") or []
    # TMDB id 16 = Animation. Tout anime (japonais ja ou donghua zh) l'a.
    # Talk (52823), live-action (111110) ne l'ont pas → éliminé ici.
    if 16 not in genre_ids:
        return None
    first_air = _parse_date(node.get("first_air_date"))
    poster = node.get("poster_path")
    original = node.get("original_name")
    name = node.get("name")
    # original japonais -> ce n'est pas du romaji
    if _contains_cjk(original):
        title_romaji = name
        title_native = original
    else:
        title_romaji = original or name
        title_native = None
    # genres maigre : juste Animation si présent, suffit au matcher pour filtrer
    genres: list[str] = ["Animation"] if 16 in genre_ids else []
    return TmdbMedia(
        tmdb_id=int(node["id"]),
        media_type=str(node.get("_anima_media_type") or "tv"),
        mal_id=None,
        title_romaji=title_romaji,
        title_english=name,
        title_native=title_native,
        # Le matcher refuse une release épisodique appariée à un film, et
        # réciproquement : ce champ porte cette cohérence.
        format="MOVIE" if node.get("_anima_media_type") == "movie" else "TV",
        status=None,
        season_year=first_air.year if first_air else None,
        cover_image_url=_IMAGE_BASE + _POSTER_QUALITY + poster if poster else None,
        genres=genres,
        original_language=node.get("original_language"),
        origin_country=list(node.get("origin_country") or []),
        raw=node,
    )


def _movie_node_as_tv(node: dict[str, Any]) -> dict[str, Any]:
    """Présente une fiche film sous la forme d'une fiche série.

    TMDB nomme les mêmes notions différemment selon le média : ``title``
    contre ``name``, ``release_date`` contre ``first_air_date``. Plutôt que
    de dupliquer la centaine de lignes de correspondance — traductions,
    images, générique — on renomme les quelques clés qui diffèrent.
    """
    adapted = dict(node)
    adapted["_anima_media_type"] = "movie"
    adapted["name"] = node.get("title")
    adapted["original_name"] = node.get("original_title")
    adapted["first_air_date"] = node.get("release_date")
    # Un film est terminé par nature ; sans statut, la fiche resterait « en
    # cours » et le job de resynchronisation la revisiterait indéfiniment.
    adapted["status"] = "Released"
    adapted["number_of_episodes"] = 1
    adapted["number_of_seasons"] = 1

    # ``alternative_titles`` se nomme ``titles`` chez le film et ``results``
    # chez la serie. La fonction de lecture accepte les deux, mais on
    # normalise ici pour que le reste du code n'ait qu'une forme a connaitre.
    autres = node.get("alternative_titles") or {}
    if "titles" in autres and "results" not in autres:
        adapted["alternative_titles"] = {"results": autres["titles"]}

    translations = (node.get("translations") or {}).get("translations")
    if translations:
        adapted["translations"] = {
            "translations": [
                {
                    **tr,
                    "data": {
                        **(tr.get("data") or {}),
                        "name": (tr.get("data") or {}).get("title"),
                    },
                }
                for tr in translations
            ]
        }
    return adapted


#: Combien de variantes garder par catégorie. TMDB en publie parfois cent ;
#: au-delà de la quarantaine, le sélecteur devient un catalogue à faire
#: défiler, et ``extra`` une colonne qu'on transporte pour rien.
_MAX_IMAGES_PER_KIND = 40


def backdrop_rank(img: dict[str, Any]) -> tuple[int, int, int, float, int, str]:
    """Même ordre pour les variantes TMDB neuves et le catalogue existant."""
    width, height = img.get("width"), img.get("height")
    tier, pixels = 1, 0
    if isinstance(width, int) and isinstance(height, int) and width > 0 and height > 0:
        pixels = width * height
        tier = 2 if width <= height else 0
        if width >= 3840 and height >= 2160 and width > height:
            tier = -1
    vote = img.get("vote_average")
    count = img.get("vote_count")
    return (
        tier,
        -pixels,
        int(bool(img.get("iso_639_1") or img.get("lang"))),
        -vote if isinstance(vote, (int, float)) else 0,
        -count if isinstance(count, int) else 0,
        img.get("file_path") or img.get("path") or "",
    )


def _image_rank(kind: str, img: dict[str, Any]) -> tuple[int, int, float, float, int, str]:
    if kind == "backdrop":
        return backdrop_rank(img)
    lang = (img.get("iso_639_1") or "").lower()
    language = _LOGO_LANGUAGE_RANK.get(lang, len(_LOGO_LANGUAGE_RANK))
    width = img.get("width") or 0
    height = img.get("height") or 0
    wrong_shape = kind == "poster" and width > height
    return (
        int(bool(width and height and wrong_shape)),
        language,
        -(img.get("vote_average") or 0),
        -(img.get("vote_count") or 0),
        -width,
        img["file_path"],
    )


def _image_variants(node: dict[str, Any]) -> list[TmdbImage]:
    """Toutes les illustrations connues, à plat et classées."""
    bloc = node.get("images") or {}
    sortie: list[TmdbImage] = []
    for kind, cle in (("poster", "posters"), ("backdrop", "backdrops"), ("logo", "logos")):
        entrees = [
            e
            for e in (bloc.get(cle) or [])
            if isinstance(e.get("file_path"), str) and e["file_path"]
        ]
        for img in sorted(entrees, key=lambda e: _image_rank(kind, e))[:_MAX_IMAGES_PER_KIND]:
            sortie.append(
                TmdbImage(
                    kind=kind,
                    file_path=img["file_path"],
                    lang=(img.get("iso_639_1") or None),
                    width=img.get("width"),
                    height=img.get("height"),
                    vote_average=img.get("vote_average"),
                    vote_count=img.get("vote_count"),
                )
            )
    return sortie


def _stills(node: dict[str, Any]) -> list[TmdbImage]:
    """Les vignettes d'une réponse ``/episode/{n}/images``, classées."""
    entrees = [
        e
        for e in (node.get("stills") or [])
        if isinstance(e.get("file_path"), str) and e["file_path"]
    ]
    return [
        TmdbImage(
            kind="still",
            file_path=img["file_path"],
            lang=(img.get("iso_639_1") or None),
            width=img.get("width"),
            height=img.get("height"),
            vote_average=img.get("vote_average"),
            vote_count=img.get("vote_count"),
        )
        for img in sorted(entrees, key=lambda e: _image_rank("still", e))[:_MAX_IMAGES_PER_KIND]
    ]


def _media_from_detail_node(node: dict[str, Any]) -> TmdbMedia:
    """Mappe une réponse ``/tv/{id}`` (avec ``append_to_response``) vers
    une fiche complète."""

    # Titres par langue : « native » = japonais, « english » = distribué.
    title_native: str | None = None
    title_english: str | None = None
    title_fr: str | None = None
    for tr in (node.get("translations") or {}).get("translations") or []:
        iso = (tr.get("iso_639_1") or "").lower()
        data = tr.get("data") or {}
        if iso == "ja" and title_native is None:
            title_native = data.get("name") or None
        elif iso == "en" and title_english is None:
            title_english = data.get("name") or None
        elif iso == "fr" and title_fr is None:
            title_fr = (data.get("name") or "").strip() or None

    original_name = node.get("original_name")
    english_name = node.get("name")
    # Le « romaji » AniList correspond au titre original latinisé : chez TMDB
    # `original_name` est japonais (kanji) pour les animes JP — ce n'est pas du
    # romaji. Dans ce cas, on met l'anglais en romaji et le japonais en native.
    if _contains_cjk(original_name):
        title_romaji: str | None = title_english or english_name
        # native = japonais (translation ja si présent, sinon original kanji)
        if title_native is None:
            title_native = original_name
    else:
        title_romaji = original_name or english_name
        if title_english and title_romaji == title_english:
            title_romaji = original_name

    first_air = _parse_date(node.get("first_air_date"))
    status = _STATUS_MAP.get(node.get("status") or "", "FINISHED")

    next_ep = node.get("next_episode_to_air") or {}
    next_airing_at = _parse_date(next_ep.get("air_date")) if next_ep else None
    next_airing_episode = next_ep.get("episode_number") if next_ep else None

    external = node.get("external_ids") or {}
    mal_id = external.get("mal_id")
    if not isinstance(mal_id, int):
        mal_id = None

    images = _image_variants(node)
    poster = next((img.file_path for img in images if img.kind == "poster"), None)
    backdrop = next((img.file_path for img in images if img.kind == "backdrop"), None)
    logo_path = next((img.file_path for img in images if img.kind == "logo"), None)
    poster = poster or node.get("poster_path")
    backdrop = backdrop or node.get("backdrop_path")

    # Personnages : le cast TMDB mélange vrais acteurs live et doubleurs
    # selon l'œuvre ; ``known_for_department=Acting`` + presence d'un
    # ``character`` suffit pour l'ordre d'affichage.
    characters: list[TmdbCharacter] = []
    for entry in (node.get("credits") or {}).get("cast") or []:
        if entry.get("id") is None:
            continue
        profile = entry.get("profile_path")
        characters.append(
            TmdbCharacter(
                tmdb_character_id=int(entry["id"]),
                name=entry.get("name") or "",
                image_url=_IMAGE_BASE + _PROFILE_QUALITY + profile if profile else None,
                role="main" if (entry.get("order") or 99) < 10 else "supporting",
            )
        )

    # Durée : TMDB expose une liste (par épisode variant) — on prend la 1re.
    runtimes = node.get("episode_run_time") or []
    duration: int | None = runtimes[0] if runtimes else None

    # Format approximé : TMDB ne distingue pas TV/ONA/OVA sur les séries.
    eps = node.get("number_of_episodes") or 0
    fmt = "TV"
    # Une série qui ne compte encore qu'un épisode reste dans /tv.
    if node.get("_anima_media_type") == "movie":
        fmt = "MOVIE"
    elif duration is not None and duration >= 40 and eps <= 4:
        fmt = "OVA"

    vote = node.get("vote_average")

    # -- Synopsis : TMDB renvoie overview dans la langue demandee
    # (language=fr-FR -> francais). On garantit les deux langues :
    # overview_fr = francais si trad existe, sinon fallback EN ;
    # overview_en = toujours l anglais (via translations si appel en FR).
    overview_lang = (node.get("overview") or "").strip() or None
    trans_map: dict[str, str | None] = {}
    for tr in (node.get("translations") or {}).get("translations") or []:
        iso = (tr.get("iso_639_1") or "").lower()
        data = tr.get("data") or {}
        ov = (data.get("overview") or "").strip() or None
        if ov and iso not in trans_map:
            trans_map[iso] = ov

    # language=fr-FR => overview_lang deja FR ; on le garde s il est non-vide
    overview_fr = overview_lang or trans_map.get("fr")
    overview_en = trans_map.get("en")
    # Si FR manque, on ne laisse pas vide si EN existe
    if not overview_fr and overview_en:
        overview_fr = overview_en
    # Si appel en FR, translations[en] contient l EN, overview_lang est FR
    # => overview_fr=FR, overview_en=EN. Cas ancien cache en-US : corrige.
    if (
        trans_map.get("fr")
        and overview_lang == trans_map.get("en")
        and trans_map.get("fr") != overview_fr
    ):
        overview_fr = trans_map.get("fr")
    if not overview_en and overview_fr:
        overview_en = trans_map.get("en") or overview_fr

    media = TmdbMedia(
        tmdb_id=int(node["id"]),
        media_type=str(node.get("_anima_media_type") or "tv"),
        mal_id=mal_id,
        title_romaji=title_romaji,
        title_english=title_english,
        title_native=title_native,
        title_fr=title_fr,
        synonyms=[original_name] if original_name else [],
        alt_titles=_alternative_titles(node),
        format=fmt,
        status=status,
        description=overview_fr or overview_en or None,
        synopsis_fr=overview_fr,
        synopsis_en=overview_en or overview_fr,
        episodes=node.get("number_of_episodes"),
        duration=duration,
        season_year=first_air.year if first_air else None,
        season=_season_name(first_air.month if first_air else None),
        average_score=float(vote) if vote is not None else None,
        popularity=int(node.get("popularity") or 0),
        cover_image_url=_IMAGE_BASE + _POSTER_QUALITY + poster if poster else None,
        banner_image_url=_IMAGE_BASE + _BACKDROP_QUALITY + backdrop if backdrop else None,
        logo_image_url=_IMAGE_BASE + _LOGO_QUALITY + logo_path if logo_path else None,
        color_hex=None,
        genres=[g["name"] for g in node.get("genres") or [] if g.get("name")],
        genres_meta=[
            TmdbGenre(tmdb_id=int(g["id"]), name=str(g["name"]))
            for g in node.get("genres") or []
            if g.get("id") is not None and g.get("name")
        ],
        studios=[c["name"] for c in node.get("production_companies") or [] if c.get("name")][:3],
        homepage=node.get("homepage") or None,
        tagline=node.get("tagline") or None,
        in_production=node.get("in_production"),
        original_language=node.get("original_language"),
        origin_country=list(node.get("origin_country") or []),
        languages=list(node.get("languages") or []),
        number_of_episodes=node.get("number_of_episodes"),
        number_of_seasons=node.get("number_of_seasons"),
        vote_count=node.get("vote_count"),
        episode_run_time=list(node.get("episode_run_time") or []),
        type=node.get("type"),
        last_air_date=node.get("last_air_date"),
        networks=[n.get("name") for n in node.get("networks") or [] if n.get("name")],
        created_by=[c.get("name") for c in node.get("created_by") or [] if c.get("name")],
        seasons_meta=list(node.get("seasons") or []),
        episodes_meta=[],
        next_airing_at=next_airing_at,
        next_airing_episode=next_airing_episode,
        relations=_relations_from_node(node),
        characters=characters,
        images=images,
        raw=node,
    )
    return media


def _relations_from_node(node: dict[str, Any]) -> list[TmdbRelation]:
    relations: list[TmdbRelation] = []
    similar = node.get("similar") or {}
    for rel in similar.get("results") or []:
        if rel.get("id") is None:
            continue
        first_air = str(rel.get("first_air_date") or "")
        relations.append(
            TmdbRelation(
                relation_type="SIMILAR",
                tmdb_id=int(rel["id"]),
                media_type="tv",
                title_romaji=rel.get("name") or rel.get("original_name"),
                season_year=int(first_air[:4]) if len(first_air) >= 4 else None,
            )
        )
    return relations


class TmdbClient:
    """Client TMDB v3 : ``/search/tv`` pour chercher, ``/tv/{id}`` pour la
    fiche complète. Sémaphore de 4 : reste très loin du plafond de la clé."""

    def __init__(
        self, api_key: str, *, api_url: str = "https://api.themoviedb.org/3", timeout: float = 15.0
    ) -> None:
        self._api_key = api_key
        self._api_url = api_url.rstrip("/")
        self._timeout = timeout
        self._semaphore = asyncio.Semaphore(4)

    async def search(
        self, term: str, *, per_page: int = 5, language: str = _MATCH_LANGUAGE
    ) -> list[TmdbMedia]:
        """Recherche par titre. Les fiches sont maigres (id + noms + date) :
        suffisantes pour noter des candidats ; l'import complet appelle
        :meth:`get_by_id` sur le choix retenu.

        ``language`` par défaut en anglais, et ce n'est pas une négligence :
        cette méthode sert d'abord au rapprochement des releases, dont les
        noms de fichiers sont en romaji ou en anglais. Comparer « Frieren »
        à « Frieren et la Fête des Funérailles » ferait chuter le score. Les
        écrans qui *montrent* ces résultats passent ``fr-FR``.
        """
        return await self._search_endpoint("/search/tv", term, per_page=per_page, language=language)

    async def search_movies(
        self, term: str, *, per_page: int = 5, language: str = _MATCH_LANGUAGE
    ) -> list[TmdbMedia]:
        """Recherche parmi les longs métrages.

        Endpoint distinct chez TMDB : un film n'apparaît **jamais** dans
        ``/search/tv``. Sans cet appel, aucune release de film ne pouvait
        être rapprochée — c'était le premier motif d'échec en production,
        les deux titres les plus bloquants étant des films.
        """
        return await self._search_endpoint(
            "/search/movie", term, per_page=per_page, media_type="movie", language=language
        )

    async def _search_endpoint(
        self,
        path: str,
        term: str,
        *,
        per_page: int,
        media_type: str = "tv",
        language: str = _MATCH_LANGUAGE,
    ) -> list[TmdbMedia]:
        params = {
            "api_key": self._api_key,
            "query": term,
            "include_adult": "false",
            "language": language,
            "region": _REGION,
        }
        payload = await self._get(path, params, label=term)
        if payload is None:
            return []
        out: list[TmdbMedia] = []
        for node in payload.get("results") or []:
            if node.get("id") is None:
                continue
            prepared = _movie_node_as_tv(node) if media_type == "movie" else node
            media = _media_from_search_node(prepared)
            if media is None:
                continue
            out.append(media)
            if len(out) >= per_page:
                break
        return out

    async def get_by_id(self, tmdb_id: int, *, media_type: str = "tv") -> TmdbMedia | None:
        """Fiche complète en un appel grâce à ``append_to_response``.

        Utilisé par la résolution manuelle du panel et par le matcher au
        moment d'importer : c'est ici que credits/external_ids/translations
        arrivent, jamais depuis ``/search/tv``.
        """
        params = {
            "api_key": self._api_key,
            "language": _LANGUAGE,
            "region": _REGION,
            "append_to_response": (
                "credits,external_ids,translations,similar,images,alternative_titles"
            ),
            # ``fr`` en tete : sans lui, un logo ou une affiche localises
            # existent chez TMDB mais ne descendent jamais jusqu'a nous — la
            # fiche restait anglaise en image quand bien meme le texte etait
            # traduit.
            "include_image_language": "fr,en,ja,null",
        }
        path = f"/movie/{tmdb_id}" if media_type == "movie" else f"/tv/{tmdb_id}"
        payload = await self._get(path, params, label=str(tmdb_id))
        if payload is None:
            return None
        if media_type == "movie":
            payload = _movie_node_as_tv(payload)
        return _media_from_detail_node(payload)

    async def get_season(self, tmdb_id: int, season_number: int) -> list[TmdbEpisodeMeta]:
        params = {
            "api_key": self._api_key,
            "language": _LANGUAGE,
        }
        payload = await self._get(
            f"/tv/{tmdb_id}/season/{season_number}", params, label=f"{tmdb_id}/s{season_number}"
        )
        if payload is None:
            return []
        out: list[TmdbEpisodeMeta] = []
        for ep in payload.get("episodes") or []:
            overview = (ep.get("overview") or "").strip() or None
            # TMDB season language is fr-FR, so overview is FR if exists else fallback logic via translations? Season has no translations, but we keep as is
            out.append(
                TmdbEpisodeMeta(
                    season_number=int(ep.get("season_number") or season_number),
                    episode_number=int(ep.get("episode_number") or 0),
                    name=ep.get("name") or None,
                    name_fr=ep.get("name") if ep.get("overview") else None,
                    overview=overview,
                    overview_fr=overview,
                    air_date=ep.get("air_date"),
                    still_path=ep.get("still_path"),
                    vote_average=ep.get("vote_average"),
                    vote_count=ep.get("vote_count"),
                    runtime=ep.get("runtime"),
                )
            )
        return out

    async def get_episode_images(
        self, tmdb_id: int, season_number: int, episode_number: int
    ) -> list[TmdbImage]:
        """Toutes les vignettes connues d'un épisode.

        Demandées à l'ouverture du sélecteur, et non rangées à l'ingestion
        comme les affiches : il faudrait un appel par épisode, soit des
        milliers pour un catalogue ordinaire, pour des images qu'on ne
        choisit presque jamais. Sans ``language`` : les vignettes n'ont en
        général pas de langue, et un filtre les ferait disparaître.
        """
        payload = await self._get(
            f"/tv/{tmdb_id}/season/{season_number}/episode/{episode_number}/images",
            {"api_key": self._api_key},
            label=f"{tmdb_id}/s{season_number}e{episode_number}",
        )
        if payload is None:
            return []
        return _stills(payload)

    async def _get(self, path: str, params: dict[str, str], *, label: str) -> dict[str, Any] | None:
        url = f"{self._api_url}{path}"
        async with self._semaphore:
            try:
                async with httpx.AsyncClient(timeout=self._timeout) as client:
                    response = await client.get(url, params=params)
            except httpx.HTTPError as exc:
                tmdb_requests_total.labels(result="error").inc()
                log.warning("tmdb.unreachable", term=label, error=str(exc))
                return None

        if response.status_code == 429:
            tmdb_requests_total.labels(result="rate_limited").inc()
            retry_after = response.headers.get("Retry-After", "1")
            log.warning("tmdb.rate_limited", retry_after=retry_after)
            return None
        if response.status_code == 404:
            tmdb_requests_total.labels(result="not_found").inc()
            return None
        if response.status_code >= 400:
            tmdb_requests_total.labels(result="error").inc()
            log.warning("tmdb.http_error", status=response.status_code, url=url)
            return None

        tmdb_requests_total.labels(result="ok").inc()
        payload: dict[str, Any] = response.json()
        return payload
