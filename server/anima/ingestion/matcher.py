"""Rapprochement d'un titre de release avec une œuvre du catalogue.

C'est l'étage qui décide si « The Worlds Strongest Rearguard » et « Sekai
Saikyou no Kouei Meikyuukoku no Shinjin Tansakusha » désignent la même chose.
S'il se trompe par excès de prudence, le catalogue se remplit de doublons ;
s'il se trompe par excès de confiance, deux séries sans rapport fusionnent —
et l'utilisateur voit les épisodes de l'une sous le titre de l'autre.

Trois étages, du moins cher au plus cher
----------------------------------------
1. **Table d'alias** — égalité exacte sur titre normalisé. Aucun appel réseau.
   C'est le cas courant une fois le système rodé.
2. **TMDB** — sur échec, recherche distante, puis notation par similarité.
   Tous les libellés rencontrés sont alors enregistrés comme alias : le
   système apprend, et le même titre ne repassera plus jamais par ici.
3. **File d'attente humaine** — en dessous du seuil de confiance, on refuse
   de deviner et on dépose un :class:`PendingMatch`. Rien n'est jeté, rien
   n'est fusionné à tort ; l'administration tranche en un clic.
"""

from __future__ import annotations

import re
import uuid
from dataclasses import dataclass, field
from typing import Any

from rapidfuzz import fuzz
from sqlalchemy import ColumnElement, func, select
from sqlalchemy.dialects.postgresql import array
from sqlalchemy.dialects.postgresql import insert as pg_insert
from sqlalchemy.ext.asyncio import AsyncSession

from anima.core.clock import utcnow
from anima.core.config import Settings
from anima.core.logging import get_logger
from anima.db.types import AnimeKind, AnimeStatus, SeasonName
from anima.ingestion.normalize import normalize_title
from anima.ingestion.parser import ParsedRelease
from anima.integrations.tmdb import TmdbCharacter, TmdbClient, TmdbMedia
from anima.integrations.tmdb_genres import slug_and_english
from anima.models.catalog import (
    Anime,
    AnimeAlias,
    AnimeSeason,
    Character,
    CharacterVoiceActor,
    Episode,
    Genre,
    anime_genres,
)
from anima.models.ingestion import PendingMatch

log = get_logger(__name__)


def _tmdb_compartment(media_type: str) -> ColumnElement[bool]:
    # OAV, ONA et épisodes spéciaux partagent les numéros de /tv.
    if media_type == "movie":
        return Anime.kind == AnimeKind.MOVIE
    return Anime.kind != AnimeKind.MOVIE


def _images_payload(media: TmdbMedia) -> list[dict[str, Any]]:
    """Les variantes d'illustration, sous la forme rangée en base.

    Des dictionnaires plats et non les objets du client TMDB : ``extra`` est
    du JSON, et une colonne JSON qu'on ne peut relire sans importer le module
    qui l'a écrite est une dette, pas un stockage.
    """
    return [
        {
            "kind": img.kind,
            "path": img.file_path,
            "lang": img.lang,
            "width": img.width,
            "height": img.height,
            "vote_average": img.vote_average,
            "vote_count": img.vote_count,
        }
        for img in media.images
    ]


def refresh_automatic_images(anime: Anime, media: TmdbMedia) -> bool:
    """Reclasse les anciens visuels TMDB et conserve les visuels ajoutés manuellement."""
    extra = anime.extra or {}
    previous = extra.get("images")
    old_images = (
        [image for image in previous if isinstance(image, dict)]
        if isinstance(previous, list)
        else []
    )
    new_images = _images_payload(media)
    refreshed_kinds = {image["kind"] for image in new_images}
    variants = [*new_images, *(img for img in old_images if img.get("kind") not in refreshed_kinds)]
    changed = False
    for kind, attribute in (
        ("poster", "cover_image_url"),
        ("backdrop", "banner_image_url"),
        ("logo", "logo_image_url"),
    ):
        current = getattr(anime, attribute)
        selected = getattr(media, attribute)
        if not selected or current == selected:
            continue
        automatic = False
        if current:
            prefix = "https://image.tmdb.org/t/p/"
            if current.startswith(prefix):
                size, _, path = current.removeprefix(prefix).partition("/")
                automatic = size in {"w185", "w342", "w780"} or any(
                    variant.get("kind") == kind and variant.get("path") == f"/{path}"
                    for variant in (*old_images, *new_images)
                )
        if not current or automatic:
            setattr(anime, attribute, selected)
            changed = True

    if new_images and previous != variants:
        anime.extra = {**extra, "images": variants}
        changed = True
    return changed


def _parse_date(s: str | None) -> Any:
    if not s:
        return None
    try:
        from datetime import date as _date

        return _date.fromisoformat(s)
    except Exception:
        return None


FORMAT_TO_KIND = {
    "TV": AnimeKind.TV,
    "TV_SHORT": AnimeKind.TV,
    "MOVIE": AnimeKind.MOVIE,
    "OVA": AnimeKind.OVA,
    "ONA": AnimeKind.ONA,
    "SPECIAL": AnimeKind.SPECIAL,
}

STATUS_MAP = {
    "RELEASING": AnimeStatus.RELEASING,
    "FINISHED": AnimeStatus.FINISHED,
    "NOT_YET_RELEASED": AnimeStatus.NOT_YET_RELEASED,
    "CANCELLED": AnimeStatus.CANCELLED,
    "HIATUS": AnimeStatus.RELEASING,
}

#: Formats qui ne doivent jamais devenir leur propre fiche s'ils se
#: rattachent à une œuvre déjà cataloguée — un OAV est une extension d'une
#: série, pas une œuvre à part entière.
_ATTACHABLE_KINDS = frozenset({AnimeKind.OVA, AnimeKind.ONA, AnimeKind.SPECIAL})

#: Relations TMDB qui désignent une appartenance à la même franchise.
#: TMDB n'expose qu'un ``similar`` (recommandations éditoriales, la plupart
#: intra-franchise) : c'est la seule piste de rattachement disponible.
_ATTACHABLE_RELATIONS = frozenset({"SIMILAR"})

#: Libellé de saison affiché pour un contenu rattaché, selon son format
#: réel — un ONA étiqueté « OAV » serait une erreur factuelle visible.
_SEASON_TITLE_BY_KIND = {
    AnimeKind.OVA: "OAV",
    AnimeKind.ONA: "ONA",
    AnimeKind.SPECIAL: "Épisode spécial",
}


