"""Schéma initial d'Anima.

Revision ID: 0001_initial
Revises:
Create Date: 2026-08-30

Ce DDL est **généré depuis les modèles SQLAlchemy**, pas transcrit à la main :
c'est la seule façon de garantir qu'aucune colonne, contrainte ou index ne
diverge silencieusement entre le code et la base. Les révisions suivantes
seront, elles, de véritables diffs produits par ``alembic revision
--autogenerate``.
"""

from __future__ import annotations

from collections.abc import Sequence

from alembic import op

revision: str = "0001_initial"
down_revision: str | None = None
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    # Recherche par similarité sur les titres : indispensable aux index
    # ``gin_trgm_ops`` déclarés sur ``animes``.
    op.execute("CREATE EXTENSION IF NOT EXISTS pg_trgm")

    op.execute(
        """
CREATE TYPE anime_kind AS ENUM ('tv', 'movie', 'ova', 'ona', 'special')
        """
    )
    op.execute(
        """
CREATE TYPE anime_status AS ENUM ('releasing', 'finished', 'not_yet_released', 'cancelled')
        """
    )
    op.execute(
        """
CREATE TYPE season_name AS ENUM ('winter', 'spring', 'summer', 'fall')
        """
    )
    op.execute(
        """
CREATE TYPE feed_kind AS ENUM ('nyaa_rss', 'generic_rss')
        """
    )
    op.execute(
        """
CREATE TYPE feed_scope AS ENUM ('global', 'user')
        """
    )
    op.execute(
        """
CREATE TYPE feed_status AS ENUM ('never_run', 'ok', 'unreachable', 'parse_failed', 'rejected')
        """
    )
    op.execute(
        """
CREATE TYPE match_status AS ENUM ('pending', 'resolved', 'ignored')
        """
    )
    op.execute(
        """
CREATE TYPE language_kind AS ENUM ('multi', 'subfrench', 'vostfr', 'vf', 'vosta', 'raw', 'unknown')
        """
    )
    op.execute(
        """
CREATE TYPE resolution AS ENUM ('2160p', '1080p', '720p', '480p', 'unknown')
        """
    )
    op.execute(
        """
CREATE TYPE video_codec AS ENUM ('h264', 'h265', 'av1', 'vp9', 'unknown')
        """
    )
    op.execute(
        """
CREATE TYPE audio_codec AS ENUM ('aac', 'eac3', 'ac3', 'flac', 'opus', 'unknown')
        """
    )
    op.execute(
        """
CREATE TYPE source_platform AS ENUM ('crunchyroll', 'adn', 'netflix', 'disney_plus', 'amazon', 'hidive', 'bluray', 'unknown')
        """
    )
    op.execute(
        """
CREATE TYPE release_visibility AS ENUM ('public', 'owner_only')
        """
    )
    op.execute(
        """
CREATE TYPE takedown_status AS ENUM ('active', 'hidden', 'removed')
        """
    )
    op.execute(
        """
CREATE TYPE watch_status AS ENUM ('watching', 'plan_to_watch', 'completed', 'dropped', 'on_hold')
        """
    )
    op.execute(
        """
CREATE TYPE user_role AS ENUM ('user', 'moderator', 'admin')
        """
    )
    op.execute(
        """
CREATE TABLE genres (
	id UUID NOT NULL, 
	slug VARCHAR(64) NOT NULL, 
	name_fr VARCHAR(64) NOT NULL, 
	name_en VARCHAR(64) NOT NULL, 
	created_at TIMESTAMP WITH TIME ZONE DEFAULT now() NOT NULL, 
	updated_at TIMESTAMP WITH TIME ZONE DEFAULT now() NOT NULL, 
	CONSTRAINT pk_genres PRIMARY KEY (id), 
	CONSTRAINT uq_genres_slug UNIQUE (slug)
)
        """
    )
    op.execute(
        """
CREATE TABLE animes (
	id UUID NOT NULL, 
	anilist_id INTEGER, 
	mal_id INTEGER, 
	tmdb_id INTEGER, 
	canonical_title TEXT NOT NULL, 
	title_romaji TEXT, 
	title_english TEXT, 
	title_native TEXT, 
	search_text TEXT DEFAULT '' NOT NULL, 
	kind anime_kind NOT NULL, 
	status anime_status NOT NULL, 
	synopsis_en TEXT, 
	synopsis_fr TEXT, 
	cover_image_url TEXT, 
	banner_image_url TEXT, 
	color_hex VARCHAR(9), 
	season_year SMALLINT, 
	season_name season_name, 
	start_date DATE, 
	end_date DATE, 
	average_score FLOAT, 
	popularity_score FLOAT, 
	external_popularity INTEGER, 
	studios TEXT[] DEFAULT ARRAY[]::text[] NOT NULL, 
	metadata_synced_at TIMESTAMP WITH TIME ZONE, 
	extra JSONB DEFAULT '{}'::jsonb NOT NULL, 
	created_at TIMESTAMP WITH TIME ZONE DEFAULT now() NOT NULL, 
	updated_at TIMESTAMP WITH TIME ZONE DEFAULT now() NOT NULL, 
	CONSTRAINT pk_animes PRIMARY KEY (id), 
	CONSTRAINT uq_animes_anilist_id UNIQUE (anilist_id), 
	CONSTRAINT uq_animes_mal_id UNIQUE (mal_id)
)
        """
    )
    op.execute(
        """
CREATE INDEX ix_animes_search_vector ON animes USING gin (search_text gin_trgm_ops)
        """
    )
    op.execute(
        """
CREATE INDEX ix_animes_tmdb_id ON animes (tmdb_id)
        """
    )
    op.execute(
        """
CREATE INDEX ix_animes_season_year_season_name ON animes (season_year, season_name)
        """
    )
    op.execute(
        """
CREATE INDEX ix_animes_popularity_score ON animes (popularity_score DESC NULLS LAST)
        """
    )
    op.execute(
        """
CREATE INDEX ix_animes_season_year ON animes (season_year)
        """
    )
    op.execute(
        """
CREATE TABLE parser_profiles (
	id UUID NOT NULL, 
	slug VARCHAR(64) NOT NULL, 
	name VARCHAR(128) NOT NULL, 
	description TEXT, 
	is_builtin BOOLEAN NOT NULL, 
	rules JSONB DEFAULT '{}'::jsonb NOT NULL, 
	created_at TIMESTAMP WITH TIME ZONE DEFAULT now() NOT NULL, 
	updated_at TIMESTAMP WITH TIME ZONE DEFAULT now() NOT NULL, 
	CONSTRAINT pk_parser_profiles PRIMARY KEY (id), 
	CONSTRAINT uq_parser_profiles_slug UNIQUE (slug)
)
        """
    )
    op.execute(
        """
CREATE TABLE users (
	id UUID NOT NULL, 
	email VARCHAR(320) NOT NULL, 
	email_normalized VARCHAR(320) NOT NULL, 
	password_hash TEXT NOT NULL, 
	display_name VARCHAR(64), 
	avatar_url TEXT, 
	role user_role NOT NULL, 
	is_active BOOLEAN NOT NULL, 
	is_email_verified BOOLEAN NOT NULL, 
	last_login_at TIMESTAMP WITH TIME ZONE, 
	created_at TIMESTAMP WITH TIME ZONE DEFAULT now() NOT NULL, 
	updated_at TIMESTAMP WITH TIME ZONE DEFAULT now() NOT NULL, 
	CONSTRAINT pk_users PRIMARY KEY (id), 
	CONSTRAINT uq_users_email UNIQUE (email), 
	CONSTRAINT uq_users_email_normalized UNIQUE (email_normalized)
)
        """
    )
    op.execute(
        """
CREATE TABLE revoked_token_families (
	id UUID NOT NULL, 
	family_id UUID NOT NULL, 
	user_id UUID NOT NULL, 
	reason VARCHAR(64) NOT NULL, 
	detected_reuse BOOLEAN NOT NULL, 
	created_at TIMESTAMP WITH TIME ZONE DEFAULT now() NOT NULL, 
	updated_at TIMESTAMP WITH TIME ZONE DEFAULT now() NOT NULL, 
	CONSTRAINT pk_revoked_token_families PRIMARY KEY (id), 
	CONSTRAINT uq_revoked_token_families_family_id UNIQUE (family_id), 
	CONSTRAINT fk_revoked_token_families_user_id_users FOREIGN KEY(user_id) REFERENCES users (id) ON DELETE CASCADE
)
        """
    )
    op.execute(
        """
CREATE INDEX ix_revoked_token_families_user_id ON revoked_token_families (user_id)
        """
    )
    op.execute(
        """
CREATE TABLE anime_genres (
	anime_id UUID NOT NULL, 
	genre_id UUID NOT NULL, 
	CONSTRAINT pk_anime_genres PRIMARY KEY (anime_id, genre_id), 
	CONSTRAINT fk_anime_genres_anime_id_animes FOREIGN KEY(anime_id) REFERENCES animes (id) ON DELETE CASCADE, 
	CONSTRAINT fk_anime_genres_genre_id_genres FOREIGN KEY(genre_id) REFERENCES genres (id) ON DELETE CASCADE
)
        """
    )
    op.execute(
        """
CREATE TABLE anime_seasons (
	id UUID NOT NULL, 
	anime_id UUID NOT NULL, 
	season_number SMALLINT NOT NULL, 
	anilist_id INTEGER, 
	title TEXT, 
	episode_count SMALLINT, 
	absolute_offset INTEGER, 
	season_year SMALLINT, 
	season_name season_name, 
	created_at TIMESTAMP WITH TIME ZONE DEFAULT now() NOT NULL, 
	updated_at TIMESTAMP WITH TIME ZONE DEFAULT now() NOT NULL, 
	CONSTRAINT pk_anime_seasons PRIMARY KEY (id), 
	CONSTRAINT uq_anime_seasons_anime_id_season_number UNIQUE (anime_id, season_number), 
	CONSTRAINT fk_anime_seasons_anime_id_animes FOREIGN KEY(anime_id) REFERENCES animes (id) ON DELETE CASCADE
)
        """
    )
    op.execute(
        """
CREATE INDEX ix_anime_seasons_anime_id ON anime_seasons (anime_id)
        """
    )
    op.execute(
        """
CREATE INDEX ix_anime_seasons_anilist_id ON anime_seasons (anilist_id)
        """
    )
    op.execute(
        """
CREATE TABLE anime_aliases (
	id UUID NOT NULL, 
	anime_id UUID NOT NULL, 
	normalized_title TEXT NOT NULL, 
	raw_title TEXT NOT NULL, 
	season_number SMALLINT, 
	source VARCHAR(16) NOT NULL, 
	confidence FLOAT NOT NULL, 
	created_at TIMESTAMP WITH TIME ZONE DEFAULT now() NOT NULL, 
	updated_at TIMESTAMP WITH TIME ZONE DEFAULT now() NOT NULL, 
	CONSTRAINT pk_anime_aliases PRIMARY KEY (id), 
	CONSTRAINT fk_anime_aliases_anime_id_animes FOREIGN KEY(anime_id) REFERENCES animes (id) ON DELETE CASCADE, 
	CONSTRAINT uq_anime_aliases_normalized_title UNIQUE (normalized_title)
)
        """
    )
    op.execute(
        """
CREATE INDEX ix_anime_aliases_anime_id ON anime_aliases (anime_id)
        """
    )
    op.execute(
        """
CREATE INDEX ix_anime_aliases_anime_id_season_number ON anime_aliases (anime_id, season_number)
        """
    )
    op.execute(
        """
CREATE TABLE episodes (
	id UUID NOT NULL, 
	anime_id UUID NOT NULL, 
	season_number SMALLINT NOT NULL, 
	episode_number INTEGER NOT NULL, 
	absolute_number INTEGER, 
	title TEXT, 
	title_fr TEXT, 
	synopsis TEXT, 
	thumbnail_url TEXT, 
	duration_seconds INTEGER, 
	air_date DATE, 
	published_at TIMESTAMP WITH TIME ZONE, 
	created_at TIMESTAMP WITH TIME ZONE DEFAULT now() NOT NULL, 
	updated_at TIMESTAMP WITH TIME ZONE DEFAULT now() NOT NULL, 
	CONSTRAINT pk_episodes PRIMARY KEY (id), 
	CONSTRAINT uq_episodes_anime_id_season_number_episode_number UNIQUE (anime_id, season_number, episode_number), 
	CONSTRAINT fk_episodes_anime_id_animes FOREIGN KEY(anime_id) REFERENCES animes (id) ON DELETE CASCADE
)
        """
    )
    op.execute(
        """
CREATE INDEX ix_episodes_anime_id ON episodes (anime_id)
        """
    )
    op.execute(
        """
CREATE INDEX ix_episodes_anime_id_season_number_episode_number_air ON episodes (anime_id, season_number, episode_number)
        """
    )
    op.execute(
        """
CREATE INDEX ix_episodes_absolute_number ON episodes (absolute_number)
        """
    )
    op.execute(
        """
CREATE INDEX ix_episodes_published_at ON episodes (published_at DESC NULLS LAST)
        """
    )
    op.execute(
        """
CREATE TABLE feed_sources (
	id UUID NOT NULL, 
	name VARCHAR(128) NOT NULL, 
	url TEXT NOT NULL, 
	kind feed_kind NOT NULL, 
	scope feed_scope NOT NULL, 
	owner_user_id UUID, 
	parser_profile_id UUID, 
	enabled BOOLEAN NOT NULL, 
	priority SMALLINT NOT NULL, 
	poll_interval_seconds INTEGER NOT NULL, 
	last_polled_at TIMESTAMP WITH TIME ZONE, 
	last_success_at TIMESTAMP WITH TIME ZONE, 
	last_status feed_status NOT NULL, 
	last_error TEXT, 
	consecutive_failures INTEGER NOT NULL, 
	etag VARCHAR(256), 
	last_modified VARCHAR(64), 
	stats JSONB DEFAULT '{}'::jsonb NOT NULL, 
	created_at TIMESTAMP WITH TIME ZONE DEFAULT now() NOT NULL, 
	updated_at TIMESTAMP WITH TIME ZONE DEFAULT now() NOT NULL, 
	CONSTRAINT pk_feed_sources PRIMARY KEY (id), 
	CONSTRAINT uq_feed_sources_scope_owner_user_id_url UNIQUE (scope, owner_user_id, url), 
	CONSTRAINT fk_feed_sources_owner_user_id_users FOREIGN KEY(owner_user_id) REFERENCES users (id) ON DELETE CASCADE, 
	CONSTRAINT fk_feed_sources_parser_profile_id_parser_profiles FOREIGN KEY(parser_profile_id) REFERENCES parser_profiles (id) ON DELETE SET NULL
)
        """
    )
    op.execute(
        """
CREATE INDEX ix_feed_sources_enabled_priority ON feed_sources (enabled, priority DESC)
        """
    )
    op.execute(
        """
CREATE INDEX ix_feed_sources_owner_user_id ON feed_sources (owner_user_id)
        """
    )
    op.execute(
        """
CREATE INDEX ix_feed_sources_owner_user_id_scope ON feed_sources (owner_user_id, scope)
        """
    )
    op.execute(
        """
CREATE TABLE takedown_requests (
	id UUID NOT NULL, 
	info_hash VARCHAR(40), 
	anime_id UUID, 
	requester TEXT NOT NULL, 
	reason TEXT NOT NULL, 
	status VARCHAR(16) NOT NULL, 
	handled_at TIMESTAMP WITH TIME ZONE, 
	handled_by_id UUID, 
	notes TEXT, 
	created_at TIMESTAMP WITH TIME ZONE DEFAULT now() NOT NULL, 
	updated_at TIMESTAMP WITH TIME ZONE DEFAULT now() NOT NULL, 
	CONSTRAINT pk_takedown_requests PRIMARY KEY (id), 
	CONSTRAINT fk_takedown_requests_anime_id_animes FOREIGN KEY(anime_id) REFERENCES animes (id) ON DELETE CASCADE, 
	CONSTRAINT fk_takedown_requests_handled_by_id_users FOREIGN KEY(handled_by_id) REFERENCES users (id) ON DELETE SET NULL
)
        """
    )
    op.execute(
        """
CREATE INDEX ix_takedown_requests_anime_id ON takedown_requests (anime_id)
        """
    )
    op.execute(
        """
CREATE INDEX ix_takedown_requests_info_hash ON takedown_requests (info_hash)
        """
    )
    op.execute(
        """
CREATE TABLE user_sync_cursors (
	user_id UUID NOT NULL, 
	revision BIGINT NOT NULL, 
	last_sync_at TIMESTAMP WITH TIME ZONE, 
	created_at TIMESTAMP WITH TIME ZONE DEFAULT now() NOT NULL, 
	updated_at TIMESTAMP WITH TIME ZONE DEFAULT now() NOT NULL, 
	CONSTRAINT pk_user_sync_cursors PRIMARY KEY (user_id), 
	CONSTRAINT fk_user_sync_cursors_user_id_users FOREIGN KEY(user_id) REFERENCES users (id) ON DELETE CASCADE
)
        """
    )
    op.execute(
        """
CREATE TABLE sync_request_logs (
	user_id UUID NOT NULL, 
	client_request_id VARCHAR(64) NOT NULL, 
	revision BIGINT NOT NULL, 
	applied_count INTEGER NOT NULL, 
	conflict_count INTEGER NOT NULL, 
	created_at TIMESTAMP WITH TIME ZONE DEFAULT now() NOT NULL, 
	updated_at TIMESTAMP WITH TIME ZONE DEFAULT now() NOT NULL, 
	CONSTRAINT pk_sync_request_logs PRIMARY KEY (user_id, client_request_id), 
	CONSTRAINT fk_sync_request_logs_user_id_users FOREIGN KEY(user_id) REFERENCES users (id) ON DELETE CASCADE
)
        """
    )
    op.execute(
        """
CREATE INDEX ix_sync_request_logs_created_at ON sync_request_logs (created_at)
        """
    )
    op.execute(
        """
CREATE TABLE user_devices (
	id UUID NOT NULL, 
	user_id UUID NOT NULL, 
	install_id VARCHAR(128) NOT NULL, 
	platform VARCHAR(16) NOT NULL, 
	model_name VARCHAR(128), 
	app_version VARCHAR(32), 
	last_seen_at TIMESTAMP WITH TIME ZONE, 
	last_sync_at TIMESTAMP WITH TIME ZONE, 
	is_revoked BOOLEAN NOT NULL, 
	created_at TIMESTAMP WITH TIME ZONE DEFAULT now() NOT NULL, 
	updated_at TIMESTAMP WITH TIME ZONE DEFAULT now() NOT NULL, 
	CONSTRAINT pk_user_devices PRIMARY KEY (id), 
	CONSTRAINT uq_user_devices_user_id_install_id UNIQUE (user_id, install_id), 
	CONSTRAINT fk_user_devices_user_id_users FOREIGN KEY(user_id) REFERENCES users (id) ON DELETE CASCADE
)
        """
    )
    op.execute(
        """
CREATE INDEX ix_user_devices_user_id_last_seen_at ON user_devices (user_id, last_seen_at)
        """
    )
    op.execute(
        """
CREATE INDEX ix_user_devices_user_id ON user_devices (user_id)
        """
    )
    op.execute(
        """
CREATE TABLE user_preferences (
	id UUID NOT NULL, 
	user_id UUID NOT NULL, 
	preferred_langs TEXT[] DEFAULT ARRAY['vostfr','vf']::text[] NOT NULL, 
	preferred_resolutions TEXT[] DEFAULT ARRAY['1080p','720p']::text[] NOT NULL, 
	preferred_codecs TEXT[] DEFAULT ARRAY['h264','h265','av1']::text[] NOT NULL, 
	max_file_size_mb INTEGER, 
	min_seeders INTEGER NOT NULL, 
	data_saver BOOLEAN NOT NULL, 
	prefer_multi_audio BOOLEAN NOT NULL, 
	onboarding_completed BOOLEAN NOT NULL, 
	onboarding_completed_at TIMESTAMP WITH TIME ZONE, 
	ui JSONB DEFAULT '{}'::jsonb NOT NULL, 
	created_at TIMESTAMP WITH TIME ZONE DEFAULT now() NOT NULL, 
	updated_at TIMESTAMP WITH TIME ZONE DEFAULT now() NOT NULL, 
	CONSTRAINT pk_user_preferences PRIMARY KEY (id), 
	CONSTRAINT uq_user_preferences_user_id UNIQUE (user_id), 
	CONSTRAINT fk_user_preferences_user_id_users FOREIGN KEY(user_id) REFERENCES users (id) ON DELETE CASCADE
)
        """
    )
    op.execute(
        """
CREATE TABLE refresh_tokens (
	id UUID NOT NULL, 
	user_id UUID NOT NULL, 
	device_id UUID, 
	token_hash VARCHAR(64) NOT NULL, 
	family_id UUID NOT NULL, 
	jti UUID NOT NULL, 
	expires_at TIMESTAMP WITH TIME ZONE NOT NULL, 
	consumed_at TIMESTAMP WITH TIME ZONE, 
	revoked_at TIMESTAMP WITH TIME ZONE, 
	revoked_reason VARCHAR(64), 
	replaced_by_id UUID, 
	user_agent TEXT, 
	ip_address VARCHAR(45), 
	created_at TIMESTAMP WITH TIME ZONE DEFAULT now() NOT NULL, 
	updated_at TIMESTAMP WITH TIME ZONE DEFAULT now() NOT NULL, 
	CONSTRAINT pk_refresh_tokens PRIMARY KEY (id), 
	CONSTRAINT fk_refresh_tokens_user_id_users FOREIGN KEY(user_id) REFERENCES users (id) ON DELETE CASCADE, 
	CONSTRAINT fk_refresh_tokens_device_id_user_devices FOREIGN KEY(device_id) REFERENCES user_devices (id) ON DELETE CASCADE, 
	CONSTRAINT uq_refresh_tokens_token_hash UNIQUE (token_hash), 
	CONSTRAINT uq_refresh_tokens_jti UNIQUE (jti), 
	CONSTRAINT fk_refresh_tokens_replaced_by_id_refresh_tokens FOREIGN KEY(replaced_by_id) REFERENCES refresh_tokens (id) ON DELETE SET NULL
)
        """
    )
    op.execute(
        """
CREATE INDEX ix_refresh_tokens_device_id ON refresh_tokens (device_id)
        """
    )
    op.execute(
        """
CREATE INDEX ix_refresh_tokens_user_id ON refresh_tokens (user_id)
        """
    )
    op.execute(
        """
CREATE INDEX ix_refresh_tokens_user_id_expires_at ON refresh_tokens (user_id, expires_at)
        """
    )
    op.execute(
        """
CREATE INDEX ix_refresh_tokens_family_id_created_at ON refresh_tokens (family_id, created_at)
        """
    )
    op.execute(
        """
CREATE TABLE ingestion_runs (
	id UUID NOT NULL, 
	feed_source_id UUID NOT NULL, 
	started_at TIMESTAMP WITH TIME ZONE NOT NULL, 
	finished_at TIMESTAMP WITH TIME ZONE, 
	status feed_status NOT NULL, 
	items_seen INTEGER NOT NULL, 
	items_new INTEGER NOT NULL, 
	items_duplicate INTEGER NOT NULL, 
	items_pending INTEGER NOT NULL, 
	items_failed INTEGER NOT NULL, 
	error TEXT, 
	created_at TIMESTAMP WITH TIME ZONE DEFAULT now() NOT NULL, 
	updated_at TIMESTAMP WITH TIME ZONE DEFAULT now() NOT NULL, 
	CONSTRAINT pk_ingestion_runs PRIMARY KEY (id), 
	CONSTRAINT fk_ingestion_runs_feed_source_id_feed_sources FOREIGN KEY(feed_source_id) REFERENCES feed_sources (id) ON DELETE CASCADE
)
        """
    )
    op.execute(
        """
CREATE INDEX ix_ingestion_runs_feed_source_id_started_at ON ingestion_runs (feed_source_id, started_at DESC)
        """
    )
    op.execute(
        """
CREATE TABLE pending_matches (
	id UUID NOT NULL, 
	raw_title TEXT NOT NULL, 
	normalized_title TEXT NOT NULL, 
	feed_source_id UUID, 
	parsed JSONB DEFAULT '{}'::jsonb NOT NULL, 
	candidates JSONB DEFAULT '[]'::jsonb NOT NULL, 
	occurrences INTEGER NOT NULL, 
	status match_status NOT NULL, 
	resolved_anime_id UUID, 
	resolved_by_id UUID, 
	resolved_at TIMESTAMP WITH TIME ZONE, 
	created_at TIMESTAMP WITH TIME ZONE DEFAULT now() NOT NULL, 
	updated_at TIMESTAMP WITH TIME ZONE DEFAULT now() NOT NULL, 
	CONSTRAINT pk_pending_matches PRIMARY KEY (id), 
	CONSTRAINT uq_pending_matches_normalized_title UNIQUE (normalized_title), 
	CONSTRAINT fk_pending_matches_feed_source_id_feed_sources FOREIGN KEY(feed_source_id) REFERENCES feed_sources (id) ON DELETE SET NULL, 
	CONSTRAINT fk_pending_matches_resolved_anime_id_animes FOREIGN KEY(resolved_anime_id) REFERENCES animes (id) ON DELETE SET NULL, 
	CONSTRAINT fk_pending_matches_resolved_by_id_users FOREIGN KEY(resolved_by_id) REFERENCES users (id) ON DELETE SET NULL
)
        """
    )
    op.execute(
        """
CREATE INDEX ix_pending_matches_feed_source_id ON pending_matches (feed_source_id)
        """
    )
    op.execute(
        """
CREATE INDEX ix_pending_matches_status_created_at ON pending_matches (status, created_at)
        """
    )
    op.execute(
        """
CREATE TABLE releases (
	id UUID NOT NULL, 
	episode_id UUID NOT NULL, 
	feed_source_id UUID, 
	owner_user_id UUID, 
	info_hash VARCHAR(40) NOT NULL, 
	magnet_uri TEXT NOT NULL, 
	torrent_url TEXT, 
	external_id VARCHAR(64), 
	raw_title TEXT NOT NULL, 
	release_group VARCHAR(64), 
	language_kind language_kind NOT NULL, 
	audio_langs TEXT[] DEFAULT ARRAY[]::text[] NOT NULL, 
	sub_langs TEXT[] DEFAULT ARRAY[]::text[] NOT NULL, 
	resolution resolution NOT NULL, 
	video_codec video_codec NOT NULL, 
	audio_codec audio_codec NOT NULL, 
	source_platform source_platform NOT NULL, 
	flags TEXT[] DEFAULT ARRAY[]::text[] NOT NULL, 
	size_bytes BIGINT NOT NULL, 
	seeders INTEGER NOT NULL, 
	leechers INTEGER NOT NULL, 
	completed_downloads INTEGER NOT NULL, 
	swarm_checked_at TIMESTAMP WITH TIME ZONE, 
	published_at TIMESTAMP WITH TIME ZONE, 
	is_trusted BOOLEAN NOT NULL, 
	is_remake BOOLEAN NOT NULL, 
	visibility release_visibility NOT NULL, 
	takedown_status takedown_status NOT NULL, 
	parsed JSONB DEFAULT '{}'::jsonb NOT NULL, 
	created_at TIMESTAMP WITH TIME ZONE DEFAULT now() NOT NULL, 
	updated_at TIMESTAMP WITH TIME ZONE DEFAULT now() NOT NULL, 
	CONSTRAINT pk_releases PRIMARY KEY (id), 
	CONSTRAINT ck_releases_info_hash_len CHECK (char_length(info_hash) = 40), 
	CONSTRAINT fk_releases_episode_id_episodes FOREIGN KEY(episode_id) REFERENCES episodes (id) ON DELETE CASCADE, 
	CONSTRAINT fk_releases_feed_source_id_feed_sources FOREIGN KEY(feed_source_id) REFERENCES feed_sources (id) ON DELETE SET NULL, 
	CONSTRAINT fk_releases_owner_user_id_users FOREIGN KEY(owner_user_id) REFERENCES users (id) ON DELETE CASCADE, 
	CONSTRAINT uq_releases_info_hash UNIQUE (info_hash)
)
        """
    )
    op.execute(
        """
CREATE INDEX ix_releases_episode_id_seeders ON releases (episode_id, seeders DESC)
        """
    )
    op.execute(
        """
CREATE INDEX ix_releases_visibility_takedown ON releases (visibility, takedown_status)
        """
    )
    op.execute(
        """
CREATE INDEX ix_releases_external_id ON releases (external_id)
        """
    )
    op.execute(
        """
CREATE INDEX ix_releases_episode_id_resolution_codec ON releases (episode_id, resolution, video_codec, language_kind)
        """
    )
    op.execute(
        """
CREATE INDEX ix_releases_feed_source_id ON releases (feed_source_id)
        """
    )
    op.execute(
        """
CREATE INDEX ix_releases_episode_id ON releases (episode_id)
        """
    )
    op.execute(
        """
CREATE INDEX ix_releases_published_at ON releases (published_at DESC NULLS LAST)
        """
    )
    op.execute(
        """
CREATE INDEX ix_releases_owner_user_id ON releases (owner_user_id)
        """
    )
    op.execute(
        """
CREATE INDEX ix_releases_release_group ON releases (release_group)
        """
    )
    op.execute(
        """
CREATE TABLE user_anime_states (
	id UUID NOT NULL, 
	user_id UUID NOT NULL, 
	anime_id UUID NOT NULL, 
	status watch_status NOT NULL, 
	total_watch_time_seconds INTEGER NOT NULL, 
	episodes_watched SMALLINT NOT NULL, 
	score SMALLINT, 
	is_favorite BOOLEAN NOT NULL, 
	notes TEXT, 
	started_at TIMESTAMP WITH TIME ZONE, 
	completed_at TIMESTAMP WITH TIME ZONE, 
	revision BIGINT NOT NULL, 
	last_device_id UUID, 
	is_deleted BOOLEAN NOT NULL, 
	created_at TIMESTAMP WITH TIME ZONE DEFAULT now() NOT NULL, 
	updated_at TIMESTAMP WITH TIME ZONE NOT NULL, 
	server_updated_at TIMESTAMP WITH TIME ZONE DEFAULT now() NOT NULL, 
	CONSTRAINT pk_user_anime_states PRIMARY KEY (id), 
	CONSTRAINT uq_user_anime_states_user_id_anime_id UNIQUE (user_id, anime_id), 
	CONSTRAINT ck_user_anime_states_watch_time_positive CHECK (total_watch_time_seconds >= 0), 
	CONSTRAINT ck_user_anime_states_score_range CHECK (score IS NULL OR (score >= 0 AND score <= 100)), 
	CONSTRAINT fk_user_anime_states_user_id_users FOREIGN KEY(user_id) REFERENCES users (id) ON DELETE CASCADE, 
	CONSTRAINT fk_user_anime_states_anime_id_animes FOREIGN KEY(anime_id) REFERENCES animes (id) ON DELETE CASCADE, 
	CONSTRAINT fk_user_anime_states_last_device_id_user_devices FOREIGN KEY(last_device_id) REFERENCES user_devices (id) ON DELETE SET NULL
)
        """
    )
    op.execute(
        """
CREATE INDEX ix_user_anime_states_user_id_revision ON user_anime_states (user_id, revision)
        """
    )
    op.execute(
        """
CREATE INDEX ix_user_anime_states_anime_id ON user_anime_states (anime_id)
        """
    )
    op.execute(
        """
CREATE INDEX ix_user_anime_states_updated_at ON user_anime_states (updated_at)
        """
    )
    op.execute(
        """
CREATE INDEX ix_user_anime_states_user_id ON user_anime_states (user_id)
        """
    )
    op.execute(
        """
CREATE TABLE user_episode_progress (
	id UUID NOT NULL, 
	user_id UUID NOT NULL, 
	episode_id UUID NOT NULL, 
	anime_id UUID NOT NULL, 
	progress_seconds INTEGER NOT NULL, 
	duration_seconds INTEGER, 
	is_completed BOOLEAN NOT NULL, 
	completed_at TIMESTAMP WITH TIME ZONE, 
	preferred_release_id UUID, 
	preferred_audio_lang VARCHAR(8), 
	preferred_sub_lang VARCHAR(8), 
	revision BIGINT NOT NULL, 
	last_device_id UUID, 
	is_deleted BOOLEAN NOT NULL, 
	created_at TIMESTAMP WITH TIME ZONE DEFAULT now() NOT NULL, 
	updated_at TIMESTAMP WITH TIME ZONE NOT NULL, 
	server_updated_at TIMESTAMP WITH TIME ZONE DEFAULT now() NOT NULL, 
	CONSTRAINT pk_user_episode_progress PRIMARY KEY (id), 
	CONSTRAINT uq_user_episode_progress_user_id_episode_id UNIQUE (user_id, episode_id), 
	CONSTRAINT ck_user_episode_progress_progress_positive CHECK (progress_seconds >= 0), 
	CONSTRAINT fk_user_episode_progress_user_id_users FOREIGN KEY(user_id) REFERENCES users (id) ON DELETE CASCADE, 
	CONSTRAINT fk_user_episode_progress_episode_id_episodes FOREIGN KEY(episode_id) REFERENCES episodes (id) ON DELETE CASCADE, 
	CONSTRAINT fk_user_episode_progress_anime_id_animes FOREIGN KEY(anime_id) REFERENCES animes (id) ON DELETE CASCADE, 
	CONSTRAINT fk_user_episode_progress_preferred_release_id_releases FOREIGN KEY(preferred_release_id) REFERENCES releases (id) ON DELETE SET NULL, 
	CONSTRAINT fk_user_episode_progress_last_device_id_user_devices FOREIGN KEY(last_device_id) REFERENCES user_devices (id) ON DELETE SET NULL
)
        """
    )
    op.execute(
        """
CREATE INDEX ix_user_episode_progress_anime_id ON user_episode_progress (anime_id)
        """
    )
    op.execute(
        """
CREATE INDEX ix_user_episode_progress_updated_at ON user_episode_progress (updated_at)
        """
    )
    op.execute(
        """
CREATE INDEX ix_user_episode_progress_episode_id ON user_episode_progress (episode_id)
        """
    )
    op.execute(
        """
CREATE INDEX ix_user_episode_progress_user_id_updated_at ON user_episode_progress (user_id, updated_at)
        """
    )
    op.execute(
        """
CREATE INDEX ix_user_episode_progress_user_id ON user_episode_progress (user_id)
        """
    )
    op.execute(
        """
CREATE INDEX ix_user_episode_progress_user_id_revision ON user_episode_progress (user_id, revision)
        """
    )
    op.execute(
        """
CREATE TABLE watch_sessions (
	id UUID NOT NULL, 
	user_id UUID NOT NULL, 
	anime_id UUID NOT NULL, 
	episode_id UUID, 
	device_id UUID, 
	client_session_id VARCHAR(64) NOT NULL, 
	started_at TIMESTAMP WITH TIME ZONE NOT NULL, 
	ended_at TIMESTAMP WITH TIME ZONE, 
	watched_seconds INTEGER NOT NULL, 
	from_position_seconds INTEGER NOT NULL, 
	to_position_seconds INTEGER NOT NULL, 
	release_id UUID, 
	created_at TIMESTAMP WITH TIME ZONE DEFAULT now() NOT NULL, 
	updated_at TIMESTAMP WITH TIME ZONE DEFAULT now() NOT NULL, 
	CONSTRAINT pk_watch_sessions PRIMARY KEY (id), 
	CONSTRAINT uq_watch_sessions_user_id_client_session_id UNIQUE (user_id, client_session_id), 
	CONSTRAINT ck_watch_sessions_watched_positive CHECK (watched_seconds >= 0), 
	CONSTRAINT fk_watch_sessions_user_id_users FOREIGN KEY(user_id) REFERENCES users (id) ON DELETE CASCADE, 
	CONSTRAINT fk_watch_sessions_anime_id_animes FOREIGN KEY(anime_id) REFERENCES animes (id) ON DELETE CASCADE, 
	CONSTRAINT fk_watch_sessions_episode_id_episodes FOREIGN KEY(episode_id) REFERENCES episodes (id) ON DELETE SET NULL, 
	CONSTRAINT fk_watch_sessions_device_id_user_devices FOREIGN KEY(device_id) REFERENCES user_devices (id) ON DELETE SET NULL, 
	CONSTRAINT fk_watch_sessions_release_id_releases FOREIGN KEY(release_id) REFERENCES releases (id) ON DELETE SET NULL
)
        """
    )
    op.execute(
        """
CREATE INDEX ix_watch_sessions_episode_id ON watch_sessions (episode_id)
        """
    )
    op.execute(
        """
CREATE INDEX ix_watch_sessions_user_id ON watch_sessions (user_id)
        """
    )
    op.execute(
        """
CREATE INDEX ix_watch_sessions_anime_id_started_at ON watch_sessions (anime_id, started_at)
        """
    )
    op.execute(
        """
CREATE INDEX ix_watch_sessions_user_id_started_at ON watch_sessions (user_id, started_at)
        """
    )


def downgrade() -> None:
    for table in [
        "watch_sessions",
        "user_episode_progress",
        "user_anime_states",
        "releases",
        "refresh_tokens",
        "pending_matches",
        "ingestion_runs",
        "user_sync_cursors",
        "user_preferences",
        "user_devices",
        "takedown_requests",
        "sync_request_logs",
        "revoked_token_families",
        "feed_sources",
        "episodes",
        "anime_seasons",
        "anime_genres",
        "anime_aliases",
        "users",
        "parser_profiles",
        "genres",
        "animes",
    ]:
        op.execute(f'DROP TABLE IF EXISTS "{table}" CASCADE')
    for enum_name in [
        "anime_kind",
        "anime_status",
        "audio_codec",
        "feed_kind",
        "feed_scope",
        "feed_status",
        "language_kind",
        "match_status",
        "release_visibility",
        "resolution",
        "season_name",
        "source_platform",
        "takedown_status",
        "user_role",
        "video_codec",
        "watch_status",
    ]:
        op.execute(f'DROP TYPE IF EXISTS "{enum_name}"')
