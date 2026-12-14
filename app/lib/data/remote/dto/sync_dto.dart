import 'package:freezed_annotation/freezed_annotation.dart';

part 'sync_dto.freezed.dart';
part 'sync_dto.g.dart';

@freezed
abstract class AnimeStateInDto with _$AnimeStateInDto {
  const factory AnimeStateInDto({
    @JsonKey(name: 'anime_id') required String animeId,
    required String status,
    @JsonKey(name: 'total_watch_time_seconds')
    @Default(0)
    int totalWatchTimeSeconds,
    @JsonKey(name: 'episodes_watched') @Default(0) int episodesWatched,
    int? score,
    @JsonKey(name: 'is_favorite') @Default(false) bool isFavorite,
    String? notes,
    @JsonKey(name: 'started_at') DateTime? startedAt,
    @JsonKey(name: 'completed_at') DateTime? completedAt,
    @JsonKey(name: 'is_deleted') @Default(false) bool isDeleted,
    @JsonKey(name: 'updated_at') required DateTime updatedAt,
  }) = _AnimeStateInDto;

  factory AnimeStateInDto.fromJson(Map<String, dynamic> json) =>
      _$AnimeStateInDtoFromJson(json);
}

@freezed
abstract class AnimeStateOutDto with _$AnimeStateOutDto {
  const factory AnimeStateOutDto({
    @JsonKey(name: 'anime_id') required String animeId,
    required String status,
    @JsonKey(name: 'total_watch_time_seconds')
    required int totalWatchTimeSeconds,
    @JsonKey(name: 'episodes_watched') required int episodesWatched,
    int? score,
    @JsonKey(name: 'is_favorite') required bool isFavorite,
    String? notes,
    @JsonKey(name: 'started_at') DateTime? startedAt,
    @JsonKey(name: 'completed_at') DateTime? completedAt,
    @JsonKey(name: 'is_deleted') required bool isDeleted,
    @JsonKey(name: 'updated_at') required DateTime updatedAt,
    required int revision,
  }) = _AnimeStateOutDto;

  factory AnimeStateOutDto.fromJson(Map<String, dynamic> json) =>
      _$AnimeStateOutDtoFromJson(json);
}

@freezed
abstract class EpisodeProgressInDto with _$EpisodeProgressInDto {
  const factory EpisodeProgressInDto({
    @JsonKey(name: 'episode_id') required String episodeId,
    @JsonKey(name: 'anime_id') required String animeId,
    @JsonKey(name: 'progress_seconds') @Default(0) int progressSeconds,
    @JsonKey(name: 'duration_seconds') int? durationSeconds,
    @JsonKey(name: 'is_completed') @Default(false) bool isCompleted,
    @JsonKey(name: 'completed_at') DateTime? completedAt,
    @JsonKey(name: 'preferred_release_id') String? preferredReleaseId,
    @JsonKey(name: 'preferred_audio_lang') String? preferredAudioLang,
    @JsonKey(name: 'preferred_sub_lang') String? preferredSubLang,
    @JsonKey(name: 'is_deleted') @Default(false) bool isDeleted,
    @JsonKey(name: 'updated_at') required DateTime updatedAt,
  }) = _EpisodeProgressInDto;

  factory EpisodeProgressInDto.fromJson(Map<String, dynamic> json) =>
      _$EpisodeProgressInDtoFromJson(json);
}

@freezed
abstract class EpisodeProgressOutDto with _$EpisodeProgressOutDto {
  const factory EpisodeProgressOutDto({
    @JsonKey(name: 'episode_id') required String episodeId,
    @JsonKey(name: 'anime_id') required String animeId,
    @JsonKey(name: 'progress_seconds') required int progressSeconds,
    @JsonKey(name: 'duration_seconds') int? durationSeconds,
    @JsonKey(name: 'is_completed') required bool isCompleted,
    @JsonKey(name: 'completed_at') DateTime? completedAt,
    @JsonKey(name: 'preferred_release_id') String? preferredReleaseId,
    @JsonKey(name: 'preferred_audio_lang') String? preferredAudioLang,
    @JsonKey(name: 'preferred_sub_lang') String? preferredSubLang,
    @JsonKey(name: 'is_deleted') required bool isDeleted,
    @JsonKey(name: 'updated_at') required DateTime updatedAt,
    required int revision,
  }) = _EpisodeProgressOutDto;

  factory EpisodeProgressOutDto.fromJson(Map<String, dynamic> json) =>
      _$EpisodeProgressOutDtoFromJson(json);
}