@dataclass(slots=True)
class MatchResult:
    anime_id: uuid.UUID | None
    created: bool = False
    pending: bool = False
    confidence: float = 0.0
    candidates: list[dict[str, Any]] = field(default_factory=list)
    #: Saison sous laquelle l'épisode doit être classé — déterminée ici plutôt
    #: que par le pipeline, car seul ce module sait qu'un OAV a été rattaché à
    #: la saison N+1 d'une autre œuvre plutôt qu'à sa propre saison 1.
    season_number: int | None = None

    @property
    def resolved(self) -> bool:
        return self.anime_id is not None


#: Ce qui n'est jamais un titre, quoi qu'en dise la parenthèse finale.
#:
#: Le flux range dans cette parenthèse aussi bien des noms alternatifs — la
#: meilleure clé de rapprochement qu'il offre — que des précisions techniques.
#: Rien ne les distingue par la forme, et « 1080p », « 8bit », « MP4 »,
#: « BDMV Extendable » et « HTML5 Compat » se sont retrouvés enregistrés
#: comme alias d'une œuvre. Le prix est élevé : un alias est **unique** dans
#: toute la base, donc la première release qui écrit « 1080p » s'approprie ce
#: mot pour toutes les autres.
_ALIAS_NOISE_TOKENS = frozenset(
    {
        "1080p", "720p", "480p", "2160p", "1440p", "4k", "uhd", "hd", "sd",
        "8bit", "10bit", "8 bit", "10 bit", "hi10p", "hi10",
        "mp4", "mkv", "avi", "ogm", "webm", "iso",
        "bdmv", "bdrip", "bluray", "webrip", "webdl", "web dl", "hdtv",
        "x264", "x265", "h264", "h265", "hevc", "avc", "av1", "vp9",
        "aac", "flac", "opus", "ac3", "eac3", "ddp", "dts",
        "html5", "compat", "extendable", "batch", "repack", "remux",
        "dual audio", "multi audio", "multisub", "multi sub", "softsub",
        "hardsub", "raw", "uncensored", "censored", "complete", "final",
    }
)


def _est_du_bruit_technique(normalized: str) -> bool:
    """Ce libellé ne décrit-il qu'un format, jamais une œuvre ?

    La règle porte sur la **totalité** du libellé : « 8bit » est du bruit,
    « Bit Player » n'en est pas. Un titre dont tous les mots sont techniques
    n'est pas un titre — c'est une ligne de spécifications qui a franchi la
    mauvaise porte.
    """
    mots = normalized.split()
    if not mots:
        return True
    if normalized in _ALIAS_NOISE_TOKENS:
        return True
    return all(mot in _ALIAS_NOISE_TOKENS for mot in mots)


#: Séparateurs derrière lesquels commence un sous-titre, pas une œuvre.
#:
#: Le tiret entouré d'espaces et le deux-points sont les deux façons dont les
#: groupes accolent un nom d'arc ou de film au nom de la série. Un tiret sans
#: espaces appartient au nom lui-même (« Yoroi-Shinden »), et c'est pourquoi
#: les espaces font partie du motif.
_SUBTITLE_SPLIT_RE = re.compile(r"\s+[-–—]\s+|\s*:\s+")

#: Ce que coûte un désaccord de format quand la release **annonce** sa
#: structure (« S01 », « - 12 »).
#:
#: Là, le désaccord est une contradiction : une release épisodique n'est pas
#: un film homonyme. Le malus doit pouvoir refuser, et il le fait — c'est ce
#: qui a laissé passer « Followers S01 » vers un film du même nom le jour où
#: il a été adouci sans distinction.
_MALUS_FORMAT_ANNONCE = 0.8

#: Ce qu'il coûte quand le format n'est qu'une **déduction** faite sur une
#: absence de marqueur.
#:
#: Assez pour classer un film derrière une série à titre égal, pas assez pour
#: faire tomber une correspondance exacte sous le seuil. Une supposition
#: départage ; elle ne réfute pas.
_MALUS_FORMAT_DEDUIT = 0.95


def _titres_raccourcis(titres: list[str]) -> list[str]:
    """Ce qui précède le sous-titre, quand il y en a un.

    Rend une liste vide s'il n'y a rien à raccourcir — le rattrapage ne
    coûte alors aucun appel. Un fragment de moins de quatre caractères est
    écarté : « A - Quelque chose » ne se cherche pas sous « A ».
    """
    sortie: list[str] = []
    for titre in titres:
        tete = _SUBTITLE_SPLIT_RE.split(titre, maxsplit=1)[0].strip()
        if len(tete) >= 4 and tete != titre.strip() and tete not in sortie:
            sortie.append(tete)
    return sortie


