"""Catalogue : œuvres, saisons, épisodes, genres, alias de titres.

Modèle de regroupement
----------------------
Le flux réel produit, pour une même œuvre, des titres différents selon la
saison et la langue : « Mushoku Tensei Jobless Reincarnation S03E02 » avec en
synonymes « Mushoku Tensei III Isekai Ittara Honki Dasu » et « Mushoku Tensei
Jobless Reincarnation Season 3 ». Trois chaînes, une seule œuvre.

D'où trois niveaux :

- :class:`Anime`        — **la page**. Une seule par œuvre, toutes saisons
                          confondues. C'est l'unité que voit l'utilisateur.
- :class:`AnimeSeason`  — une saison ; porte son propre identifiant TMDB,
                          car TMDB modélise chaque saison comme une entrée
                          distincte.
- :class:`AnimeAlias`   — toutes les façons d'écrire l'œuvre. C'est cette
                          table qui empêche la création de fiches en double :
                          son index unique sur le titre normalisé fait
                          converger « The Worlds Strongest Rearguard » et
                          « Sekai Saikyou no Kouei… » vers le même ``anime_id``.
"""

from __future__ import annotations

import uuid
from datetime import date, datetime
from typing import TYPE_CHECKING

from sqlalchemy import (
    ARRAY,
    Boolean,
    Column,
    Computed,
    Date,
    DateTime,
    Float,
    ForeignKey,
    Index,
    Integer,
    SmallInteger,
    String,
    Table,
    Text,
    UniqueConstraint,
    text,
)
from sqlalchemy.dialects.postgresql import JSONB
from sqlalchemy.orm import Mapped, mapped_column, relationship

from anima.db.base import Base, TimestampMixin, UUIDPrimaryKeyMixin
from anima.db.types import AnimeKind, AnimeStatus, SeasonName, pg_enum

if TYPE_CHECKING:
    from anima.models.release import Release
    from anima.models.sync import UserAnimeState

anime_genres = Table(
    "anime_genres",
    Base.metadata,
    Column("anime_id", ForeignKey("animes.id", ondelete="CASCADE"), primary_key=True),
    Column("genre_id", ForeignKey("genres.id", ondelete="CASCADE"), primary_key=True),
)


# Même expression que la migration 0014 : « || » encadre les titres compacts,
# « | » les mots isolés. Le motif d'une faute peut ainsi rester indexable
# même pour un titre court, sans confondre un mot avec le titre complet.
def _search_key(columns: str) -> str:
    # En NFKD, l'accent de « Pokémon » devient un caractère séparé. Le
    # supprimer avant de découper les mots évite d'indexer « poke|mon ».
    value = rf"""replace(replace(replace(replace(regexp_replace(
        lower(normalize({columns}, NFKD)), U&'[\0300-\036F\3099\309A]', '', 'g'),
        'œ', 'oe'), 'æ', 'ae'), 'ß', 'ss'), 'ø', 'o')"""
    return f"""
        replace(regexp_replace({value}, '[^[:alnum:]|]+', '', 'g'), '|', '||') ||
        regexp_replace({value}, '[^[:alnum:]]+', '|', 'g')
    """


_TITLES = _search_key("""
    '|' || canonical_title || '|' || coalesce(title_fr, '') || '|' ||
    coalesce(title_romaji, '') || '|' || coalesce(title_english, '') || '|' ||
    coalesce(title_native, '') || '|' ||
    replace(coalesce(extra ->> 'alt_titles', ''), '", "', '|') || '|' || search_text || '|'
""")
_ALIAS = _search_key("'|' || raw_title || '|'")


class Genre(UUIDPrimaryKeyMixin, TimestampMixin, Base):
    __tablename__ = "genres"

    slug: Mapped[str] = mapped_column(String(64), nullable=False, unique=True)
    name_fr: Mapped[str] = mapped_column(String(64), nullable=False)
    name_en: Mapped[str] = mapped_column(String(64), nullable=False)


