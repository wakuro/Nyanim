"""Remplace les identifiants AniList par des identifiants TMDB.

AniList → TMDB : le rapprochement et l'enrichissement passent désormais par
l'API TMDB v3 (``anima/integrations/tmdb.py``). Les colonnes sont renommées
et **vidées** — un identifiant AniList n'a aucun sens chez TMDB, garder les
anciennes valeurs ferait croire à une continuité qui n'existe pas. Les
données existantes (16 œuvres créées au cours du premier jour) seront
re-rapprochées et ré-importées par la prochaine passe d'ingestion via la
table d'alias et les identifiants TMDB.

Ordre des opérations : les contraintes/index uniques sont d'abord déposés
(ils référencent les colonnes renommées), puis les colonnes sont renommées,
puis tout est recréé sous les nouveaux noms. Sans cet ordre, PostgreSQL
rejette le renommage d'une colonne encore référencée par une contrainte
composite.

Revision ID: 0005_tmdb_ids
Revises: 0004_characters
"""

from __future__ import annotations

from alembic import op

revision: str = "0005_tmdb_ids"
down_revision: str | None = "0004_characters"
branch_labels: str | None = None
depends_on: str | None = None


def upgrade() -> None:
    # ── animes ─────────────────────────────────────────────────────────────
    # ``tmdb_id`` existait déjà (prévu mais jamais rempli par AniList) : on
    # supprime ``anilist_id`` plutôt que de le renommer, et on rend l'existant
    # unique — c'est lui la clé de rapprochement désormais.
    op.drop_constraint("uq_animes_anilist_id", "animes", type_="unique")
    op.drop_column("animes", "anilist_id")
    # Un id MAL venait d'AniList : il ne dit plus rien de vrai non plus.
    op.execute("UPDATE animes SET tmdb_id = NULL, mal_id = NULL")
    op.create_unique_constraint("uq_animes_tmdb_id", "animes", ["tmdb_id"])

    # ── anime_seasons ──────────────────────────────────────────────────────
    op.drop_index("ix_anime_seasons_anilist_id", table_name="anime_seasons")
    op.alter_column("anime_seasons", "anilist_id", new_column_name="tmdb_id")
    op.execute("UPDATE anime_seasons SET tmdb_id = NULL")
    op.create_index("ix_anime_seasons_tmdb_id", "anime_seasons", ["tmdb_id"])

    # ── characters ─────────────────────────────────────────────────────────
    op.drop_constraint("uq_characters_anime_id_anilist_character_id", "characters", type_="unique")
    op.alter_column("characters", "anilist_character_id", new_column_name="tmdb_character_id")
    op.create_unique_constraint(
        "uq_characters_anime_id_tmdb_character_id",
        "characters",
        ["anime_id", "tmdb_character_id"],
    )

    # ── character_voice_actors ─────────────────────────────────────────────
    op.drop_constraint(
        "uq_character_voice_actors_character_id_anilist_staff_id",
        "character_voice_actors",
        type_="unique",
    )
    op.alter_column("character_voice_actors", "anilist_staff_id", new_column_name="tmdb_person_id")
    op.create_unique_constraint(
        "uq_character_voice_actors_character_id_tmdb_person_id",
        "character_voice_actors",
        ["character_id", "tmdb_person_id"],
    )


def downgrade() -> None:
    # Symétrique, sans les UPDATE de vidage (irréversibles).
    op.drop_constraint(
        "uq_character_voice_actors_character_id_tmdb_person_id",
        "character_voice_actors",
        type_="unique",
    )
    op.alter_column("character_voice_actors", "tmdb_person_id", new_column_name="anilist_staff_id")
    op.create_unique_constraint(
        "uq_character_voice_actors_character_id_anilist_staff_id",
        "character_voice_actors",
        ["character_id", "anilist_staff_id"],
    )

    op.drop_constraint("uq_characters_anime_id_tmdb_character_id", "characters", type_="unique")
    op.alter_column("characters", "tmdb_character_id", new_column_name="anilist_character_id")
    op.create_unique_constraint(
        "uq_characters_anime_id_anilist_character_id",
        "characters",
        ["anime_id", "anilist_character_id"],
    )

    op.drop_index("ix_anime_seasons_tmdb_id", table_name="anime_seasons")
    op.alter_column("anime_seasons", "tmdb_id", new_column_name="anilist_id")
    op.create_index("ix_anime_seasons_anilist_id", "anime_seasons", ["anilist_id"])

    op.drop_constraint("uq_animes_tmdb_id", "animes", type_="unique")
    op.alter_column("animes", "tmdb_id", new_column_name="anilist_id")
    op.create_unique_constraint("uq_animes_anilist_id", "animes", ["anilist_id"])
