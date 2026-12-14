"""Goûts déclarés : œuvres aimées et rejetées, socle des recommandations.

Revision ID: 0008_user_taste
Revises: 0007_anime_episode_tmdb_full
"""

from __future__ import annotations

import sqlalchemy as sa
from alembic import op
from sqlalchemy.dialects import postgresql

revision: str = "0008_user_taste"
down_revision: str | None = "0007_anime_episode_tmdb_full"
branch_labels: str | None = None
depends_on: str | None = None


def upgrade() -> None:
    sentiment = postgresql.ENUM("loved", "disliked", name="taste_sentiment")
    sentiment.create(op.get_bind(), checkfirst=True)

    op.create_table(
        "user_taste_animes",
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
        sa.Column(
            "sentiment",
            postgresql.ENUM("loved", "disliked", name="taste_sentiment", create_type=False),
            nullable=False,
        ),
        sa.Column("created_at", sa.DateTime(timezone=True), server_default=sa.func.now()),
        sa.Column("updated_at", sa.DateTime(timezone=True), server_default=sa.func.now()),
    )

    op.create_index("ix_user_taste_animes_user_id", "user_taste_animes", ["user_id"])
    op.create_index("ix_user_taste_animes_anime_id", "user_taste_animes", ["anime_id"])
    # Une œuvre ne peut pas être aimée *et* rejetée : le sentiment est un
    # attribut de la ligne, pas une composante de sa clé.
    op.create_unique_constraint(
        "uq_user_taste_animes_user_id_anime_id",
        "user_taste_animes",
        ["user_id", "anime_id"],
    )
    op.create_index(
        "ix_user_taste_animes_user_id_sentiment",
        "user_taste_animes",
        ["user_id", "sentiment"],
    )


def downgrade() -> None:
    op.drop_table("user_taste_animes")
    postgresql.ENUM(name="taste_sentiment").drop(op.get_bind(), checkfirst=True)
