import 'package:freezed_annotation/freezed_annotation.dart';

part 'catalog_dto.freezed.dart';
part 'catalog_dto.g.dart';

@freezed
abstract class AnimeCardDto with _$AnimeCardDto {
  const factory AnimeCardDto({
    required String id,
    @JsonKey(name: 'tmdb_id') int? tmdbId,
    @JsonKey(name: 'canonical_title') required String canonicalTitle,
    @JsonKey(name: 'title_romaji') String? titleRomaji,
    @JsonKey(name: 'title_fr') String? titleFr,
    @JsonKey(name: 'cover_image_url') String? coverImageUrl,
    @JsonKey(name: 'banner_image_url') String? bannerImageUrl,
    @JsonKey(name: 'logo_image_url') String? logoImageUrl,
    @JsonKey(name: 'color_hex') String? colorHex,
    required String kind,
    required String status,
    @JsonKey(name: 'season_year') int? seasonYear,
    @JsonKey(name: 'average_score') double? averageScore,
    @JsonKey(name: 'banner_uhd') bool? bannerUhd,
    @JsonKey(name: 'duration_minutes') int? durationMinutes,
    @JsonKey(name: 'number_of_episodes') int? numberOfEpisodes,
    String? synopsis,
    @Default([]) List<GenreDto> genres,
  }) = _AnimeCardDto;

  factory AnimeCardDto.fromJson(Map<String, dynamic> json) =>
      _$AnimeCardDtoFromJson(json);
}

@freezed
abstract class GenreDto with _$GenreDto {
  const factory GenreDto({
    required String slug,
    @JsonKey(name: 'name_fr') required String nameFr,
  }) = _GenreDto;

  factory GenreDto.fromJson(Map<String, dynamic> json) =>
      _$GenreDtoFromJson(json);
}

@freezed
abstract class VoiceActorDto with _$VoiceActorDto {
  const factory VoiceActorDto({
    @Default('') String name,
    @JsonKey(name: 'image_url') String? imageUrl,
    String? language,
  }) = _VoiceActorDto;

  factory VoiceActorDto.fromJson(Map<String, dynamic> json) =>
      _$VoiceActorDtoFromJson(json);
}

/// Un membre du casting.
///
/// Aucun champ n'est requis, et c'est délibéré. Ce bloc a été écrit pour la
/// forme AniList, qui donnait un identifiant à chaque personnage ; TMDB n'en
/// donne pas, et le serveur a cessé d'en envoyer. Un `required String id` a
/// donc suffi à faire échouer la désérialisation de **toute** la fiche —
/// épisodes compris — pour un bloc que l'application n'affiche même pas
/// aujourd'hui. Une donnée d'agrément ne doit jamais pouvoir emporter la
/// page avec elle.
@freezed
abstract class CharacterDto with _$CharacterDto {
  const factory CharacterDto({
    @Default('') String name,
    @JsonKey(name: 'image_url') String? imageUrl,
    String? role,
    @JsonKey(name: 'voice_actors')
    @Default(<VoiceActorDto>[])
    List<VoiceActorDto> voiceActors,
  }) = _CharacterDto;

  factory CharacterDto.fromJson(Map<String, dynamic> json) =>
      _$CharacterDtoFromJson(json);
}

@freezed
abstract class SeasonDto with _$SeasonDto {
  const factory SeasonDto({
    @JsonKey(name: 'season_number') required int seasonNumber,
    String? title,
    @JsonKey(name: 'episode_count') int? episodeCount,
  }) = _SeasonDto;

  factory SeasonDto.fromJson(Map<String, dynamic> json) =>
      _$SeasonDtoFromJson(json);
}

