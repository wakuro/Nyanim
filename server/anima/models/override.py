"""Corrections manuelles apportées à une fiche, compte par compte.

Pourquoi une table à part du catalogue
--------------------------------------
Le catalogue est ce que TMDB nous dit, et il doit le rester : c'est lui qu'on
resynchronise, qu'on réimporte, qu'on répare quand un rapprochement d'alias a
mal tourné. Écrire la correction d'un utilisateur *dans* ``animes``
reviendrait à la perdre à la prochaine synchronisation — et, pire, à ne plus
savoir distinguer ce qui vient de TMDB de ce qu'on a saisi.

D'où deux couches lues ensemble : le catalogue en dessous, la correction
par-dessus, réunies par ``COALESCE`` à la lecture. « Restaurer » n'est alors
pas une réécriture mais une **suppression** — la couche du dessus disparaît,
celle du dessous n'a jamais bougé.

Pourquoi par utilisateur
------------------------
Une affiche, un titre, un synopsis relèvent du goût autant que de
l'exactitude : celui qui préfère l'affiche japonaise n'impose rien à celui
qui préfère la française. Le choix est donc rattaché au compte, comme le
sont déjà l'état de bibliothèque et les préférences de lecture.

Un champ nul ne veut pas dire « vide » mais **« rien à dire »** : la valeur
du catalogue passe. C'est ce qui permet de corriger un seul champ sans avoir
à recopier les autres, et de les restaurer un par un.
"""

from __future__ import annotations

import uuid
from datetime import date

from sqlalchemy import (
    ARRAY,
    Date,
    Float,
    ForeignKey,
    Integer,
    SmallInteger,
    String,
    Text,
    UniqueConstraint,
)
from sqlalchemy.orm import Mapped, mapped_column

from anima.db.base import Base, TimestampMixin, UUIDPrimaryKeyMixin


class UserAnimeOverride(UUIDPrimaryKeyMixin, TimestampMixin, Base):
    """Ce qu'un utilisateur a corrigé sur une fiche."""

    __tablename__ = "user_anime_overrides"
    __table_args__ = (
        # Une seule correction par couple : les champs sont des attributs,
        # pas des lignes. Arme aussi l'UPSERT du service.
        UniqueConstraint(
            "user_id", "anime_id", name="uq_user_anime_overrides_user_id_anime_id"
        ),
    )

    user_id: Mapped[uuid.UUID] = mapped_column(
        ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True
    )
    anime_id: Mapped[uuid.UUID] = mapped_column(
        ForeignKey("animes.id", ondelete="CASCADE"), nullable=False, index=True
    )

    #: Titre affiché. Remplace le titre canonique **et** ses variantes de
    #: langue : quand on corrige un titre, on ne veut pas voir resurgir
    #: l'ancien parce qu'une vue préférait l'anglais.
    title: Mapped[str | None] = mapped_column(Text)
    synopsis: Mapped[str | None] = mapped_column(Text)

    #: Accroche — la phrase qui coiffe la fiche.
    tagline: Mapped[str | None] = mapped_column(Text)

    #: Nature de l'œuvre et état de diffusion. Rangés en texte libre plutôt
    #: qu'en énumération : une valeur hors liste doit rester **stockable**.
    #: Une correction manuelle refusée par une contrainte d'énumération est
    #: un plantage à l'écriture, là où une valeur inconnue n'est qu'une
    #: étiquette que l'interface affiche telle quelle.
    kind: Mapped[str | None] = mapped_column(String(32))
    status: Mapped[str | None] = mapped_column(String(32))

    season_year: Mapped[int | None] = mapped_column(SmallInteger)
    season_name: Mapped[str | None] = mapped_column(String(16))
    start_date: Mapped[date | None] = mapped_column(Date)
    end_date: Mapped[date | None] = mapped_column(Date)

    number_of_episodes: Mapped[int | None] = mapped_column(Integer)
    #: Durée d'un épisode, en minutes. Un entier et non la liste de TMDB :
    #: personne ne corrige à la main une série qui aurait trois durées.
    episode_run_time: Mapped[int | None] = mapped_column(SmallInteger)
    average_score: Mapped[float | None] = mapped_column(Float)

    #: Studios et genres, en texte libre. Les genres du catalogue sont une
    #: relation partagée ; y toucher pour un seul compte reviendrait à
    #: réécrire une table commune. Une liste par-dessus dit la même chose
    #: sans rien casser en dessous.
    studios: Mapped[list[str] | None] = mapped_column(ARRAY(Text))
    genres: Mapped[list[str] | None] = mapped_column(ARRAY(Text))

    #: Teinte d'ambiance. Elle colore toute la fiche : la corriger est le
    #: geste le plus visible du lot pour l'effort le plus faible.
    color_hex: Mapped[str | None] = mapped_column(String(9))

    #: URLs retenues parmi les variantes de TMDB. Elles pointent sur notre
    #: propre stockage une fois l'image rapatriée — c'est tout l'intérêt de
    #: passer par ici plutôt que de garder le chemin TMDB.
    cover_image_url: Mapped[str | None] = mapped_column(Text)
    banner_image_url: Mapped[str | None] = mapped_column(Text)
    logo_image_url: Mapped[str | None] = mapped_column(Text)

    def is_empty(self) -> bool:
        """Plus rien à dire : la ligne peut disparaître.

        Restaurer champ par champ finit toujours par vider la correction. La
        garder à vide ferait porter à chaque lecture du catalogue une
        jointure qui ne peut rien apporter.
        """
        return all(getattr(self, champ) is None for champ in FIELDS)


