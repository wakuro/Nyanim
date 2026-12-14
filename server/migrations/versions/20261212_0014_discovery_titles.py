"""Clés normalisées pour la recherche de titres et d'alias (pg_trgm de 0001).

Revision ID: 0014_discovery_titles
Revises: 0013_user_episode_overrides
"""

from __future__ import annotations

import sqlalchemy as sa
from alembic import op

revision: str = "0014_discovery_titles"
down_revision: str | None = "0013_user_episode_overrides"
branch_labels: str | None = None
depends_on: str | None = None


def _add_key(table: str, index: str, columns: str) -> None:
    value = rf"""replace(replace(replace(replace(regexp_replace(
        lower(normalize({columns}, NFKD)), U&'[\0300-\036F\3099\309A]', '', 'g'),
        'œ', 'oe'), 'æ', 'ae'), 'ß', 'ss'), 'ø', 'o')"""
    expression = f"""
        replace(regexp_replace({value}, '[^[:alnum:]|]+', '', 'g'), '|', '||') ||
        regexp_replace({value}, '[^[:alnum:]]+', '|', 'g')
    """
    op.add_column(table, sa.Column("title_key", sa.Text(), sa.Computed(expression), nullable=False))
    op.create_index(
        index,
        table,
        ["title_key"],
        postgresql_using="gin",
        postgresql_ops={"title_key": "gin_trgm_ops"},
    )


def upgrade() -> None:
    _add_key(
        "animes",
        "ix_animes_titles_trgm",
        """
        '|' || canonical_title || '|' || coalesce(title_fr, '') || '|' ||
        coalesce(title_romaji, '') || '|' || coalesce(title_english, '') || '|' ||
        coalesce(title_native, '') || '|' ||
        replace(coalesce(extra ->> 'alt_titles', ''), '", "', '|') || '|' || search_text || '|'
        """,
    )
    _add_key("anime_aliases", "ix_aliases_titles_trgm", "'|' || raw_title || '|'")


def downgrade() -> None:
    op.drop_column("anime_aliases", "title_key")
    op.drop_column("animes", "title_key")
