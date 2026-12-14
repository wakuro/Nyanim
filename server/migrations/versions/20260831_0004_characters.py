"""Personnages et acteurs vocaux.

Deux tables, générées par ``alembic revision --autogenerate`` contre le
modèle réel — pas de dérive possible.

``anilist_character_id`` / ``anilist_staff_id`` arment l'idempotence : ré-
ingérer la même œuvre ne duplique jamais ses personnages, exactement comme
``info_hash`` pour les releases.

Revision ID: 0004_characters
Revises: 0003_next_airing_and_ova
"""

from __future__ import annotations

import sqlalchemy as sa
from alembic import op

revision: str = "0004_characters"
down_revision: str | None = "0003_next_airing_and_ova"
branch_labels: str | None = None
depends_on: str | None = None


def upgrade() -> None:
    op.create_table(
        "characters",
        sa.Column("id", sa.Uuid(), nullable=False),
        sa.Column("anime_id", sa.Uuid(), nullable=False),
        sa.Column("anilist_character_id", sa.Integer(), nullable=False),
        sa.Column("name", sa.Text(), nullable=False),
        sa.Column("image_url", sa.Text(), nullable=True),
        sa.Column("role", sa.String(length=16), nullable=False),
        sa.Column("sort_order", sa.SmallInteger(), nullable=False),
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
        sa.ForeignKeyConstraint(
            ["anime_id"],
            ["animes.id"],
            name=op.f("fk_characters_anime_id_animes"),
            ondelete="CASCADE",
        ),
        sa.PrimaryKeyConstraint("id", name=op.f("pk_characters")),
        sa.UniqueConstraint(
            "anime_id",
            "anilist_character_id",
            name="uq_characters_anime_id_anilist_character_id",
        ),
    )
    op.create_index(op.f("ix_characters_anime_id"), "characters", ["anime_id"], unique=False)

    op.create_table(
        "character_voice_actors",
        sa.Column("id", sa.Uuid(), nullable=False),
        sa.Column("character_id", sa.Uuid(), nullable=False),
        sa.Column("anilist_staff_id", sa.Integer(), nullable=False),
        sa.Column("name", sa.Text(), nullable=False),
        sa.Column("image_url", sa.Text(), nullable=True),
        sa.Column("language", sa.String(length=16), nullable=False),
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
        sa.ForeignKeyConstraint(
            ["character_id"],
            ["characters.id"],
            name=op.f("fk_character_voice_actors_character_id_characters"),
            ondelete="CASCADE",
        ),
        sa.PrimaryKeyConstraint("id", name=op.f("pk_character_voice_actors")),
        sa.UniqueConstraint(
            "character_id",
            "anilist_staff_id",
            name="uq_character_voice_actors_character_id_anilist_staff_id",
        ),
    )
    op.create_index(
        op.f("ix_character_voice_actors_character_id"),
        "character_voice_actors",
        ["character_id"],
        unique=False,
    )


def downgrade() -> None:
    op.drop_index(
        op.f("ix_character_voice_actors_character_id"), table_name="character_voice_actors"
    )
    op.drop_table("character_voice_actors")
    op.drop_index(op.f("ix_characters_anime_id"), table_name="characters")
    op.drop_table("characters")
