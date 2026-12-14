"""Corrections manuelles d'une fiche, compte par compte.

Une table par-dessus le catalogue plutôt que des colonnes dedans : ce qui
vient de TMDB doit rester resynchronisable sans écraser ce qu'on a saisi, et
« restaurer » doit pouvoir être une suppression plutôt qu'une réécriture.

Revision ID: 0011_user_anime_overrides
Revises: 0010_anime_title_fr
"""

from __future__ import annotations

import sqlalchemy as sa
from alembic import op
from sqlalchemy.dialects import postgresql

revision: str = "0011_user_anime_overrides"
down_revision: str | None = "0010_anime_title_fr"
branch_labels: str | None = None
depends_on: str | None = None


def upgrade() -> None:
    op.create_table(
        "user_anime_overrides",
        sa.Column("id", postgresql.UUID(as_uuid=True), primary_key=True),
        sa.Column(
            "user_id",
            postgresql.UUID(as_uuid=True),
            sa.ForeignKey("users.id", ondelete="CASCADE"),
            nullable=False,
        ),
        sa.Column(
            "anime_id",
            postgresql.UUID(as_uuid=True),
            sa.ForeignKey("animes.id", ondelete="CASCADE"),
            nullable=False,
        ),
        sa.Column("title", sa.Text(), nullable=True),
        sa.Column("synopsis", sa.Text(), nullable=True),
        sa.Column("cover_image_url", sa.Text(), nullable=True),
        sa.Column("banner_image_url", sa.Text(), nullable=True),
        sa.Column("logo_image_url", sa.Text(), nullable=True),
        sa.Column(
            "created_at",
            sa.DateTime(timezone=True),
            server_default=sa.text("now()"),
            nullable=False,
        ),
        sa.Column(
            "updated_at",
            sa.DateTime(timezone=True),
            server_default=sa.text("now()"),
            nullable=False,
        ),
        sa.UniqueConstraint(
            "user_id", "anime_id", name="uq_user_anime_overrides_user_id_anime_id"
        ),
    )
    op.create_index(
        "ix_user_anime_overrides_user_id", "user_anime_overrides", ["user_id"]
    )
    op.create_index(
        "ix_user_anime_overrides_anime_id", "user_anime_overrides", ["anime_id"]
    )


def downgrade() -> None:
    op.drop_table("user_anime_overrides")
