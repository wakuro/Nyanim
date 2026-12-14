import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../core/result.dart';
import '../../domain/entities/user.dart';
import '../../domain/repositories/settings_repository.dart';
import '../remote/dto/settings_dto.dart';

/// Un seul document local par profil : une mise à jour partielle ne touche
/// ni les autres réglages de l'appareil ni les autres profils.
class LocalSettingsRepository implements SettingsRepository {
  LocalSettingsRepository(String profileKey) : _key = 'playback.$profileKey';

  final String _key;

  static PreferencesDto _dto(Preferences prefs) => PreferencesDto(
    preferredLangs: prefs.preferredLangs,
    preferredResolutions: prefs.preferredResolutions,
    preferredCodecs: prefs.preferredCodecs,
    maxFileSizeMb: prefs.maxFileSizeMb,
    minSeeders: prefs.minSeeders,
    dataSaver: prefs.dataSaver,
    preferMultiAudio: prefs.preferMultiAudio,
    onboardingCompleted: prefs.onboardingCompleted,
  );

  Future<Result<Preferences, AppFailure>> _access({
    PreferencesDto Function(PreferencesDto)? change,
    bool reset = false,
  }) async {
    try {
      final store = await SharedPreferences.getInstance();
      var prefs = _dto(const Preferences());
      try {
        final raw = store.getString(_key);
        if (raw != null) {
          final json = jsonDecode(raw) as Map<String, dynamic>;
          prefs = reset
              ? prefs.copyWith(
                  onboardingCompleted: json['onboarding_completed'] == true,
                )
              : PreferencesDto.fromJson(json);
        }
      } catch (_) {
        // Seule la réinitialisation explicite peut remplacer des données illisibles.
        if (!reset) rethrow;
      }
      if (change != null) prefs = change(prefs);
      if ((change != null || reset) &&
          !await store.setString(_key, jsonEncode(prefs))) {
        return Result.err(
          AppFailure.unknown(
            'Impossible d’enregistrer les préférences sur cet appareil.',
          ),
        );
      }
      return Result.ok(
        Preferences(
          preferredLangs: [Preferences.preferredVersion(prefs.preferredLangs)],
          preferredResolutions: prefs.preferredResolutions,
          preferredCodecs: prefs.preferredCodecs,
          maxFileSizeMb: prefs.maxFileSizeMb,
          minSeeders: prefs.minSeeders,
          dataSaver: prefs.dataSaver,
          preferMultiAudio: prefs.preferMultiAudio,
          onboardingCompleted: prefs.onboardingCompleted,
        ),
      );
    } catch (_) {
      return Result.err(
        AppFailure.unknown(
          'Préférences de lecture indisponibles sur cet appareil.',
        ),
      );
    }
  }

  @override
  Future<Result<Preferences, AppFailure>> getPreferences() => _access();

  @override
  Future<Result<Preferences, AppFailure>> updatePreferences(
    Preferences preferences,
  ) => _access(change: (_) => _dto(preferences));

  @override
  Future<Result<Preferences, AppFailure>> updatePlaybackPreferences({
    List<String>? preferredLangs,
    List<String>? preferredResolutions,
    bool? dataSaver,
  }) => _access(
    change: (prefs) => prefs.copyWith(
      preferredLangs: preferredLangs ?? prefs.preferredLangs,
      preferredResolutions: preferredResolutions ?? prefs.preferredResolutions,
      dataSaver: dataSaver ?? prefs.dataSaver,
    ),
  );

  @override
  Future<Result<Preferences, AppFailure>> completeOnboarding({
    required List<String> preferredLangs,
    required List<String> preferredResolutions,
    required bool dataSaver,
  }) => _access(
    change: (prefs) => prefs.copyWith(
      preferredLangs: preferredLangs,
      preferredResolutions: preferredResolutions,
      dataSaver: dataSaver,
      onboardingCompleted: true,
    ),
  );

  @override
  Future<Result<Unit, AppFailure>> resetPreferences() async {
    final reset = await _access(reset: true);
    return reset.map((_) => Unit.value);
  }

  @override
  Future<Result<FeedPreviewResult, AppFailure>> previewFeed(
    String url, {
    int limit = 10,
  }) async => const Result.err(
    AppFailure(
      code: 'unsupported_feed',
      message: 'Gérez vos sources dans « Sources et extensions ».',
    ),
  );
}
