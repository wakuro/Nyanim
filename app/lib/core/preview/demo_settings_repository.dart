import '../../domain/entities/user.dart';
import '../../domain/repositories/settings_repository.dart';
import '../result.dart';

/// Les préférences du compte fictif ne sortent pas de la session de démo.
class DemoSettingsRepository implements SettingsRepository {
  DemoSettingsRepository({required this.preview});

  final Future<Result<FeedPreviewResult, AppFailure>> Function(
    String url, {
    int limit,
  })
  preview;

  static const _defaults = Preferences(
    preferredLangs: ['vostfr', 'vf'],
    preferredResolutions: ['1080p', '720p'],
    preferredCodecs: ['h264', 'h265', 'av1'],
    minSeeders: 5,
    preferMultiAudio: true,
    onboardingCompleted: true,
  );
  Preferences _prefs = _defaults;

  @override
  Future<Result<Preferences, AppFailure>> getPreferences() async =>
      Result.ok(_prefs);

  @override
  Future<Result<Preferences, AppFailure>> updatePreferences(
    Preferences preferences,
  ) async {
    _prefs = preferences;
    return Result.ok(_prefs);
  }

  @override
  Future<Result<Preferences, AppFailure>> updatePlaybackPreferences({
    List<String>? preferredLangs,
    List<String>? preferredResolutions,
    bool? dataSaver,
  }) => updatePreferences(
    Preferences(
      preferredLangs: preferredLangs ?? _prefs.preferredLangs,
      preferredResolutions: preferredResolutions ?? _prefs.preferredResolutions,
      dataSaver: dataSaver ?? _prefs.dataSaver,
      preferredCodecs: _prefs.preferredCodecs,
      maxFileSizeMb: _prefs.maxFileSizeMb,
      minSeeders: _prefs.minSeeders,
      preferMultiAudio: _prefs.preferMultiAudio,
      onboardingCompleted: _prefs.onboardingCompleted,
    ),
  );

  @override
  Future<Result<Preferences, AppFailure>> completeOnboarding({
    required List<String> preferredLangs,
    required List<String> preferredResolutions,
    required bool dataSaver,
  }) => updatePlaybackPreferences(
    preferredLangs: preferredLangs,
    preferredResolutions: preferredResolutions,
    dataSaver: dataSaver,
  );

  @override
  Future<Result<Unit, AppFailure>> resetPreferences() async {
    _prefs = _defaults;
    return const Result.ok(Unit.value);
  }

  @override
  Future<Result<FeedPreviewResult, AppFailure>> previewFeed(
    String url, {
    int limit = 10,
  }) => preview(url, limit: limit);
}
