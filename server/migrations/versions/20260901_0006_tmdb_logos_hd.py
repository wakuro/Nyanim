"""Ajoute le logo TMDB et prépare la qualité HD.

Revision ID: 0006_tmdb_logos_hd
Revises: 0005_tmdb_ids
"""

from __future__ import annotations

import sqlalchemy as sa
from alembic import op

revision: str = "0006_tmdb_logos_hd"
down_revision: str | None = "0005_tmdb_ids"
branch_labels: str | None = None
depends_on: str | None = None


def upgrade() -> None:
    op.add_column("animes", sa.Column("logo_image_url", sa.Text(), nullable=True))


def downgrade() -> None:
    op.drop_column("animes", "logo_image_url")
