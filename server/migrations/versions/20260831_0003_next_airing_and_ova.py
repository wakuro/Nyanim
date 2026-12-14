"""Prochaine diffusion (simulcast) et rattachement des OAV.

Deux colonnes sur ``animes``, générées par ``alembic revision --autogenerate``
contre le modèle réel — pas de dérive possible.

- ``next_airing_at`` : horodatage UTC exact du prochain épisode
  (``nextAiringEpisode.airingAt`` d'AniList), rafraîchi par le job de
  resynchronisation des œuvres en diffusion.
- ``next_airing_episode`` : le numéro de cet épisode à venir.

Aucun changement de schéma n'est nécessaire pour le rattachement des OAV en
saison : ``AnimeSeason.title`` (texte libre) et ``AnimeSeason.anilist_id``
(déjà indexé) portent tout ce qu'il faut.

Revision ID: 0003_next_airing_and_ova
Revises: 0002_nyaa_scrape
"""

from __future__ import annotations

import sqlalchemy as sa
from alembic import op

revision: str = "0003_next_airing_and_ova"
down_revision: str | None = "0002_nyaa_scrape"
branch_labels: str | None = None
depends_on: str | None = None


def upgrade() -> None:
    op.add_column("animes", sa.Column("next_airing_at", sa.DateTime(timezone=True), nullable=True))
    op.add_column("animes", sa.Column("next_airing_episode", sa.SmallInteger(), nullable=True))
    op.create_index(op.f("ix_animes_next_airing_at"), "animes", ["next_airing_at"], unique=False)


def downgrade() -> None:
    op.drop_index(op.f("ix_animes_next_airing_at"), table_name="animes")
    op.drop_column("animes", "next_airing_episode")
    op.drop_column("animes", "next_airing_at")
