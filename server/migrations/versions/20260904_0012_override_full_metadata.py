"""Élargit la correction manuelle à toute la fiche.

La première version ne portait que le titre, le synopsis et les images —
c'est-à-dire trois champs sur la trentaine qu'affiche une fiche. Corriger une
année de diffusion, un studio ou un nombre d'épisodes demandait de passer par
la base.

Revision ID: 0012_override_full_metadata
Revises: 0011_user_anime_overrides
"""

from __future__ import annotations

import sqlalchemy as sa
from alembic import op

revision: str = "0012_override_full_metadata"
down_revision: str | None = "0011_user_anime_overrides"
branch_labels: str | None = None
depends_on: str | None = None

_COLONNES = (
    ("tagline", sa.Text()),
    ("kind", sa.String(32)),
    ("status", sa.String(32)),
    ("season_year", sa.SmallInteger()),
    ("season_name", sa.String(16)),
    ("start_date", sa.Date()),
    ("end_date", sa.Date()),
    ("number_of_episodes", sa.Integer()),
    ("episode_run_time", sa.SmallInteger()),
    ("average_score", sa.Float()),
    ("studios", sa.ARRAY(sa.Text())),
    ("genres", sa.ARRAY(sa.Text())),
    ("color_hex", sa.String(9)),
)


def upgrade() -> None:
    for nom, type_ in _COLONNES:
        op.add_column("user_anime_overrides", sa.Column(nom, type_, nullable=True))


def downgrade() -> None:
    for nom, _ in _COLONNES:
        op.drop_column("user_anime_overrides", nom)