class Anime(UUIDPrimaryKeyMixin, TimestampMixin, Base):
    """Une œuvre = **une** fiche, quelles que soient ses saisons et versions."""

    __tablename__ = "animes"
    __table_args__ = (
        Index("uq_animes_tmdb_media", "tmdb_id", text("(kind = 'movie')"), unique=True),
        Index("ix_animes_season_year_season_name", "season_year", "season_name"),
        Index("ix_animes_popularity_score", text("popularity_score DESC NULLS LAST")),
        Index(
            "ix_animes_titles_trgm",
            "title_key",
            postgresql_using="gin",
            postgresql_ops={"title_key": "gin_trgm_ops"},
        ),
        Index(
            "ix_animes_search_vector",
            "search_text",
            postgresql_using="gin",
            postgresql_ops={"search_text": "gin_trgm_ops"},
        ),
    )

    #: Identifiant TMDB de l'entrée « racine » (saison 1 en général).
    tmdb_id: Mapped[int | None] = mapped_column(Integer)
    mal_id: Mapped[int | None] = mapped_column(Integer, unique=True)

    canonical_title: Mapped[str] = mapped_column(Text, nullable=False)
    title_romaji: Mapped[str | None] = mapped_column(Text)
    title_english: Mapped[str | None] = mapped_column(Text)
    title_native: Mapped[str | None] = mapped_column(Text)
    #: Titre d'exploitation français, quand TMDB en connaît un. Nul le reste
    #: du temps — et c'est l'information utile : l'interface sait alors qu'il
    #: n'y a rien à préférer, plutôt que d'afficher un anglais déguisé.
    title_fr: Mapped[str | None] = mapped_column(Text)
    #: Concaténation des titres, pour la recherche trigramme.
    search_text: Mapped[str] = mapped_column(Text, nullable=False, server_default="")
    title_key: Mapped[str] = mapped_column(Text, Computed(_TITLES), deferred=True)

    kind: Mapped[AnimeKind] = mapped_column(
        pg_enum(AnimeKind, "anime_kind"), nullable=False, default=AnimeKind.TV
    )
    status: Mapped[AnimeStatus] = mapped_column(
        pg_enum(AnimeStatus, "anime_status"), nullable=False, default=AnimeStatus.RELEASING
    )

    synopsis_en: Mapped[str | None] = mapped_column(Text)
    synopsis_fr: Mapped[str | None] = mapped_column(Text)
    cover_image_url: Mapped[str | None] = mapped_column(Text)
    banner_image_url: Mapped[str | None] = mapped_column(Text)
    logo_image_url: Mapped[str | None] = mapped_column(Text)
    # ── Métadonnées TMDB complètes (même stockées en extra pour le reste)
    tagline: Mapped[str | None] = mapped_column(Text)
    homepage: Mapped[str | None] = mapped_column(Text)
    in_production: Mapped[bool | None] = mapped_column(Boolean)
    original_language: Mapped[str | None] = mapped_column(String(8))
    origin_country: Mapped[list[str]] = mapped_column(
        ARRAY(Text), nullable=False, server_default=text("ARRAY[]::text[]")
    )
    languages: Mapped[list[str]] = mapped_column(
        ARRAY(Text), nullable=False, server_default=text("ARRAY[]::text[]")
    )
    number_of_episodes: Mapped[int | None] = mapped_column(Integer)
    number_of_seasons: Mapped[int | None] = mapped_column(SmallInteger)
    vote_count: Mapped[int | None] = mapped_column(Integer)
    episode_run_time: Mapped[list[int]] = mapped_column(
        ARRAY(Integer), nullable=False, server_default=text("ARRAY[]::integer[]")
    )
    tmdb_type: Mapped[str | None] = mapped_column(String(32))
    last_air_date: Mapped[date | None] = mapped_column(Date)
    networks: Mapped[list[str]] = mapped_column(
        ARRAY(Text), nullable=False, server_default=text("ARRAY[]::text[]")
    )
    created_by: Mapped[list[str]] = mapped_column(
        ARRAY(Text), nullable=False, server_default=text("ARRAY[]::text[]")
    )
    color_hex: Mapped[str | None] = mapped_column(String(9))

    season_year: Mapped[int | None] = mapped_column(SmallInteger, index=True)
    season_name: Mapped[SeasonName | None] = mapped_column(pg_enum(SeasonName, "season_name"))
    start_date: Mapped[date | None] = mapped_column(Date)
    end_date: Mapped[date | None] = mapped_column(Date)

    average_score: Mapped[float | None] = mapped_column(Float)
    #: Score interne (visionnages récents), recalculé par le worker.
    popularity_score: Mapped[float | None] = mapped_column(Float)
    external_popularity: Mapped[int | None] = mapped_column(Integer)

    #: Horodatage UTC exact du prochain épisode, tel que recalculé par
    #: TMDB à chaque diffusion (``next_episode_to_air.air_date``). Rafraîchi
    #: par le job de resynchronisation des œuvres ``RELEASING`` — jamais par
    #: le pipeline d'ingestion, qui ne revisite une œuvre déjà connue que si
    #: un nouveau titre échoue le rapprochement par alias, ce qui n'arrive
    #: presque jamais pour une série déjà cataloguée.
    next_airing_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), index=True)
    next_airing_episode: Mapped[int | None] = mapped_column(SmallInteger)

    studios: Mapped[list[str]] = mapped_column(
        ARRAY(Text), nullable=False, server_default=text("ARRAY[]::text[]")
    )
    metadata_synced_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))

    #: Dernière tentative de complétion à la demande, déclenchée par
    #: l'ouverture de la fiche (épisodes TMDB manquants, liens torrent).
    #:
    #: C'est une date de *tentative*, pas de succès : beaucoup d'œuvres ne
    #: seront jamais complètes — le groupe de release n'a pas tout publié, ou
    #: TMDB annonce plus d'épisodes qu'il n'en existe de version. Horodater
    #: le succès ferait reprendre le travail à chaque ouverture pour
    #: exactement ces œuvres-là, c'est-à-dire la majorité.
    hydrated_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    extra: Mapped[dict[str, object]] = mapped_column(
        JSONB, nullable=False, server_default=text("'{}'::jsonb")
    )

    seasons: Mapped[list[AnimeSeason]] = relationship(
        back_populates="anime", cascade="all, delete-orphan", order_by="AnimeSeason.season_number"
    )
    episodes: Mapped[list[Episode]] = relationship(
        back_populates="anime", cascade="all, delete-orphan"
    )
    aliases: Mapped[list[AnimeAlias]] = relationship(
        back_populates="anime", cascade="all, delete-orphan"
    )
    characters: Mapped[list[Character]] = relationship(
        back_populates="anime",
        cascade="all, delete-orphan",
        order_by="Character.sort_order",
    )
    genres: Mapped[list[Genre]] = relationship(secondary=anime_genres, lazy="selectin")
    user_states: Mapped[list[UserAnimeState]] = relationship(
        back_populates="anime", cascade="all, delete-orphan"
    )


