"""Copie les suivis V1 vers l'espace portable, sans toucher au protocole historique."""

import sqlalchemy as sa
from alembic import op
from sqlalchemy.dialects.postgresql import JSONB

revision = "0016_portable_sync"
down_revision = "0015_tmdb_media"
branch_labels = None
depends_on = None


def _account() -> sa.Column[object]:
    return sa.Column(
        "user_id", sa.UUID(), sa.ForeignKey("users.id", ondelete="CASCADE"), primary_key=True
    )


def upgrade() -> None:
    op.create_table(
        "portable_cursors", _account(), sa.Column("revision", sa.BigInteger(), nullable=False)
    )
    op.create_table(
        "portable_request_logs",
        _account(),
        sa.Column("client_request_id", sa.String(64), primary_key=True),
        sa.Column("revision", sa.BigInteger(), nullable=False),
    )
    op.create_table(
        "portable_states",
        _account(),
        sa.Column("entity", sa.String(24), primary_key=True),
        sa.Column("key", sa.String(192), primary_key=True),
        sa.Column("reset_at", sa.DateTime(timezone=True), nullable=True),
        sa.Column("revision", sa.BigInteger(), nullable=False),
        sa.Column("payload", JSONB(), nullable=False),
    )
    op.create_index(
        "ix_portable_states_user_id_revision", "portable_states", ["user_id", "revision"]
    )
    op.create_table(
        "portable_watch_sessions",
        _account(),
        sa.Column("client_session_id", sa.String(64), primary_key=True),
        sa.Column("payload", JSONB(), nullable=False),
    )

    # La traduction ne vit que pendant cette migration. Pas de jointure sur le titre.
    op.execute("""
        CREATE TEMP VIEW portable_anime_keys AS
        SELECT id, CASE
            WHEN tmdb_id > 0 THEN (CASE WHEN kind = 'movie' THEN 'tmdb:movie:' ELSE 'tmdb:tv:' END) || tmdb_id
            ELSE 'legacy:' || id END AS key
        FROM animes
    """)
    op.execute("""
        CREATE TEMP VIEW portable_episode_keys AS
        SELECT e.id, e.anime_id, CASE
            WHEN season_number >= 0 AND episode_number >= 0
            THEN concat_ws(':', a.key, 's' || season_number, 'e' || episode_number)
            ELSE e.id::text END AS key
        FROM episodes e JOIN portable_anime_keys a ON a.id = e.anime_id
    """)
    # Les anciennes valeurs par défaut à révision zéro doivent être visibles depuis since=0.
    op.execute("""
        INSERT INTO portable_states (user_id, entity, key, revision, payload)
        SELECT s.user_id, 'anime_state', a.key, greatest(s.revision, 1), jsonb_build_object(
            'anime_id', a.key, 'status', s.status, 'total_watch_time_seconds', s.total_watch_time_seconds,
            'episodes_watched', s.episodes_watched, 'score', s.score, 'is_favorite', s.is_favorite,
            'notes', s.notes, 'started_at', s.started_at, 'completed_at', s.completed_at,
            'is_deleted', s.is_deleted, 'updated_at', s.updated_at)
        FROM user_anime_states s JOIN portable_anime_keys a ON a.id = s.anime_id
    """)
    op.execute("""
        INSERT INTO portable_states (user_id, entity, key, revision, reset_at, payload)
        SELECT p.user_id, 'episode_progress', coalesce(e.key, p.episode_id::text), greatest(p.revision, 1),
            CASE WHEN p.is_deleted THEN p.updated_at END,
            jsonb_build_object(
                'anime_id', a.key, 'episode_id', coalesce(e.key, p.episode_id::text),
                'progress_seconds', p.progress_seconds, 'duration_seconds', p.duration_seconds,
                'is_completed', p.is_completed, 'completed_at', p.completed_at,
                'is_deleted', p.is_deleted, 'updated_at', p.updated_at)
        FROM user_episode_progress p JOIN portable_anime_keys a ON a.id = p.anime_id
        LEFT JOIN portable_episode_keys e ON e.id = p.episode_id AND e.anime_id = p.anime_id
    """)
    op.execute("""
        INSERT INTO portable_watch_sessions (user_id, client_session_id, payload)
        SELECT w.user_id, w.client_session_id, jsonb_build_object(
            'anime_id', a.key, 'episode_id', coalesce(e.key, w.episode_id::text),
            'started_at', w.started_at, 'ended_at', w.ended_at, 'watched_seconds', w.watched_seconds,
            'from_position_seconds', w.from_position_seconds, 'to_position_seconds', w.to_position_seconds)
        FROM watch_sessions w JOIN portable_anime_keys a ON a.id = w.anime_id
        LEFT JOIN portable_episode_keys e ON e.id = w.episode_id AND e.anime_id = w.anime_id
    """)
    op.execute("DROP VIEW portable_episode_keys")
    op.execute("DROP VIEW portable_anime_keys")
    op.execute("""
        INSERT INTO portable_cursors (user_id, revision)
        SELECT user_id, max(revision) FROM portable_states GROUP BY user_id
    """)


def downgrade() -> None:
    op.drop_table("portable_watch_sessions")
    op.drop_table("portable_states")
    op.drop_table("portable_request_logs")
    op.drop_table("portable_cursors")