@freezed
abstract class SourceDto with _$SourceDto {
  const factory SourceDto({
    required String id,
    @JsonKey(name: 'info_hash') required String infoHash,
    @JsonKey(name: 'magnet_uri') required String magnetUri,
    required String resolution,
    @JsonKey(name: 'video_codec') required String videoCodec,
    @JsonKey(name: 'audio_codec') required String audioCodec,
    @JsonKey(name: 'language_kind') required String languageKind,
    @JsonKey(name: 'audio_langs') @Default([]) List<String> audioLangs,
    @JsonKey(name: 'sub_langs') @Default([]) List<String> subLangs,
    @JsonKey(name: 'source_platform') required String sourcePlatform,
    @JsonKey(name: 'size_bytes') required int sizeBytes,
    required int seeders,
    required int leechers,
    @Default([]) List<String> flags,
    @JsonKey(name: 'release_group') String? releaseGroup,
    @JsonKey(name: 'published_at') DateTime? publishedAt,
    @Default(0.0) double score,
    @JsonKey(name: 'is_default') @Default(false) bool isDefault,
    @JsonKey(name: 'swarm_health') @Default('poor') String swarmHealth,
    @Default('') String reason,
    @JsonKey(name: 'supports_inline_language_switch')
    @Default(false)
    bool supportsInlineLanguageSwitch,
  }) = _SourceDto;

  factory SourceDto.fromJson(Map<String, dynamic> json) =>
      _$SourceDtoFromJson(json);
}

@freezed
abstract class EpisodeDto with _$EpisodeDto {
  const factory EpisodeDto({
    required String id,
    @JsonKey(name: 'season_number') required int seasonNumber,
    @JsonKey(name: 'episode_number') required int episodeNumber,
    @JsonKey(name: 'absolute_number') int? absoluteNumber,
    String? title,
    @JsonKey(name: 'title_fr') String? titleFr,
    @JsonKey(name: 'thumbnail_url') String? thumbnailUrl,
    @JsonKey(name: 'duration_seconds') int? durationSeconds,
    @JsonKey(name: 'air_date') DateTime? airDate,
    @JsonKey(name: 'published_at') DateTime? publishedAt,
    @JsonKey(name: 'source_count') @Default(0) int sourceCount,
    @JsonKey(name: 'default_source') SourceDto? defaultSource,
    @JsonKey(name: 'progress_seconds') int? progressSeconds,
    @JsonKey(name: 'is_completed') @Default(false) bool isCompleted,
    String? synopsis,
    String? overview,
    @JsonKey(name: 'overview_fr') String? overviewFr,
    @JsonKey(name: 'still_image_url') String? stillImageUrl,
    @JsonKey(name: 'tmdb_vote_average') double? tmdbVoteAverage,
    @JsonKey(name: 'tmdb_vote_count') int? tmdbVoteCount,
  }) = _EpisodeDto;

  factory EpisodeDto.fromJson(Map<String, dynamic> json) =>
      _$EpisodeDtoFromJson(json);
}

@freezed
abstract class AnimeDetailDto with _$AnimeDetailDto {
  const factory AnimeDetailDto({
    required String id,
    @JsonKey(name: 'canonical_title') required String canonicalTitle,
    @JsonKey(name: 'title_romaji') String? titleRomaji,
    @JsonKey(name: 'title_english') String? titleEnglish,
    @JsonKey(name: 'title_native') String? titleNative,
    @JsonKey(name: 'title_fr') String? titleFr,
    String? synopsis,
    @JsonKey(name: 'cover_image_url') String? coverImageUrl,
    @JsonKey(name: 'banner_image_url') String? bannerImageUrl,
    @JsonKey(name: 'logo_image_url') String? logoImageUrl,
    @JsonKey(name: 'color_hex') String? colorHex,
    required String kind,
    required String status,
    @JsonKey(name: 'season_year') int? seasonYear,
    @JsonKey(name: 'season_name') String? seasonName,
    @JsonKey(name: 'average_score') double? averageScore,
    @JsonKey(name: 'external_popularity') int? externalPopularity,
    @JsonKey(name: 'vote_count') int? voteCount,
    String? tagline,
    String? homepage,
    @JsonKey(name: 'in_production') bool? inProduction,
    @JsonKey(name: 'original_language') String? originalLanguage,
    @JsonKey(name: 'origin_country') @Default([]) List<String> originCountry,
    @Default([]) List<String> languages,
    @JsonKey(name: 'number_of_episodes') int? numberOfEpisodes,
    @JsonKey(name: 'number_of_seasons') int? numberOfSeasons,
    @JsonKey(name: 'episode_run_time') @Default([]) List<int> episodeRunTime,
    @JsonKey(name: 'tmdb_type') String? tmdbType,
    @JsonKey(name: 'media_type') String? mediaType,
    @JsonKey(name: 'last_air_date') DateTime? lastAirDate,
    @JsonKey(name: 'next_airing_at') DateTime? nextAiringAt,
    @Default([]) List<String> networks,
    @JsonKey(name: 'created_by') @Default([]) List<String> createdBy,
    @JsonKey(name: 'tmdb_id') int? tmdbId,
    @Default([]) List<String> studios,
    @Default([]) List<GenreDto> genres,
    @Default([]) List<CharacterDto> characters,
    @Default([]) List<SeasonDto> seasons,
    @Default([]) List<EpisodeDto> episodes,
    @JsonKey(name: 'available_languages')
    @Default([])
    List<String> availableLanguages,
    @JsonKey(name: 'available_resolutions')
    @Default([])
    List<String> availableResolutions,
  }) = _AnimeDetailDto;

