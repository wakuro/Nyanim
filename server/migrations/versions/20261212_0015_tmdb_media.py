"""Distingue les identifiants /movie et /tv et rectifie les séries identifiables.

Revision ID: 0015_tmdb_media
Revises: 0014_discovery_titles
"""

import sqlalchemy as sa
from alembic import op

revision = "0015_tmdb_media"
down_revision = "0014_discovery_titles"
branch_labels = None
depends_on = None


def upgrade() -> None:
    # L'ancien parseur traitait les séries d'un épisode comme des films.
    # Ces attributs viennent de /tv uniquement : ne pas deviner sur la durée
    # ou le nombre d'épisodes seul, également renseigné pour les vrais films.
    op.execute("""
        UPDATE animes SET kind = 'tv'
        WHERE tmdb_id IS NOT NULL AND kind = 'movie'
          AND (tmdb_type IN ('Scripted', 'Miniseries', 'Reality', 'Documentary',
                             'Talk Show', 'Video', 'News')
               OR cardinality(networks) > 0 OR last_air_date IS NOT NULL)
    """)
    op.create_index(
        "uq_animes_tmdb_media", "animes", ["tmdb_id", sa.text("(kind = 'movie')")], unique=True
    )
    op.drop_constraint("uq_animes_tmdb_id", "animes", type_="unique")


def downgrade() -> None:
    # S'il existe désormais un numéro partagé, PostgreSQL refuse le retour
    # en arrière plutôt que de perdre une des deux fiches.
    op.create_unique_constraint("uq_animes_tmdb_id", "animes", ["tmdb_id"])
    op.drop_index("uq_animes_tmdb_media", table_name="animes")
