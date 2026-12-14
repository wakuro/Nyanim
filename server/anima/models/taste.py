"""Goûts déclarés : les œuvres qu'on aime, celles qu'on rejette.

Pourquoi une table à part de :class:`UserAnimeState`
----------------------------------------------------
L'état de bibliothèque répond à « où en suis-je ? » — en cours, terminé,
abandonné. Le goût déclaré répond à « qu'est-ce que j'aime ? », et les deux
divergent constamment : on adore une œuvre qu'on n'a pas ouverte depuis deux
ans, on termine par curiosité une série qu'on n'a pas aimée, on rejette sans
avoir regardé. Mélanger les deux reviendrait à déduire le goût de l'usage,
c'est-à-dire à recommander à quelqu'un ce qu'il vient déjà de voir.

Ce signal est aussi **déclaratif et durable** : il est saisi une fois, à la
création du compte, et ne bouge que si l'utilisateur le décide. Il n'a donc
rien à faire dans le flux de synchronisation, qui gère de la donnée à forte
fréquence d'écriture.

Le rejet est facultatif à dessein : exiger cinq titres détestés pour ouvrir
un compte transformerait une mise en route en corvée, alors que les seuls
« j'aime » suffisent déjà à orienter les recommandations.
"""

from __future__ import annotations

import uuid

from sqlalchemy import ForeignKey, Index, UniqueConstraint
from sqlalchemy.orm import Mapped, mapped_column

from anima.db.base import Base, TimestampMixin, UUIDPrimaryKeyMixin
from anima.db.types import TasteSentiment, pg_enum


class UserTasteAnime(UUIDPrimaryKeyMixin, TimestampMixin, Base):
    """Une œuvre citée en référence par un utilisateur."""

    __tablename__ = "user_taste_animes"
    __table_args__ = (
        # La même œuvre ne peut pas être aimée *et* rejetée : une seule ligne
        # par couple, le sentiment est un attribut, pas une clé.
        UniqueConstraint("user_id", "anime_id", name="uq_user_taste_animes_user_id_anime_id"),
        # Le profil est reconstruit à chaque calcul de recommandation : la
        # lecture par utilisateur doit être immédiate.
        Index("ix_user_taste_animes_user_id_sentiment", "user_id", "sentiment"),
    )

    user_id: Mapped[uuid.UUID] = mapped_column(
        ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True
    )
    anime_id: Mapped[uuid.UUID] = mapped_column(
        ForeignKey("animes.id", ondelete="CASCADE"), nullable=False, index=True
    )
    sentiment: Mapped[TasteSentiment] = mapped_column(
        pg_enum(TasteSentiment, "taste_sentiment"), nullable=False
    )