  factory AnimeDetailDto.fromJson(Map<String, dynamic> json) =>
      _$AnimeDetailDtoFromJson(json);
}

@freezed
/// Réponse de `GET`/`PUT /api/me/taste` — des vignettes, pas des
/// identifiants : l'écran de modification les affiche toutes, et rien ne
/// garantit qu'elles soient encore en cache local.
@freezed
abstract class TasteSelectionDto with _$TasteSelectionDto {
  const factory TasteSelectionDto({
    @Default(<AnimeCardDto>[]) List<AnimeCardDto> loved,
    @Default(<AnimeCardDto>[]) List<AnimeCardDto> disliked,
  }) = _TasteSelectionDto;

  factory TasteSelectionDto.fromJson(Map<String, dynamic> json) =>
      _$TasteSelectionDtoFromJson(json);
}

/// Une case du planning renvoyée par `GET /api/simulcast`.
///
/// Seule l'œuvre est exigée : une entrée sans heure exploitable vaut mieux
/// qu'un planning qui refuse de se désérialiser.
@freezed
abstract class SimulcastEntryDto with _$SimulcastEntryDto {
  const factory SimulcastEntryDto({
    required AnimeCardDto anime,
    @JsonKey(name: 'airs_at') DateTime? airsAt,
    @JsonKey(name: 'episode_number') int? episodeNumber,
    @JsonKey(name: 'time_is_estimated') @Default(false) bool timeIsEstimated,
  }) = _SimulcastEntryDto;

  factory SimulcastEntryDto.fromJson(Map<String, dynamic> json) =>
      _$SimulcastEntryDtoFromJson(json);
}

/// Une œuvre proposée à la saisie du goût, catalogue ou TMDB.
///
/// `anime_id` est nul tant que l'œuvre n'est pas chez nous : il faut alors
/// passer par `POST /api/me/taste/pick` pour l'importer avant de pouvoir la
/// citer. Aucun champ hormis l'identifiant TMDB n'est exigé — une affiche
/// absente ne doit pas faire disparaître une suggestion.
@freezed
abstract class TasteSuggestionDto with _$TasteSuggestionDto {
  const factory TasteSuggestionDto({
    @JsonKey(name: 'tmdb_id') @Default(0) int tmdbId,
    @Default('') String title,
    int? year,
    @JsonKey(name: 'cover_image_url') String? coverImageUrl,
    @JsonKey(name: 'anime_id') String? animeId,
  }) = _TasteSuggestionDto;

  factory TasteSuggestionDto.fromJson(Map<String, dynamic> json) =>
      _$TasteSuggestionDtoFromJson(json);
}