#: Tout ce qu'une correction peut porter. Une seule liste, dont dépendent le
#: vidage (« restaurer »), la détection d'une ligne devenue inutile et la
#: validation des noms reçus de l'interface : trois endroits qui, énumérés
#: séparément, finissaient toujours par diverger d'un champ.
FIELDS: tuple[str, ...] = (
    "title",
    "synopsis",
    "tagline",
    "kind",
    "status",
    "season_year",
    "season_name",
    "start_date",
    "end_date",
    "number_of_episodes",
    "episode_run_time",
    "average_score",
    "studios",
    "genres",
    "color_hex",
    "cover_image_url",
    "banner_image_url",
    "logo_image_url",
)


class UserEpisodeOverride(UUIDPrimaryKeyMixin, TimestampMixin, Base):
    """Ce qu'un utilisateur a corrigé sur un épisode.

    Une table à part de :class:`UserAnimeOverride`, et non des colonnes de
    plus : une œuvre en compte des centaines, et c'est **chaque** épisode
    qu'on corrige — son titre, sa vignette —, pas l'œuvre au travers de lui.
    Mêmes règles pour le reste : posée par-dessus le catalogue, par compte,
    un champ nul laisse passer TMDB.
    """

    __tablename__ = "user_episode_overrides"
    __table_args__ = (
        UniqueConstraint(
            "user_id",
            "episode_id",
            name="uq_user_episode_overrides_user_id_episode_id",
        ),
    )

    user_id: Mapped[uuid.UUID] = mapped_column(
        ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True
    )
    episode_id: Mapped[uuid.UUID] = mapped_column(
        ForeignKey("episodes.id", ondelete="CASCADE"), nullable=False, index=True
    )

    #: Remplace le titre **et** sa variante française, pour la même raison
    #: que sur une œuvre : l'affichage préfère le français, et un titre
    #: corrigé ailleurs n'y changerait rien.
    title: Mapped[str | None] = mapped_column(Text)
    synopsis: Mapped[str | None] = mapped_column(Text)
    air_date: Mapped[date | None] = mapped_column(Date)
    #: En minutes, comme sur une œuvre : personne ne corrige une durée à la
    #: seconde près.
    duration_minutes: Mapped[int | None] = mapped_column(SmallInteger)
    #: Vignette retenue, rapatriée chez nous comme les affiches.
    still_image_url: Mapped[str | None] = mapped_column(Text)

    def is_empty(self) -> bool:
        """Plus rien à dire : la ligne peut disparaître."""
        return all(getattr(self, champ) is None for champ in EPISODE_FIELDS)


#: Tout ce qu'une correction d'épisode peut porter.
EPISODE_FIELDS: tuple[str, ...] = (
    "title",
    "synopsis",
    "air_date",
    "duration_minutes",
    "still_image_url",
)
