import 'package:dio/dio.dart';

import '../remote/failures.dart';

import '../../core/result.dart';
import '../../domain/entities/user.dart';
import '../../domain/repositories/settings_repository.dart';
import '../remote/dto/settings_dto.dart';

class SettingsRepositoryImpl implements SettingsRepository {
  SettingsRepositoryImpl({required this._dio});

  final Dio _dio;

  @override
  Future<Result<Preferences, AppFailure>> getPreferences() async {
    try {
      final response = await _dio.get<Map<String, dynamic>>(
        '/api/settings/preferences',
      );
      return Result.ok(_toEntity(PreferencesDto.fromJson(response.data!)));
    } on DioException catch (e) {
      return Result.err(_toFailure(e));
    }
  }

  @override
  Future<Result<Preferences, AppFailure>> updatePreferences(
    Preferences preferences,
  ) => _patchPreferences({
    'preferred_langs': preferences.preferredLangs,
    'preferred_resolutions': preferences.preferredResolutions,
    'preferred_codecs': preferences.preferredCodecs,
    'max_file_size_mb': preferences.maxFileSizeMb,
    'min_seeders': preferences.minSeeders,
    'data_saver': preferences.dataSaver,
    'prefer_multi_audio': preferences.preferMultiAudio,
  });

  @override
  Future<Result<Preferences, AppFailure>> updatePlaybackPreferences({
    List<String>? preferredLangs,
    List<String>? preferredResolutions,
    bool? dataSaver,
  }) => _patchPreferences({
    if (preferredLangs != null) 'preferred_langs': preferredLangs,
    if (preferredResolutions != null)
      'preferred_resolutions': preferredResolutions,
    if (dataSaver != null) 'data_saver': dataSaver,
  });

  Future<Result<Preferences, AppFailure>> _patchPreferences(
    Map<String, dynamic> changes,
  ) async {
    try {
      final response = await _dio.patch<Map<String, dynamic>>(
        '/api/settings/preferences',
        data: changes,
      );
      return Result.ok(_toEntity(PreferencesDto.fromJson(response.data!)));
    } on DioException catch (e) {
      return Result.err(_toFailure(e));
    }
  }

  @override
  Future<Result<Unit, AppFailure>> resetPreferences() async {
    try {
      await _dio.post<void>('/api/settings/preferences/reset');
      return const Result.ok(Unit.value);
    } on DioException catch (e) {
      return Result.err(_toFailure(e));
    }
  }

  @override
  Future<Result<Preferences, AppFailure>> completeOnboarding({
    required List<String> preferredLangs,
    required List<String> preferredResolutions,
    required bool dataSaver,
  }) async {
    try {
      final response = await _dio.post<Map<String, dynamic>>(
        '/api/onboarding/preferences',
        data: OnboardingRequestDto(
          preferredLangs: preferredLangs,
          preferredResolutions: preferredResolutions,
          dataSaver: dataSaver,
        ).toJson(),
      );
      return Result.ok(_toEntity(PreferencesDto.fromJson(response.data!)));
    } on DioException catch (e) {
      return Result.err(_toFailure(e));
    }
  }

  @override
  Future<Result<FeedPreviewResult, AppFailure>> previewFeed(
    String url, {
    int limit = 10,
  }) async {
    try {
      final response = await _dio.post<Map<String, dynamic>>(
        '/api/settings/feeds/preview',
        data: FeedPreviewRequestDto(url: url, limit: limit).toJson(),
      );
      final dto = FeedPreviewResponseDto.fromJson(response.data!);
      return Result.ok(
        FeedPreviewResult(
          rows: dto.rows
              .map(
                (r) => FeedPreviewRow(
                  rawTitle: r.rawTitle,
                  workTitle: r.workTitle,
                  season: r.season,
                  episode: r.episode,
                  language: r.language,
                  resolution: r.resolution,
                  codec: r.codec,
                  recognized: r.recognized,
                  note: r.note,
                ),
              )
              .toList(),
          itemsSeen: dto.itemsSeen,
          worksDetected: dto.worksDetected,
          needsReview: dto.needsReview,
          summary: dto.summary,
        ),
      );
    } on DioException catch (e) {
      return Result.err(_toFailure(e));
    }
  }

  Preferences _toEntity(PreferencesDto dto) => Preferences(
    preferredLangs: dto.preferredLangs,
    preferredResolutions: dto.preferredResolutions,
    preferredCodecs: dto.preferredCodecs,
    maxFileSizeMb: dto.maxFileSizeMb,
    minSeeders: dto.minSeeders,
    dataSaver: dto.dataSaver,
    preferMultiAudio: dto.preferMultiAudio,
    onboardingCompleted: dto.onboardingCompleted,
  );

  AppFailure _toFailure(DioException e) {
    return failureFromDio(e);
  }
}