class AnimeSeason(UUIDPrimaryKeyMixin, TimestampMixin, Base):
    """Une saison d'une œuvre.

    TMDB traite « Mushoku Tensei S3 » comme une entrée indépendante ; on
    conserve donc un ``tmdb_id`` par saison, tout en les rattachant à une
    fiche unique côté utilisateur.
    """

    __tablename__ = "anime_seasons"
    __table_args__ = (
        UniqueConstraint(
            "anime_id",
            "season_number",
            name="uq_anime_seasons_anime_id_season_number",
        ),
    )

    anime_id: Mapped[uuid.UUID] = mapped_column(
        ForeignKey("animes.id", ondelete="CASCADE"), nullable=False, index=True
    )
    season_number: Mapped[int] = mapped_column(SmallInteger, nullable=False)
    tmdb_id: Mapped[int | None] = mapped_column(Integer, index=True)
    title: Mapped[str | None] = mapped_column(Text)
    episode_count: Mapped[int | None] = mapped_column(SmallInteger)
    #: Décalage de numérotation absolue. Detective Conan diffuse « EP1211 » :
    #: sans cet offset, impossible de retrouver la saison et l'épisode.
    absolute_offset: Mapped[int | None] = mapped_column(Integer)
    season_year: Mapped[int | None] = mapped_column(SmallInteger)
    season_name: Mapped[SeasonName | None] = mapped_column(pg_enum(SeasonName, "season_name"))

    anime: Mapped[Anime] = relationship(back_populates="seasons")