/// Un résultat de `GET /api/search` : catalogué ou seulement connu de TMDB.
///
/// `animeId` porte toute la différence. Renseigné, la fiche s'ouvre. Nul,
/// l'œuvre existe chez TMDB mais pas chez nous : il faut d'abord l'importer.
@freezed
abstract class SearchHitDto with _$SearchHitDto {
  const factory SearchHitDto({
    @JsonKey(name: 'anime_id') String? animeId,
    @JsonKey(name: 'tmdb_id') int? tmdbId,
    @JsonKey(name: 'media_type') @Default('tv') String mediaType,
    @Default('') String title,
    @JsonKey(name: 'matched_title') String? matchedTitle,
    @JsonKey(name: 'title_romaji') String? titleRomaji,
    int? year,
    @JsonKey(name: 'cover_image_url') String? coverImageUrl,
    @JsonKey(name: 'banner_image_url') String? bannerImageUrl,
    @JsonKey(name: 'logo_image_url') String? logoImageUrl,
    @JsonKey(name: 'color_hex') String? colorHex,
    @Default('tv') String kind,
    String? status,
    @JsonKey(name: 'average_score') double? averageScore,
  }) = _SearchHitDto;

  factory SearchHitDto.fromJson(Map<String, dynamic> json) =>
      _$SearchHitDtoFromJson(json);
}

/// Réponse de `GET /api/episodes/{id}/stream`.
///
/// Aucun champ n'est requis hormis l'URL : c'est elle seule qui compte pour
/// lancer la lecture, et un accessoire manquant ne doit pas faire échouer la
/// désérialisation — la leçon de `CharacterDto`.
@freezed
abstract class EpisodeStreamDto with _$EpisodeStreamDto {
  const factory EpisodeStreamDto({
    required String url,
    @JsonKey(name: 'info_hash') @Default('') String infoHash,
    @JsonKey(name: 'file_name') String? fileName,
    @JsonKey(name: 'size_bytes') int? sizeBytes,
    @JsonKey(name: 'expires_at') int? expiresAt,
  }) = _EpisodeStreamDto;

  factory EpisodeStreamDto.fromJson(Map<String, dynamic> json) =>
      _$EpisodeStreamDtoFromJson(json);
}

@freezed
abstract class EpisodeSourcesResponseDto with _$EpisodeSourcesResponseDto {
  const factory EpisodeSourcesResponseDto({
    @JsonKey(name: 'episode_id') required String episodeId,
    @JsonKey(name: 'season_number') int? seasonNumber,
    @JsonKey(name: 'episode_number') int? episodeNumber,
    @JsonKey(name: 'absolute_number') int? absoluteNumber,
    @JsonKey(name: 'default_source') SourceDto? defaultSource,
    @JsonKey(name: 'sources_by_resolution')
    @Default({})
    Map<String, List<SourceDto>> sourcesByResolution,
    @JsonKey(name: 'inline_audio_tracks')
    @Default([])
    List<String> inlineAudioTracks,
    @JsonKey(name: 'languages_requiring_switch')
    @Default([])
    List<String> languagesRequiringSwitch,
    @JsonKey(name: 'total_sources') @Default(0) int totalSources,
  }) = _EpisodeSourcesResponseDto;

  factory EpisodeSourcesResponseDto.fromJson(Map<String, dynamic> json) =>
      _$EpisodeSourcesResponseDtoFromJson(json);
}

/// Une illustration proposée au choix.
///
/// Deux URLs et non une : la miniature sert à choisir, l'originale à être
/// retenue. Un sélecteur qui téléchargerait quarante affiches en pleine
/// résolution pour en faire retenir une serait plus lent que le service
/// qu'il rend.
@freezed
abstract class AnimeImageDto with _$AnimeImageDto {
  const factory AnimeImageDto({
    required String kind,
    required String path,
    @JsonKey(name: 'thumb_url') required String thumbUrl,
    @JsonKey(name: 'full_url') required String fullUrl,
    String? lang,
    int? width,
    int? height,
    @JsonKey(name: 'vote_average') double? voteAverage,
    @JsonKey(name: 'vote_count') int? voteCount,
    @Default(false) bool selected,
  }) = _AnimeImageDto;

