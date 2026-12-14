"""Corrections manuelles d'un épisode, compte par compte.

Jusqu'ici seule l'œuvre se corrigeait : le clic droit sur un épisode
proposait de changer les images et le titre… de la série entière. Une table
jumelle de ``user_anime_overrides``, pour les mêmes raisons — le catalogue
reste resynchronisable, et « restaurer » reste une suppression.

Revision ID: 0013_user_episode_overrides
Revises: 0012_override_full_metadata
"""

from __future__ import annotations

import sqlalchemy as sa
from alembic import op
from sqlalchemy.dialects import postgresql

revision: str = "0013_user_episode_overrides"
down_revision: str | None = "0012_override_full_metadata"
branch_labels: str | None = None
depends_on: str | None = None


def upgrade() -> None:
    op.create_table(
        "user_episode_overrides",
        sa.Column("id", postgresql.UUID(as_uuid=True), primary_key=True),
        sa.Column(
            "user_id",
            postgresql.UUID(as_uuid=True),
            sa.ForeignKey("users.id", ondelete="CASCADE"),
            nullable=False,
        ),
        sa.Column(
            "episode_id",
            postgresql.UUID(as_uuid=True),
            sa.ForeignKey("episodes.id", ondelete="CASCADE"),
            nullable=False,
        ),
        sa.Column("title", sa.Text(), nullable=True),
        sa.Column("synopsis", sa.Text(), nullable=True),
        sa.Column("air_date", sa.Date(), nullable=True),
        sa.Column("duration_minutes", sa.SmallInteger(), nullable=True),
        sa.Column("still_image_url", sa.Text(), nullable=True),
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
            "user_id",
            "episode_id",
            name="uq_user_episode_overrides_user_id_episode_id",
        ),
    )
    op.create_index(
        "ix_user_episode_overrides_user_id", "user_episode_overrides", ["user_id"]
    )
    op.create_index(
        "ix_user_episode_overrides_episode_id",
        "user_episode_overrides",
        ["episode_id"],
    )


def downgrade() -> None:
    op.drop_table("user_episode_overrides")
