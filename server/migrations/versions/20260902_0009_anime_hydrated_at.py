"""Horodatage de la complétion à la demande d'une fiche.

Revision ID: 0009_anime_hydrated_at
Revises: 0008_user_taste
"""

from __future__ import annotations

import sqlalchemy as sa
from alembic import op

revision: str = "0009_anime_hydrated_at"
down_revision: str | None = "0008_user_taste"
branch_labels: str | None = None
depends_on: str | None = None


def upgrade() -> None:
    op.add_column(
        "animes",
        sa.Column("hydrated_at", sa.DateTime(timezone=True), nullable=True),
    )


def downgrade() -> None:
    op.drop_column("animes", "hydrated_at")