  factory AnimeImageDto.fromJson(Map<String, dynamic> json) =>
      _$AnimeImageDtoFromJson(json);
}

@freezed
abstract class AnimeImagesDto with _$AnimeImagesDto {
  const factory AnimeImagesDto({
    @JsonKey(name: 'anime_id') required String animeId,
    @Default(<AnimeImageDto>[]) List<AnimeImageDto> images,
    @JsonKey(name: 'cover_image_url') String? coverImageUrl,
    @JsonKey(name: 'banner_image_url') String? bannerImageUrl,
    @JsonKey(name: 'logo_image_url') String? logoImageUrl,
    @JsonKey(name: 'default_cover_image_url') String? defaultCoverImageUrl,
    @JsonKey(name: 'default_banner_image_url') String? defaultBannerImageUrl,
    @JsonKey(name: 'default_logo_image_url') String? defaultLogoImageUrl,
  }) = _AnimeImagesDto;

  factory AnimeImagesDto.fromJson(Map<String, dynamic> json) =>
      _$AnimeImagesDtoFromJson(json);
}

@freezed
abstract class AnimeOverrideDto with _$AnimeOverrideDto {
  const factory AnimeOverrideDto({
    @JsonKey(name: 'anime_id') required String animeId,
    String? title,
    String? synopsis,
    String? tagline,
    String? kind,
    String? status,
    @JsonKey(name: 'season_year') int? seasonYear,
    @JsonKey(name: 'season_name') String? seasonName,
    @JsonKey(name: 'start_date') DateTime? startDate,
    @JsonKey(name: 'end_date') DateTime? endDate,
    @JsonKey(name: 'number_of_episodes') int? numberOfEpisodes,
    @JsonKey(name: 'episode_run_time') int? episodeRunTime,
    @JsonKey(name: 'average_score') double? averageScore,
    List<String>? studios,
    List<String>? genres,
    @JsonKey(name: 'color_hex') String? colorHex,
    @JsonKey(name: 'cover_image_url') String? coverImageUrl,
    @JsonKey(name: 'banner_image_url') String? bannerImageUrl,
    @JsonKey(name: 'logo_image_url') String? logoImageUrl,
  }) = _AnimeOverrideDto;

  factory AnimeOverrideDto.fromJson(Map<String, dynamic> json) =>
      _$AnimeOverrideDtoFromJson(json);
}

@freezed
abstract class EpisodeImagesDto with _$EpisodeImagesDto {
  const factory EpisodeImagesDto({
    @JsonKey(name: 'episode_id') required String episodeId,
    @Default(<AnimeImageDto>[]) List<AnimeImageDto> images,
    @JsonKey(name: 'still_image_url') String? stillImageUrl,
    @JsonKey(name: 'default_still_image_url') String? defaultStillImageUrl,
  }) = _EpisodeImagesDto;

  factory EpisodeImagesDto.fromJson(Map<String, dynamic> json) =>
      _$EpisodeImagesDtoFromJson(json);
}

@freezed
abstract class EpisodeOverrideDto with _$EpisodeOverrideDto {
  const factory EpisodeOverrideDto({
    @JsonKey(name: 'episode_id') required String episodeId,
    String? title,
    String? synopsis,
    @JsonKey(name: 'air_date') DateTime? airDate,
    @JsonKey(name: 'duration_minutes') int? durationMinutes,
    @JsonKey(name: 'still_image_url') String? stillImageUrl,
  }) = _EpisodeOverrideDto;

  factory EpisodeOverrideDto.fromJson(Map<String, dynamic> json) =>
      _$EpisodeOverrideDtoFromJson(json);
}

@freezed
abstract class AnimeWatchedDto with _$AnimeWatchedDto {
  const factory AnimeWatchedDto({
    @JsonKey(name: 'episodes_changed') required int episodesChanged,
    @JsonKey(name: 'episodes_total') required int episodesTotal,
  }) = _AnimeWatchedDto;

  factory AnimeWatchedDto.fromJson(Map<String, dynamic> json) =>
      _$AnimeWatchedDtoFromJson(json);
}