@freezed
abstract class WatchSessionInDto with _$WatchSessionInDto {
  const factory WatchSessionInDto({
    @JsonKey(name: 'client_session_id') required String clientSessionId,
    @JsonKey(name: 'anime_id') required String animeId,
    @JsonKey(name: 'episode_id') String? episodeId,
    @JsonKey(name: 'started_at') required DateTime startedAt,
    @JsonKey(name: 'ended_at') DateTime? endedAt,
    @JsonKey(name: 'watched_seconds') required int watchedSeconds,
    @JsonKey(name: 'from_position_seconds') @Default(0) int fromPositionSeconds,
    @JsonKey(name: 'to_position_seconds') @Default(0) int toPositionSeconds,
    @JsonKey(name: 'release_id') String? releaseId,
  }) = _WatchSessionInDto;

  factory WatchSessionInDto.fromJson(Map<String, dynamic> json) =>
      _$WatchSessionInDtoFromJson(json);
}

@freezed
abstract class SyncStateRequestDto with _$SyncStateRequestDto {
  const factory SyncStateRequestDto({
    @JsonKey(name: 'device_id') required String deviceId,
    @JsonKey(name: 'client_request_id') String? clientRequestId,
    @JsonKey(name: 'last_sync_token') int? lastSyncToken,
    @JsonKey(name: 'client_time') DateTime? clientTime,
    @JsonKey(name: 'anime_states')
    @Default([])
    List<AnimeStateInDto> animeStates,
    @JsonKey(name: 'episode_progress')
    @Default([])
    List<EpisodeProgressInDto> episodeProgress,
    @JsonKey(name: 'watch_sessions')
    @Default([])
    List<WatchSessionInDto> watchSessions,
  }) = _SyncStateRequestDto;

  factory SyncStateRequestDto.fromJson(Map<String, dynamic> json) =>
      _$SyncStateRequestDtoFromJson(json);
}

@freezed
abstract class SyncAppliedDto with _$SyncAppliedDto {
  const factory SyncAppliedDto({
    @JsonKey(name: 'anime_states') @Default([]) List<String> animeStates,
    @JsonKey(name: 'episode_progress')
    @Default([])
    List<String> episodeProgress,
    @JsonKey(name: 'watch_sessions_accepted')
    @Default(0)
    int watchSessionsAccepted,
    @JsonKey(name: 'watch_sessions_duplicate')
    @Default(0)
    int watchSessionsDuplicate,
  }) = _SyncAppliedDto;

  factory SyncAppliedDto.fromJson(Map<String, dynamic> json) =>
      _$SyncAppliedDtoFromJson(json);
}

@freezed
abstract class SyncConflictDto with _$SyncConflictDto {
  const factory SyncConflictDto({
    required String entity,
    required String key,
    required String reason,
    @JsonKey(name: 'server_value') required Map<String, dynamic> serverValue,
  }) = _SyncConflictDto;

  factory SyncConflictDto.fromJson(Map<String, dynamic> json) =>
      _$SyncConflictDtoFromJson(json);
}

@freezed
abstract class SyncServerChangesDto with _$SyncServerChangesDto {
  const factory SyncServerChangesDto({
    @Default([]) List<Map<String, dynamic>> plugins,
    @JsonKey(name: 'anime_states')
    @Default([])
    List<AnimeStateOutDto> animeStates,
    @JsonKey(name: 'episode_progress')
    @Default([])
    List<EpisodeProgressOutDto> episodeProgress,
  }) = _SyncServerChangesDto;

  factory SyncServerChangesDto.fromJson(Map<String, dynamic> json) =>
      _$SyncServerChangesDtoFromJson(json);
}

@freezed
abstract class SyncStateResponseDto with _$SyncStateResponseDto {
  const factory SyncStateResponseDto({
    @JsonKey(name: 'server_time') required DateTime serverTime,
    @JsonKey(name: 'next_sync_token') required int nextSyncToken,
    required SyncAppliedDto applied,
    @Default([]) List<SyncConflictDto> conflicts,
    @JsonKey(name: 'server_changes')
    required SyncServerChangesDto serverChanges,
    @JsonKey(name: 'has_more') @Default(false) bool hasMore,
    @JsonKey(name: 'clock_skew_detected')
    @Default(false)
    bool clockSkewDetected,
    @Default(false) bool replayed,
  }) = _SyncStateResponseDto;

  factory SyncStateResponseDto.fromJson(Map<String, dynamic> json) =>
      _$SyncStateResponseDtoFromJson(json);
}

@freezed
abstract class SyncDeltaResponseDto with _$SyncDeltaResponseDto {
  const factory SyncDeltaResponseDto({
    @JsonKey(name: 'server_time') required DateTime serverTime,
    @JsonKey(name: 'next_sync_token') required int nextSyncToken,
    required SyncServerChangesDto changes,
    @JsonKey(name: 'has_more') @Default(false) bool hasMore,
  }) = _SyncDeltaResponseDto;

  factory SyncDeltaResponseDto.fromJson(Map<String, dynamic> json) =>
      _$SyncDeltaResponseDtoFromJson(json);
}
