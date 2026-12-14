"""Titre d'exploitation français d'une œuvre.

Une colonne distincte plutôt qu'un ``canonical_title`` réécrit : ce dernier
sert de motif aux recherches ``ilike`` du catalogue et des goûts. Y ranger le
titre français rendrait soudain introuvables les œuvres cherchées sous leur
nom anglais — c'est-à-dire la plupart.

Revision ID: 0010_anime_title_fr
Revises: 0009_anime_hydrated_at
"""

from __future__ import annotations

import sqlalchemy as sa
from alembic import op

revision: str = "0010_anime_title_fr"
down_revision: str | None = "0009_anime_hydrated_at"
branch_labels: str | None = None
depends_on: str | None = None


def upgrade() -> None:
    op.add_column("animes", sa.Column("title_fr", sa.Text(), nullable=True))


def downgrade() -> None:
    op.drop_column("animes", "title_fr")