class AnimeAlias(UUIDPrimaryKeyMixin, TimestampMixin, Base):
    """Un titre normalisé → une œuvre. Le verrou anti-doublon du catalogue.

    Chaque rapprochement réussi enregistre **tous** les libellés rencontrés
    (titre principal et synonymes de la parenthèse). Le système apprend : un
    titre résolu une fois via TMDB devient ensuite un simple accès index,
    sans appel réseau.
    """

    __tablename__ = "anime_aliases"
    __table_args__ = (
        Index(
            "ix_aliases_titles_trgm",
            "title_key",
            postgresql_using="gin",
            postgresql_ops={"title_key": "gin_trgm_ops"},
        ),
        Index("ix_anime_aliases_anime_id_season_number", "anime_id", "season_number"),
    )

    anime_id: Mapped[uuid.UUID] = mapped_column(
        ForeignKey("animes.id", ondelete="CASCADE"), nullable=False, index=True
    )
    #: Titre passé par ``normalize.normalize_title`` : minuscules, sans
    #: ponctuation ni accents, espaces réduits. **Unique globalement.**
    normalized_title: Mapped[str] = mapped_column(Text, nullable=False, unique=True)
    raw_title: Mapped[str] = mapped_column(Text, nullable=False)
    title_key: Mapped[str] = mapped_column(Text, Computed(_ALIAS), deferred=True)
    #: Saison déduite du libellé (« 3rd Season » → 3), si détectable.
    season_number: Mapped[int | None] = mapped_column(SmallInteger)
    #: D'où vient l'alias : feed | tmdb | manual (résolution admin).
    source: Mapped[str] = mapped_column(String(16), nullable=False, default="feed")
    confidence: Mapped[float] = mapped_column(Float, nullable=False, default=1.0)

    anime: Mapped[Anime] = relationship(back_populates="aliases")


class Character(UUIDPrimaryKeyMixin, TimestampMixin, Base):
    """Un personnage d'une œuvre, avec ses interprètes vocaux.

    ``tmdb_character_id`` arme l'idempotence : ré-ingérer la même œuvre ne
    duplique jamais ses personnages, exactement comme ``info_hash`` pour les
    releases. ``sort_order`` fige l'ordre renvoyé par TMDB (ordre du cast).
    les rôles ``MAIN`` en tête) — sans lui, l'ordre d'affichage dépendrait de
    l'ordre physique de la table, jamais garanti par Postgres.
    """

    __tablename__ = "characters"
    __table_args__ = (
        UniqueConstraint(
            "anime_id",
            "tmdb_character_id",
            name="uq_characters_anime_id_tmdb_character_id",
        ),
    )

    anime_id: Mapped[uuid.UUID] = mapped_column(
        ForeignKey("animes.id", ondelete="CASCADE"), nullable=False, index=True
    )
    tmdb_character_id: Mapped[int] = mapped_column(Integer, nullable=False)
    name: Mapped[str] = mapped_column(Text, nullable=False)
    image_url: Mapped[str | None] = mapped_column(Text)
    #: main | supporting, tel que dérivé de l'ordre du cast TMDB.
    role: Mapped[str] = mapped_column(String(16), nullable=False, default="SUPPORTING")
    sort_order: Mapped[int] = mapped_column(SmallInteger, nullable=False, default=0)

    anime: Mapped[Anime] = relationship(back_populates="characters")
    voice_actors: Mapped[list[CharacterVoiceActor]] = relationship(
        back_populates="character", cascade="all, delete-orphan"
    )


