"""Anime/Episode : jeu complet TMDB (tagline, votes, saisons→épisodes).

Revision ID: 0007_anime_episode_tmdb_full
Revises: 0006_tmdb_logos_hd
"""

from __future__ import annotations

import sqlalchemy as sa
from alembic import op

revision: str = "0007_anime_episode_tmdb_full"
down_revision: str | None = "0006_tmdb_logos_hd"
branch_labels: str | None = None
depends_on: str | None = None


def upgrade() -> None:
    # Anime — champs scalaires
    op.add_column("animes", sa.Column("tagline", sa.Text(), nullable=True))
    op.add_column("animes", sa.Column("homepage", sa.Text(), nullable=True))
    op.add_column("animes", sa.Column("in_production", sa.Boolean(), nullable=True))
    op.add_column("animes", sa.Column("original_language", sa.String(length=8), nullable=True))
    op.add_column(
        "animes",
        sa.Column(
            "origin_country",
            sa.ARRAY(sa.Text()),
            nullable=False,
            server_default=sa.text("ARRAY[]::text[]"),
        ),
    )
    op.add_column(
        "animes",
        sa.Column(
            "languages",
            sa.ARRAY(sa.Text()),
            nullable=False,
            server_default=sa.text("ARRAY[]::text[]"),
        ),
    )
    op.add_column("animes", sa.Column("number_of_episodes", sa.Integer(), nullable=True))
    op.add_column("animes", sa.Column("number_of_seasons", sa.SmallInteger(), nullable=True))
    op.add_column("animes", sa.Column("vote_count", sa.Integer(), nullable=True))
    op.add_column(
        "animes",
        sa.Column(
            "episode_run_time",
            sa.ARRAY(sa.Integer()),
            nullable=False,
            server_default=sa.text("ARRAY[]::integer[]"),
        ),
    )
    op.add_column("animes", sa.Column("tmdb_type", sa.String(length=32), nullable=True))
    op.add_column("animes", sa.Column("last_air_date", sa.Date(), nullable=True))
    op.add_column(
        "animes",
        sa.Column(
            "networks",
            sa.ARRAY(sa.Text()),
            nullable=False,
            server_default=sa.text("ARRAY[]::text[]"),
        ),
    )
    op.add_column(
        "animes",
        sa.Column(
            "created_by",
            sa.ARRAY(sa.Text()),
            nullable=False,
            server_default=sa.text("ARRAY[]::text[]"),
        ),
    )
    # Episode — métadonnées TMDB
    op.add_column("episodes", sa.Column("still_image_url", sa.Text(), nullable=True))
    op.add_column("episodes", sa.Column("tmdb_vote_average", sa.Float(), nullable=True))
    op.add_column("episodes", sa.Column("tmdb_vote_count", sa.Integer(), nullable=True))
    op.add_column("episodes", sa.Column("overview", sa.Text(), nullable=True))
    op.add_column("episodes", sa.Column("overview_fr", sa.Text(), nullable=True))


def downgrade() -> None:
    op.drop_column("episodes", "overview_fr")
    op.drop_column("episodes", "overview")
    op.drop_column("episodes", "tmdb_vote_count")
    op.drop_column("episodes", "tmdb_vote_average")
    op.drop_column("episodes", "still_image_url")
    op.drop_column("animes", "created_by")
    op.drop_column("animes", "networks")
    op.drop_column("animes", "last_air_date")
    op.drop_column("animes", "tmdb_type")
    op.drop_column("animes", "episode_run_time")
    op.drop_column("animes", "vote_count")
    op.drop_column("animes", "number_of_seasons")
    op.drop_column("animes", "number_of_episodes")
    op.drop_column("animes", "languages")
    op.drop_column("animes", "origin_country")
    op.drop_column("animes", "original_language")
    op.drop_column("animes", "in_production")
    op.drop_column("animes", "homepage")
    op.drop_column("animes", "tagline")
