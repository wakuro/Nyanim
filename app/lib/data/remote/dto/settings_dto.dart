import 'package:freezed_annotation/freezed_annotation.dart';

part 'settings_dto.freezed.dart';
part 'settings_dto.g.dart';

@freezed
abstract class OnboardingRequestDto with _$OnboardingRequestDto {
  const factory OnboardingRequestDto({
    @JsonKey(name: 'preferred_langs')
    @Default(['vostfr', 'vf'])
    List<String> preferredLangs,
    @JsonKey(name: 'preferred_resolutions')
    @Default(['1080p', '720p'])
    List<String> preferredResolutions,
    @JsonKey(name: 'data_saver') @Default(false) bool dataSaver,
  }) = _OnboardingRequestDto;

  factory OnboardingRequestDto.fromJson(Map<String, dynamic> json) =>
      _$OnboardingRequestDtoFromJson(json);
}

@freezed
abstract class PreferencesDto with _$PreferencesDto {
  const factory PreferencesDto({
    @JsonKey(name: 'preferred_langs') @Default([]) List<String> preferredLangs,
    @JsonKey(name: 'preferred_resolutions')
    @Default([])
    List<String> preferredResolutions,
    @JsonKey(name: 'preferred_codecs')
    @Default([])
    List<String> preferredCodecs,
    @JsonKey(name: 'max_file_size_mb') int? maxFileSizeMb,
    @JsonKey(name: 'min_seeders') @Default(0) int minSeeders,
    @JsonKey(name: 'data_saver') @Default(false) bool dataSaver,
    @JsonKey(name: 'prefer_multi_audio') @Default(false) bool preferMultiAudio,
    @JsonKey(name: 'onboarding_completed')
    @Default(false)
    bool onboardingCompleted,
  }) = _PreferencesDto;

  factory PreferencesDto.fromJson(Map<String, dynamic> json) =>
      _$PreferencesDtoFromJson(json);
}

@freezed
abstract class FeedPreviewRequestDto with _$FeedPreviewRequestDto {
  const factory FeedPreviewRequestDto({
    required String url,
    @Default(10) int limit,
  }) = _FeedPreviewRequestDto;

  factory FeedPreviewRequestDto.fromJson(Map<String, dynamic> json) =>
      _$FeedPreviewRequestDtoFromJson(json);
}

@freezed
abstract class FeedPreviewRowDto with _$FeedPreviewRowDto {
  const factory FeedPreviewRowDto({
    @JsonKey(name: 'raw_title') required String rawTitle,
    @JsonKey(name: 'work_title') required String workTitle,
    required int season,
    required int episode,
    required String language,
    required String resolution,
    required String codec,
    required bool recognized,
    @Default('') String note,
  }) = _FeedPreviewRowDto;

  factory FeedPreviewRowDto.fromJson(Map<String, dynamic> json) =>
      _$FeedPreviewRowDtoFromJson(json);
}

@freezed
abstract class FeedPreviewResponseDto with _$FeedPreviewResponseDto {
  const factory FeedPreviewResponseDto({
    @Default([]) List<FeedPreviewRowDto> rows,
    @JsonKey(name: 'items_seen') @Default(0) int itemsSeen,
    @JsonKey(name: 'works_detected') @Default(0) int worksDetected,
    @JsonKey(name: 'needs_review') @Default(0) int needsReview,
    @Default('') String summary,
  }) = _FeedPreviewResponseDto;

  factory FeedPreviewResponseDto.fromJson(Map<String, dynamic> json) =>
      _$FeedPreviewResponseDtoFromJson(json);
}