class CharacterVoiceActor(UUIDPrimaryKeyMixin, TimestampMixin, Base):
    """Un·e interprète, dans une langue donnée, pour un personnage.

    TMDB fournit le cast tel que saisi : majoritairement des doubleurs japonais.
    Une VF viendrait d'une tout autre source (TMDB, saisie manuelle) ; rien
    ici ne suppose que ``language`` couvrira un jour le français.
    """

    __tablename__ = "character_voice_actors"
    __table_args__ = (
        UniqueConstraint(
            "character_id",
            "tmdb_person_id",
            name="uq_character_voice_actors_character_id_tmdb_person_id",
        ),
    )

    character_id: Mapped[uuid.UUID] = mapped_column(
        ForeignKey("characters.id", ondelete="CASCADE"), nullable=False, index=True
    )
    tmdb_person_id: Mapped[int] = mapped_column(Integer, nullable=False)
    name: Mapped[str] = mapped_column(Text, nullable=False)
    image_url: Mapped[str | None] = mapped_column(Text)
    #: Code langue de la prestation (« ja », « en »…), jamais interprété : affiché
    #: tel quel.
    language: Mapped[str] = mapped_column(String(16), nullable=False, default="Japanese")

    character: Mapped[Character] = relationship(back_populates="voice_actors")


class Episode(UUIDPrimaryKeyMixin, TimestampMixin, Base):
    """Un épisode — **un seul**, quelles que soient ses 2 à 4 variantes.

    C'est l'unicité ``(anime_id, season_number, episode_number)`` qui fait
    converger les releases 1080p et 720p d'un même S01E09 vers une seule
    ligne. Les variantes vivent dans :class:`~anima.models.release.Release`.
    """

    __tablename__ = "episodes"
    __table_args__ = (
        UniqueConstraint(
            "anime_id",
            "season_number",
            "episode_number",
            name="uq_episodes_anime_id_season_number_episode_number",
        ),
        Index(
            "ix_episodes_anime_id_season_number_episode_number_air",
            "anime_id",
            "season_number",
            "episode_number",
        ),
        Index("ix_episodes_published_at", text("published_at DESC NULLS LAST")),
    )

    anime_id: Mapped[uuid.UUID] = mapped_column(
        ForeignKey("animes.id", ondelete="CASCADE"), nullable=False, index=True
    )
    season_number: Mapped[int] = mapped_column(SmallInteger, nullable=False, default=1)
    episode_number: Mapped[int] = mapped_column(Integer, nullable=False)
    #: Numérotation absolue toutes saisons confondues (Detective Conan…).
    absolute_number: Mapped[int | None] = mapped_column(Integer, index=True)

    title: Mapped[str | None] = mapped_column(Text)
    title_fr: Mapped[str | None] = mapped_column(Text)
    synopsis: Mapped[str | None] = mapped_column(Text)
    thumbnail_url: Mapped[str | None] = mapped_column(Text)
    duration_seconds: Mapped[int | None] = mapped_column(Integer)
    air_date: Mapped[date | None] = mapped_column(Date)
    # ── Métadonnées TMDB épisode
    still_image_url: Mapped[str | None] = mapped_column(Text)
    tmdb_vote_average: Mapped[float | None] = mapped_column(Float)
    tmdb_vote_count: Mapped[int | None] = mapped_column(Integer)
    overview: Mapped[str | None] = mapped_column(Text)
    overview_fr: Mapped[str | None] = mapped_column(Text)
    #: Date de mise à disposition de la première release — sert au tri
    #: « derniers épisodes » de la page d'accueil.
    published_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))

    anime: Mapped[Anime] = relationship(back_populates="episodes")
    releases: Mapped[list[Release]] = relationship(
        back_populates="episode", cascade="all, delete-orphan"
    )