class AnimeMatcher:
    def __init__(
        self,
        session: AsyncSession,
        settings: Settings,
        tmdb: TmdbClient | None = None,
    ) -> None:
        self._session = session
        self._settings = settings
        self._tmdb = tmdb

    # ─────────────────────────────────────────────────────────────────────
    async def match_catalogued(self, parsed: ParsedRelease) -> MatchResult | None:
        if hit := await self._lookup_alias(parsed):
            anime_id, alias_season = hit
            # Le marqueur du titre courant fait autorité s'il en porte un
            # (« S03E02 »). À défaut — cas d'un OAV ou d'un contenu sans
            # numérotation — on retombe sur la saison mémorisée par l'alias,
            # assignée lors du tout premier rattachement. Sans ce repli, un
            # OAV déjà rattaché recréerait un épisode différent à chaque
            # re-collecte : la saison assignée ne serait jamais retrouvée.
            season_number = (
                parsed.season_number if parsed.season_number is not None else alias_season
            )
            return MatchResult(anime_id=anime_id, confidence=1.0, season_number=season_number)

        # Deuxième étage, avant tout appel réseau : les noms alternatifs que
        # TMDB nous a donnés pour les œuvres déjà cataloguées.
        if par_autre_nom := await self._lookup_alt_title(parsed):
            return MatchResult(
                anime_id=par_autre_nom, confidence=1.0, season_number=parsed.season_number
            )

        return None

    async def match(self, parsed: ParsedRelease) -> MatchResult:
        if match := await self.match_catalogued(parsed):
            return match

        if self._tmdb is None:
            await self._enqueue_pending(parsed, candidates=[])
            return MatchResult(anime_id=None, pending=True)

        media, score = await self._search_tmdb(parsed)
        if media is not None and score >= self._settings.tmdb_match_threshold:
            # La fiche issue de ``/search/tv`` est maigre (titres + date) :
            # on hydrate via ``/tv/{id}`` avant d'importer, sinon synopsis,
            # personnages, statut et prochaine diffusion manqueraient toujours.
            full = await self._tmdb.get_by_id(media.tmdb_id, media_type=media.media_type)
            if full is not None:
                media = full
            anime_id, created, season_number = await self._upsert_from_media(media, parsed)
            return MatchResult(
                anime_id=anime_id, created=created, confidence=score, season_number=season_number
            )

        candidates = await self._build_candidates(parsed)
        await self._enqueue_pending(parsed, candidates=candidates)
        return MatchResult(anime_id=None, pending=True, confidence=score, candidates=candidates)

    async def import_by_tmdb_id(
        self, tmdb_id: int, *, parsed: ParsedRelease, media_type: str = "tv"
    ) -> uuid.UUID:
        """Importe une œuvre désignée explicitement par un humain.

        Chemin distinct de :meth:`match` : ici il n'y a plus rien à deviner,
        quelqu'un a tranché. On importe la fiche et on enregistre les alias
        pour que le cas ne se représente jamais.

        ``media_type`` n'est pas décoratif : chez TMDB, ``/tv/1234`` et
        ``/movie/1234`` désignent deux œuvres sans rapport. L'omettre revenait
        à importer une série au hasard dès qu'on choisissait un film.
        """
        existing = (
            await self._session.execute(
                select(Anime.id).where(Anime.tmdb_id == tmdb_id, _tmdb_compartment(media_type))
            )
        ).scalar_one_or_none()
        if existing is not None:
            await self._register_aliases(
                existing,
                raw_titles=[parsed.work_title, *parsed.synonyms],
                season_number=parsed.season_number,
            )
            return existing

        if self._tmdb is None:
            raise LookupError("Aucun client TMDB disponible pour l'import.")
        media = await self._tmdb.get_by_id(tmdb_id, media_type=media_type)
        if media is None:
            raise LookupError(f"TMDB ne connaît pas l'identifiant {tmdb_id}.")

        # Un choix explicite prime sur les suggestions « similaires » de TMDB.
        anime_id, _, _ = await self._upsert_from_media(media, parsed, explicit=True)
        return anime_id

    async def refresh_airing(self, anime: Anime, media: TmdbMedia) -> None:
        """Remet à jour ce qui **vit** sur une œuvre déjà cataloguée.

        Utilisé par le job périodique qui resynchronise les œuvres en
        diffusion : seuls le statut et la prochaine diffusion sont réécrits,
        jamais les champs descriptifs (titre, synopsis…), qu'un correctif
        manuel du panel aurait pu ajuster — les effacer au passage suivant
        romprait la promesse que ce correctif reste en place.
        """
        anime.status = STATUS_MAP.get(media.status or "", anime.status)
        anime.next_airing_at = media.next_airing_at
        anime.next_airing_episode = media.next_airing_episode
        anime.metadata_synced_at = utcnow()

    # ─────────────────────────────────────────────────────────────────────
    async def _lookup_alias(self, parsed: ParsedRelease) -> tuple[uuid.UUID, int | None] | None:
        """Cherche l'œuvre par ses alias, **titre principal d'abord**.

        L'ordre n'était pas respecté, et c'est ce qui a fait basculer six
        séries sous une septième. ``match_candidates`` place soigneusement le
        titre principal en tête, puis les synonymes ; un ``IN (...)`` suivi
        d'un ``first()`` jetait cet ordre et laissait la base rendre la ligne
        qu'elle voulait.

        Le jour où l'étiquette « (Weekly) » — que Judas et Trix collent à
        toutes leurs publications — s'est retrouvée enregistrée comme alias
        d'une œuvre, cette œuvre a capté toutes les séries portant la même
        étiquette : le synonyme parasite gagnait aussi souvent que le vrai
        titre.

        Le titre principal fait donc autorité. Un synonyme ne décide que si
        le titre principal, lui, n'est connu de personne.
        """
        candidats = parsed.match_candidates
        if not candidats:
            return None

        stmt = select(
            AnimeAlias.anime_id, AnimeAlias.season_number, AnimeAlias.normalized_title
        ).where(AnimeAlias.normalized_title.in_(candidats))
        rows = (await self._session.execute(stmt)).all()
        if not rows:
            return None

        rang = {nom: position for position, nom in enumerate(candidats)}
        meilleure = min(rows, key=lambda row: rang.get(row.normalized_title, len(rang)))
        return (meilleure.anime_id, meilleure.season_number)

    async def _lookup_alt_title(self, parsed: ParsedRelease) -> uuid.UUID | None:
        """Rapproche par les autres noms connus d'une œuvre déjà cataloguée.

        Sans cet étage, une release nommée en romaji ne trouvait rien. La
        table d'alias ne la connaissait pas, et la recherche TMDB répond en
        anglais : confronter « Tensei Shitara Slime Datta Ken » à « That Time
        I Got Reincarnated as a Slime » donne une similarité si faible que le
        rapprochement était refusé — à raison, mais l'œuvre restait sans
        sources.

        Le nom d'une franchise est porté par toutes ses entrées : la série,
        ses films, ses OAV. La série l'emporte, parce que c'est elle que
        désigne un nom sans qualificatif — un film se nomme toujours par son
        sous-titre.
        """
        noms = set(parsed.match_candidates)
        if not noms:
            return None

        rows = (
            await self._session.execute(
                select(Anime.id, Anime.kind, Anime.extra["alt_titles_norm"]).where(
                    Anime.extra["alt_titles_norm"].has_any(array(tuple(noms)))
                )
            )
        ).all()
        if not rows:
            return None

        # Une série d'abord ; à défaut, la première venue.
        for row in rows:
            if row.kind is AnimeKind.TV:
                return uuid.UUID(str(row.id))
        return uuid.UUID(str(rows[0].id))

    async def _search_tmdb(self, parsed: ParsedRelease) -> tuple[TmdbMedia | None, float]:
        """Interroge TMDB et note la meilleure correspondance.

        On essaie les synonymes romaji d'abord : ce sont les titres que TMDB
        indexe réellement. Le titre commercial anglais, lui, varie d'un
        distributeur à l'autre et donne des correspondances bien plus floues.
        """
        assert self._tmdb is not None
        best: TmdbMedia | None = None
        best_score = 0.0

        # Un film n'apparaît jamais dans ``/search/tv`` : sans cet aiguillage,
        # aucune release de long métrage ne pouvait être rapprochée. On
        # interroge d'abord l'endpoint correspondant au format détecté, puis
        # l'autre — le format se lit dans le nom du fichier, il arrive qu'il
        # mente.
        endpoints = (
            (self._tmdb.search_movies, self._tmdb.search)
            if parsed.is_movie
            else (self._tmdb.search, self._tmdb.search_movies)
        )

        for search in endpoints:
            for term in parsed.tmdb_query_titles[:3]:
                for media in await search(term):
                    score = self._similarity(parsed, media)
                    if score > best_score:
                        best, best_score = media, score
                if best_score >= 0.97:
                    return best, best_score
            # Le second endpoint ne sert que de rattrapage : s'il y a déjà
            # une correspondance franche, inutile de doubler les appels.
            if best_score >= 0.85:
                break

        seuil = self._settings.tmdb_match_threshold
        if best_score < seuil:
            best, best_score = await self._second_regard(parsed, best, best_score)
        return best, best_score

    #: Plancher d'hydratation pour une fiche **sans genre connu**.
    #:
    #: En deçà, elle n'a probablement rien à voir et l'appel serait perdu.
    _SECOND_REGARD_PLANCHER = 0.55

    async def _second_regard(
        self, parsed: ParsedRelease, best: TmdbMedia | None, best_score: float
    ) -> tuple[TmdbMedia | None, float]:
        """Deux rattrapages, quand la recherche ordinaire n'a pas convaincu.

        Ils ne coûtent que dans les cas qui allaient échouer de toute façon :
        une recherche qui aboutit n'y passe jamais.

        **Le nom complet.** La fiche rendue par ``/search`` est maigre — deux
        ou trois titres. Sa fiche complète en porte une douzaine, et c'est
        souvent l'un d'eux qui correspond au nom sous lequel le monde publie.
        On la rapatrie pour renoter, plutôt que de refuser une œuvre juste.

        **Le titre raccourci.** Les groupes accolent volontiers un sous-titre
        au nom de la série — « Kenichi The Mightiest Disciple - The Attack of
        Darkness ». TMDB ne connaît que la série, et la chaîne entière ne lui
        rend **rien du tout**. On réessaie donc sur ce qui précède le tiret.
        """
        assert self._tmdb is not None
        seuil = self._settings.tmdb_match_threshold

        # Une fiche d'**animation** rendue par TMDB pour notre propre requête
        # mérite l'appel quel que soit son score.
        #
        # Le score compare des libellés ; le fait que TMDB ait sorti cette
        # fiche-là est une information d'une autre nature, et souvent
        # meilleure. « Shin no Nakama » est l'abréviation d'un titre de
        # quatorze mots : la ressemblance textuelle tombe à 0,19, et TMDB
        # rend pourtant la bonne œuvre du premier coup — parce que lui la
        # connaît sous ses deux noms. Le plancher écartait donc précisément
        # le cas où le rattrapage sert.
        anime = best is not None and "Animation" in (best.genres or [])
        if best is not None and (anime or best_score >= self._SECOND_REGARD_PLANCHER):
            complete = await self._tmdb.get_by_id(best.tmdb_id, media_type=best.media_type)
            if complete is not None:
                renote = self._similarity(parsed, complete)
                if renote > best_score:
                    best, best_score = complete, renote
                    if best_score >= seuil:
                        return best, best_score

        for court in _titres_raccourcis(parsed.tmdb_query_titles[:2]):
            for media in await self._tmdb.search(court):
                score = self._similarity(parsed, media)
                # Un titre raccourci est une hypothèse : on ne lui accorde la
                # victoire que s'il fait mieux que le titre entier.
                if score > best_score:
                    best, best_score = media, score
            if best_score >= seuil:
                break

        return best, best_score

    def _similarity(self, parsed: ParsedRelease, media: TmdbMedia) -> float:
        """Score de 0 à 1 entre un titre analysé et une entrée TMDB.

        On retient le **meilleur** appariement parmi tous les couples de
        libellés : le flux et TMDB ne s'accordent presque jamais sur la
        même variante du titre, mais il suffit qu'un couple corresponde.
        """
        ours = [normalize_title(t) for t in parsed.tmdb_query_titles]
        # ``alt_titles`` en plus de ``all_titles`` : les noms alternatifs de
        # TMDB ne peuvent pas devenir des alias — un film y porte le nom de
        # sa série — mais rien n'empêche de s'en servir pour **noter**.
        #
        # C'est même souvent le seul terrain d'entente : TMDB range « Ginga e
        # Kickoff » sous « Galaxy Kickoff!! », son nom de distribution
        # anglais. Le romaji, celui sous lequel tout le monde publie, n'est
        # que dans les noms alternatifs. Sans eux, la note plafonnait à 0,69
        # pour un seuil à 0,86 : l'œuvre était juste, et refusée.
        theirs = [normalize_title(t) for t in (*media.all_titles, *media.alt_titles)]
        if not ours or not theirs:
            return 0.0

        best = max(fuzz.token_set_ratio(a, b) / 100.0 for a in ours for b in theirs if a and b)

        # Garde-fou animation : fiche technique doit contenir Animation.
        # TMDB référence talk/live-action sous /search/tv ; "Weekly"
        # (Talk, 52823) ou One Piece live-action (111110, sans Animation)
        # passent sinon devant l'anime (37854, Animation) car plus populaires.
        if media.genres and "Animation" not in media.genres:
            best *= 0.05

        # Cohérence de format : elle départage, elle ne veto pas.
        #
        # Le malus valait 0,8 — assez pour faire tomber une correspondance
        # **exacte** de 1,0 à 0,8, sous un seuil fixé à 0,86. « Mieruko chan
        # (2025) », sans marqueur d'épisode, était lu comme un film et refusé
        # face à « Mieruko-chan », dont le titre est pourtant le même mot pour
        # mot.
        #
        # Or ce format n'est qu'une **déduction faite sur un nom de fichier**,
        # là où l'égalité des titres est une observation. Une déduction ne
        # doit pas annuler une observation ; elle doit seulement trancher
        # entre deux observations équivalentes — ce qu'un malus léger fait
        # tout aussi bien, puisqu'il conserve l'ordre entre candidats.
        #
        # Reste à distinguer ce que la release **affirme** de ce qu'on en
        # déduit. « Followers S01 » annonce des épisodes : le rapprocher d'un
        # film homonyme est une contradiction, et mérite le malus fort. « Mieruko
        # chan (2025) » n'annonce rien du tout — le format n'y est qu'une
        # supposition tirée d'une absence, et une supposition ne doit pas
        # écarter une correspondance exacte.
        annonce = parsed.season_number is not None or parsed.episode_number is not None
        malus = _MALUS_FORMAT_ANNONCE if annonce else _MALUS_FORMAT_DEDUIT

        if parsed.is_movie and media.format not in {"MOVIE", "SPECIAL", "OVA"}:
            best *= malus
        if not parsed.is_movie and media.format == "MOVIE":
            best *= malus
        return round(best, 4)

    # ─────────────────────────────────────────────────────────────────────
    async def _upsert_from_media(
        self, media: TmdbMedia, parsed: ParsedRelease, *, explicit: bool = False
    ) -> tuple[uuid.UUID, bool, int]:
        """Rattache l'œuvre à sa fiche, puis enregistre tous ses alias.

        Un OAV/ONA/spécial qui se rattache à une œuvre déjà cataloguée ne crée
        **jamais** sa propre fiche : c'est une extension de la série, pas une
        œuvre. Le format seul ne suffit pas à en décider — encore faut-il que
        la relation TMDB pointe vers quelque chose que nous connaissons
        déjà (voir :meth:`_resolve_attachment`). À défaut, il devient sa
        propre fiche comme n'importe quelle autre œuvre : c'est un repli
        honnête, pas un échec — un futur passage de fusion (voir
        ``scripts/merge_orphan_extras.py``) pourra le rattacher rétroactivement
        une fois son parent connu.
        """
        kind = FORMAT_TO_KIND.get(media.format or "", AnimeKind.TV)

        if not explicit and kind in _ATTACHABLE_KINDS:
            attachment = await self._resolve_attachment(media)
            if attachment is not None:
                parent_id, season_number = attachment
                await self._register_season(
                    parent_id,
                    media,
                    season_number=season_number,
                    title=_SEASON_TITLE_BY_KIND[kind],
                )
                await self._register_aliases(
                    parent_id,
                    raw_titles=[parsed.work_title, *parsed.synonyms, *media.all_titles],
                    season_number=season_number,
                )
                return parent_id, False, season_number

        existing = (
            await self._session.execute(
                select(Anime).where(
                    Anime.tmdb_id == media.tmdb_id, _tmdb_compartment(media.media_type)
                )
            )
        ).scalar_one_or_none()

        created = False
        if existing is None:
            existing = Anime(
                tmdb_id=media.tmdb_id,
                mal_id=media.mal_id,
                canonical_title=(media.title_english or media.title_romaji or parsed.work_title),
                title_romaji=media.title_romaji,
                title_english=media.title_english,
                title_native=media.title_native,
                title_fr=media.title_fr,
                # Le texte de recherche, lui, prend tous les noms connus :
                # trouver une œuvre en tapant son romaji ne risque rien,
                # contrairement à en faire un alias.
                search_text=" ".join(
                    filter(None, (*media.all_titles, *media.alt_titles))
                )[:4_000],
                kind=kind,
                status=STATUS_MAP.get(media.status or "", AnimeStatus.RELEASING),
                synopsis_fr=media.synopsis_fr or media.description,
                synopsis_en=media.synopsis_en or media.description,
                cover_image_url=media.cover_image_url,
                banner_image_url=media.banner_image_url,
                logo_image_url=media.logo_image_url,
                color_hex=media.color_hex,
                season_year=media.season_year,
                season_name=(SeasonName(media.season.lower()) if media.season else None),
                average_score=media.average_score,
                external_popularity=media.popularity,
                tagline=media.tagline,
                homepage=media.homepage,
                in_production=bool(media.in_production)
                if media.in_production is not None
                else False,
                original_language=media.original_language,
                origin_country=list(media.origin_country or []),
                languages=list(media.languages or []),
                number_of_episodes=media.number_of_episodes,
                number_of_seasons=media.number_of_seasons,
                vote_count=media.vote_count,
                episode_run_time=list(media.episode_run_time or []),
                tmdb_type=media.type,
                last_air_date=_parse_date(media.last_air_date) if media.last_air_date else None,
                networks=list(media.networks or []),
                created_by=list(media.created_by or []),
                studios=media.studios,
                next_airing_at=media.next_airing_at,
                next_airing_episode=media.next_airing_episode,
                extra={
                    "tmdb_genres": media.genres,
                    "alt_titles": media.alt_titles,
                    # La forme normalisée est ce que le rapprochement
                    # interroge ; la garder à côté évite de normaliser
                    # cinquante titres à chaque release analysée.
                    "alt_titles_norm": [normalize_title(t) for t in media.alt_titles],
                    "images": _images_payload(media),
                },
            )
            self._session.add(existing)
            await self._session.flush()
            created = True
        else:
            # Déjà connue : on ne réécrit pas ses métadonnées descriptives
            # (un correctif manuel du panel ne doit pas être effacé au passage
            # suivant), mais ce qui vit — statut, prochaine diffusion — reste
            # à rafraîchir tant qu'on a des données TMDB sous la main.
            refresh_automatic_images(existing, media)
            # Synopsis : TMDB possede le FR — on remplace tout par FR si
            # disponible (user request : les synopsis etaient en anglais).
            fr = media.synopsis_fr or media.description
            en = media.synopsis_en or media.description
            if fr:
                existing.synopsis_fr = fr
            if en:
                existing.synopsis_en = en
            if media.title_fr and not existing.title_fr:
                existing.title_fr = media.title_fr
            await self.refresh_airing(existing, media)
            for field in (
                "tagline",
                "homepage",
                "in_production",
                "original_language",
                "origin_country",
                "languages",
                "number_of_episodes",
                "number_of_seasons",
                "vote_count",
                "episode_run_time",
                "tmdb_type",
                "last_air_date",
                "networks",
                "created_by",
            ):
                if field in (
                    "origin_country",
                    "languages",
                    "networks",
                    "created_by",
                    "episode_run_time",
                ):
                    val = getattr(media, field, None)
                    if val:
                        setattr(existing, field, list(val) if not isinstance(val, list) else val)
                    continue
                if field == "last_air_date":
                    if media.last_air_date:
                        try:
                            from datetime import date as _d

                            val = _d.fromisoformat(media.last_air_date)
                        except Exception:
                            continue
                        setattr(existing, field, val)
                    continue
                if field == "in_production" and media.in_production is not None:
                    setattr(existing, field, bool(media.in_production))
                    continue
                val = getattr(media, field, None)
                if val not in (None, "", []):
                    tgt = "tmdb_type" if field == "tmdb_type" else field
                    setattr(existing, tgt, val)

        if media.characters:
            await self._register_characters(existing.id, media.characters)

        season_number = parsed.season_number or 1
        await self._register_season(existing.id, media, season_number=season_number)
        if self._tmdb is not None and getattr(media, "seasons_meta", None):
            for s in media.seasons_meta:
                try:
                    s_num = (
                        s.get("season_number")
                        if isinstance(s, dict)
                        else getattr(s, "season_number", None)
                    )
                    if s_num is None or s_num == 0:
                        continue
                    eps = await self._tmdb.get_season(media.tmdb_id, int(s_num))
                    for em in eps:
                        await self.upsert_tmdb_episode(existing.id, int(s_num), em)
                except Exception:
                    continue
        await self._sync_genres(existing, media)
        await self.sync_seasons(existing.id, media)

        # Tous les libellés vus deviennent des alias : c'est ce qui rend le
        # prochain passage gratuit.
        await self._register_aliases(
            existing.id,
            raw_titles=[parsed.work_title, *parsed.synonyms, *media.all_titles],
            season_number=parsed.season_number,
        )
        return existing.id, created, season_number

    async def sync_genres(self, anime: Anime, media: TmdbMedia) -> None:
        """Rattache une œuvre à ses genres. Publique pour la complétion."""
        await self._sync_genres(anime, media)

    async def _sync_genres(self, anime: Anime, media: TmdbMedia) -> None:
        """Range les genres TMDB en base et les rattache à l'œuvre.

        Ils n'étaient jusqu'ici que recopiés dans ``extra`` : la table de
        liaison restait vide, aucune fiche n'affichait de genre, et le calcul
        d'affinité de :class:`TasteService` — qui pèse d'abord les genres —
        travaillait sur des listes vides pour tout le catalogue.

        Le libellé français vient de TMDB, qui traduit ; le slug et le nom
        anglais viennent de notre référentiel, qui ne change pas. Un genre
        que TMDB ajouterait sans qu'on le connaisse est ignoré plutôt
        qu'inventé : lui fabriquer un slug le dupliquerait à la révision
        suivante.
        """
        if not media.genres_meta:
            return

        wanted: list[uuid.UUID] = []
        for genre in media.genres_meta:
            reference = slug_and_english(genre.tmdb_id)
            if reference is None:
                log.debug("matcher.genre_inconnu", tmdb_id=genre.tmdb_id, nom=genre.name)
                continue
            slug, name_en = reference
            stmt = (
                pg_insert(Genre)
                .values(slug=slug, name_fr=genre.name, name_en=name_en)
                .on_conflict_do_update(
                    index_elements=[Genre.slug],
                    # Le libellé français suit les révisions de TMDB ; le slug,
                    # lui, est la clé et ne bouge jamais.
                    set_={"name_fr": genre.name},
                )
                .returning(Genre.id)
            )
            genre_id = (await self._session.execute(stmt)).scalar_one()
            wanted.append(genre_id)

        if not wanted:
            return

        # Les liaisons déjà posées sont laissées en place : ré-insérer sans
        # cette clause ferait échouer la transaction sur la clé primaire
        # composite dès la deuxième rencontre de l'œuvre.
        await self._session.execute(
            pg_insert(anime_genres)
            .values([{"anime_id": anime.id, "genre_id": gid} for gid in wanted])
            .on_conflict_do_nothing()
        )

    async def upsert_tmdb_episode(self, anime_id: Any, season_number: int, em: Any) -> None:
        """Écrit — ou complète — un épisode d'après TMDB.

        Ne remplace jamais une valeur connue par un vide. TMDB publie le
        titre d'un épisode des semaines avant sa diffusion, mais son résumé
        et son image seulement autour de la date de sortie : un même épisode
        est donc revu plusieurs fois, et chaque passage doit pouvoir ajouter
        sans effacer.
        """
        from datetime import date as _date

        air = None
        if getattr(em, "air_date", None):
            try:
                air = _date.fromisoformat(em.air_date)
            except Exception:
                air = None
        still = None
        if getattr(em, "still_path", None):
            still = f"https://image.tmdb.org/t/p/original{em.still_path}"
        overview = getattr(em, "overview", None) or getattr(em, "overview_en", None)
        overview_fr = getattr(em, "overview", None)
        stmt = pg_insert(Episode).values(
            id=uuid.uuid4(),
            anime_id=anime_id,
            season_number=season_number,
            episode_number=getattr(em, "episode_number", 1),
            title=getattr(em, "name", None) or None,
            title_fr=getattr(em, "name", None) or None,
            synopsis=overview_fr or overview,
            still_image_url=still,
            tmdb_vote_average=getattr(em, "vote_average", None),
            tmdb_vote_count=getattr(em, "vote_count", None),
            air_date=air,
        )
        # ``coalesce`` et non l'affectation directe : un passage plus tardif
        # de TMDB qui ne renvoie rien pour un champ effaçait ce qu'un passage
        # précédent avait su.
        stmt = stmt.on_conflict_do_update(
            constraint="uq_episodes_anime_id_season_number_episode_number",
            set_={
                "title": func.coalesce(stmt.excluded.title, Episode.title),
                "title_fr": func.coalesce(stmt.excluded.title_fr, Episode.title_fr),
                "synopsis": func.coalesce(stmt.excluded.synopsis, Episode.synopsis),
                "still_image_url": func.coalesce(
                    stmt.excluded.still_image_url, Episode.still_image_url
                ),
                "tmdb_vote_average": func.coalesce(
                    stmt.excluded.tmdb_vote_average, Episode.tmdb_vote_average
                ),
                "tmdb_vote_count": func.coalesce(
                    stmt.excluded.tmdb_vote_count, Episode.tmdb_vote_count
                ),
                "air_date": func.coalesce(stmt.excluded.air_date, Episode.air_date),
                # `onupdate` de l'ORM ne s'applique pas à un `ON CONFLICT`
                # écrit en Core : sans cette ligne, la date de mise à jour
                # resterait celle de l'import initial. Elle sert de marque de
                # dernier passage — c'est elle qui empêche de redemander
                # indéfiniment à TMDB une saison dont il n'a rien de plus.
                "updated_at": func.now(),
            },
        )
        await self._session.execute(stmt)

    async def _resolve_attachment(self, media: TmdbMedia) -> tuple[uuid.UUID, int] | None:
        """Retrouve où rattacher un OAV/ONA/spécial, ou décide qu'il n'y a rien.

        Idempotent en soi : si cet identifiant TMDB a déjà été rattaché lors
        d'un passage précédent, on retrouve son ``(anime_id, season_number)``
        existant plutôt que d'en attribuer un nouveau à chaque collecte —
        sinon le même OAV gagnerait une saison fantôme supplémentaire à
        chaque re-scrape. (Le cas du *re-scrape sans nouvel appel TMDB*,
        via la table d'alias, est traité séparément dans :meth:`match`.)
        """
        already = (
            await self._session.execute(
                select(AnimeSeason.anime_id, AnimeSeason.season_number)
                .join(Anime, Anime.id == AnimeSeason.anime_id)
                .where(AnimeSeason.tmdb_id == media.tmdb_id, _tmdb_compartment("tv"))
            )
        ).first()
        if already is not None:
            return already.anime_id, already.season_number

        candidate_ids = [
            r.tmdb_id
            for r in media.relations
            if r.media_type == "tv" and r.relation_type in _ATTACHABLE_RELATIONS
        ]
        if not candidate_ids:
            return None

        known = {
            row.tmdb_id: row.id
            for row in (
                await self._session.execute(
                    select(Anime.id, Anime.tmdb_id).where(
                        Anime.tmdb_id.in_(candidate_ids), _tmdb_compartment("tv")
                    )
                )
            ).all()
        }
        # L'ordre des relations telles que renvoyées par TMDB est respecté :
        # la première déjà connue de notre catalogue l'emporte, sans essayer
        # d'arbitrer entre plusieurs parents plausibles.
        for aid in candidate_ids:
            if (parent_id := known.get(aid)) is not None:
                return parent_id, await self._next_season_number(parent_id)
        return None

    async def _next_season_number(self, anime_id: uuid.UUID) -> int:
        current_max = await self._session.scalar(
            select(func.max(AnimeSeason.season_number)).where(AnimeSeason.anime_id == anime_id)
        )
        return (current_max or 0) + 1

    async def _register_season(
        self,
        anime_id: uuid.UUID,
        media: TmdbMedia,
        *,
        season_number: int,
        title: str | None = None,
    ) -> None:
        stmt = (
            pg_insert(AnimeSeason)
            .values(
                anime_id=anime_id,
                season_number=season_number,
                tmdb_id=media.tmdb_id,
                # Pas de repli sur le titre de l'œuvre : une saison ne
                # s'appelle pas comme sa série. Laissée nulle, elle recevra le
                # nom que TMDB lui donne (``sync_seasons``), ou à défaut le
                # « Saison N » que l'interface sait composer seule.
                title=title,
                episode_count=media.episodes,
                season_year=media.season_year,
                season_name=media.season.lower() if media.season else None,
            )
            .on_conflict_do_nothing(
                index_elements=[
                    AnimeSeason.__table__.c.anime_id,
                    AnimeSeason.__table__.c.season_number,
                ]
            )
        )
        await self._session.execute(stmt)

    async def sync_seasons(self, anime_id: uuid.UUID, media: TmdbMedia) -> int:
        """Enregistre les saisons avec leur taille réelle et leur décalage.

        Deux choses manquaient, et l'une empêchait l'autre.

        Le décompte d'épisodes était celui de l'œuvre entière, recopié sur
        chaque saison : une série de quatre saisons annonçait quatre fois
        « 96 épisodes ». Chaque saison porte désormais le sien, celui que
        TMDB lui attribue.

        Le **décalage absolu** — le nombre d'épisodes diffusés avant le
        premier de cette saison — n'était quant à lui jamais écrit, alors
        qu'il est lu au moment de ranger un épisode. La conversion d'une
        numérotation absolue n'a donc jamais pu aboutir : « - 36 » retombait
        invariablement en saison 1. C'est ce chiffre qui permet de dire que
        le trente-sixième épisode diffusé est le douzième de la saison 2.
        """
        tailles: list[tuple[int, int | None, str | None]] = []
        for meta in media.seasons_meta or []:
            numero = meta.get("season_number")
            # La saison 0 rassemble les hors-série : la compter fausserait
            # tous les décalages suivants.
            if numero is None or int(numero) == 0:
                continue
            compte = meta.get("episode_count")
            # Le nom vient de TMDB, dans la langue demandée : « Saison 2 »,
            # « Spéciaux », ou le vrai titre d'arc quand il en existe un.
            nom = (meta.get("name") or "").strip() or None
            tailles.append((int(numero), int(compte) if compte else None, nom))

        if not tailles:
            return 0

        tailles.sort()
        cumul = 0
        ecrites = 0
        for numero, compte, nom in tailles:
            valeurs: dict[str, Any] = {
                "episode_count": compte,
                "absolute_offset": cumul,
            }
            # Le titre n'est réécrit que si TMDB en donne un : l'effacer
            # rendrait muette une saison correctement nommée jusque-là.
            if nom:
                valeurs["title"] = nom
            stmt = (
                pg_insert(AnimeSeason)
                .values(anime_id=anime_id, season_number=numero, **valeurs)
                .on_conflict_do_update(
                    index_elements=[
                        AnimeSeason.__table__.c.anime_id,
                        AnimeSeason.__table__.c.season_number,
                    ],
                    set_=valeurs,
                )
            )
            await self._session.execute(stmt)
            ecrites += 1
            # Une saison dont TMDB ignore la taille interrompt le cumul :
            # deviner une valeur décalerait toutes les suivantes, et un
            # épisode mal rangé est pire qu'un épisode non rangé.
            if compte is None:
                break
            cumul += compte
        return ecrites

    async def _register_characters(
        self, anime_id: uuid.UUID, characters: list[TmdbCharacter]
    ) -> None:
        """Enregistre personnages et interprètes vocaux, dans l'ordre TMDB.

        Idempotent par construction : ``(anime_id, tmdb_character_id)`` et
        ``(character_id, tmdb_person_id)`` sont uniques, un re-passage met à
        jour plutôt que de dupliquer. Le rang dans la liste (``sort_order``)
        est réécrit à chaque passage : si TMDB change l'ordre — un nouveau
        personnage principal introduit en cours de diffusion —, l'affichage
        suit sans intervention.
        """
        char_table = Character.__table__
        va_table = CharacterVoiceActor.__table__

        for position, character in enumerate(characters):
            stmt = (
                pg_insert(Character)
                .values(
                    anime_id=anime_id,
                    tmdb_character_id=character.tmdb_character_id,
                    name=character.name,
                    image_url=character.image_url,
                    role=character.role,
                    sort_order=position,
                )
                .on_conflict_do_update(
                    index_elements=[char_table.c.anime_id, char_table.c.tmdb_character_id],
                    set_={
                        "name": character.name,
                        "image_url": character.image_url,
                        "role": character.role,
                        "sort_order": position,
                    },
                )
                .returning(char_table.c.id)
            )
            character_id = uuid.UUID(str((await self._session.execute(stmt)).scalar_one()))

            for actor in character.voice_actors:
                await self._session.execute(
                    pg_insert(CharacterVoiceActor)
                    .values(
                        character_id=character_id,
                        tmdb_person_id=actor.tmdb_person_id,
                        name=actor.name,
                        image_url=actor.image_url,
                        language=actor.language,
                    )
                    .on_conflict_do_update(
                        index_elements=[
                            va_table.c.character_id,
                            va_table.c.tmdb_person_id,
                        ],
                        set_={
                            "name": actor.name,
                            "image_url": actor.image_url,
                            "language": actor.language,
                        },
                    )
                )

    async def _register_aliases(
        self, anime_id: uuid.UUID, *, raw_titles: list[str], season_number: int | None
    ) -> None:
        rows = []
        seen: set[str] = set()
        for raw in raw_titles:
            if not raw:
                continue
            normalized = normalize_title(raw)
            if not normalized or normalized in seen:
                continue
            seen.add(normalized)
            rows.append(
                {
                    "anime_id": anime_id,
                    "normalized_title": normalized,
                    "raw_title": raw[:500],
                    "season_number": season_number,
                    "source": "tmdb",
                    "confidence": 1.0,
                }
            )
        if not rows:
            return

        rows = [r for r in rows if not _est_du_bruit_technique(str(r["normalized_title"]))]
        if not rows:
            return

        rows = await self._sans_noms_d_autrui(anime_id, rows)
        if not rows:
            return

        # ``DO NOTHING`` et non ``DO UPDATE`` : si un alias pointe déjà vers
        # une autre œuvre, le réattribuer silencieusement fusionnerait deux
        # séries. Le premier arrivé fait foi ; un cas litigieux se corrige
        # depuis le panel.
        await self._session.execute(
            pg_insert(AnimeAlias)
            .values(rows)
            .on_conflict_do_nothing(index_elements=[AnimeAlias.__table__.c.normalized_title])
        )

    async def _sans_noms_d_autrui(
        self, anime_id: uuid.UUID, rows: list[dict[str, Any]]
    ) -> list[dict[str, Any]]:
        """Écarte les alias qui sont le nom propre d'une autre œuvre.

        Un lot hebdomadaire nomme toutes les séries qu'il contient. Le
        parseur en retient une comme titre et range les autres en synonymes ;
        sans garde, les voilà enregistrées comme alias de l'œuvre retenue. Une
        seule entrée du catalogue a ainsi capté « Youjo Senki », « LV999 no
        Murabito » et cinq autres, puis, par ces alias, quatre cent trente-neuf
        publications qui appartenaient à six séries différentes.

        Le refus ne porte que sur les cas certains : le nom est revendiqué par
        **exactement une** autre œuvre, par son titre propre ou par ses noms
        alternatifs TMDB. Un nom que plusieurs entrées d'une franchise
        revendiquent reste ambigu — et l'ambiguïté ne se tranche pas ici.

        ``on_conflict_do_nothing`` ne suffisait pas : il protège l'alias déjà
        écrit, pas l'œuvre dont le nom n'a jamais été enregistré comme tel.
        """
        noms = [r["normalized_title"] for r in rows]
        if not noms:
            return rows

        revendications: dict[str, set[uuid.UUID]] = {}
        stmt = select(Anime.id, Anime.canonical_title, Anime.title_romaji, Anime.title_english, Anime.title_fr, Anime.extra)
        for ligne in (await self._session.execute(stmt)).all():
            titres = [ligne.canonical_title, ligne.title_romaji, ligne.title_english, ligne.title_fr]
            titres.extend((ligne.extra or {}).get("alt_titles") or [])
            for titre in titres:
                if not titre:
                    continue
                cle = normalize_title(titre)
                if cle in noms:
                    revendications.setdefault(cle, set()).add(ligne.id)

        gardees = []
        for row in rows:
            proprietaires = revendications.get(row["normalized_title"], set())
            if len(proprietaires) == 1 and anime_id not in proprietaires:
                log.info(
                    "matcher.alias_refuse",
                    anime_id=str(anime_id),
                    alias=row["raw_title"][:80],
                    proprietaire=str(next(iter(proprietaires))),
                )
                continue
            gardees.append(row)
        return gardees

    # ─────────────────────────────────────────────────────────────────────
    async def _build_candidates(self, parsed: ParsedRelease) -> list[dict[str, Any]]:
        """Propositions classées, affichées dans le panel d'administration."""
        candidates: list[dict[str, Any]] = []
        if self._tmdb is not None:
            for term in parsed.tmdb_query_titles[:2]:
                for media in await self._tmdb.search(term, per_page=3):
                    candidates.append(
                        {
                            "tmdb_id": media.tmdb_id,
                            "title": media.title_english or media.title_romaji,
                            "title_romaji": media.title_romaji,
                            "cover_image_url": media.cover_image_url,
                            "season_year": media.season_year,
                            "format": media.format,
                            "score": self._similarity(parsed, media),
                        }
                    )
        unique: dict[int, dict[str, Any]] = {}
        for candidate in candidates:
            key = int(candidate["tmdb_id"])
            if key not in unique or candidate["score"] > unique[key]["score"]:
                unique[key] = candidate
        return sorted(unique.values(), key=lambda c: -c["score"])[:5]

    async def _enqueue_pending(
        self, parsed: ParsedRelease, *, candidates: list[dict[str, Any]]
    ) -> None:
        """Dépose le titre dans la file « à vérifier ».

        Le compteur ``occurrences`` s'incrémente à chaque nouvelle rencontre :
        l'administration voit ainsi d'abord les titres qui bloquent le plus de
        releases.
        """
        table = PendingMatch.__table__
        stmt = (
            pg_insert(PendingMatch)
            .values(
                raw_title=parsed.raw_title[:1_000],
                normalized_title=parsed.normalized_title,
                parsed=parsed.to_dict(),
                candidates=candidates,
                occurrences=1,
            )
            .on_conflict_do_update(
                index_elements=[table.c.normalized_title],
                set_={"occurrences": table.c.occurrences + 1},
            )
        )
        await self._session.execute(stmt)
        log.info(
            "ingestion.pending_match",
            title=parsed.work_title,
            candidates=len(candidates),
        )
