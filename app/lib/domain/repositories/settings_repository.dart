import '../../core/result.dart';
import '../entities/user.dart';

class FeedPreviewRow {
  const FeedPreviewRow({
    required this.rawTitle,
    required this.workTitle,
    required this.season,
    required this.episode,
    required this.language,
    required this.resolution,
    required this.codec,
    required this.recognized,
    this.note = '',
  });

  final String rawTitle;
  final String workTitle;
  final int season;
  final int episode;
  final String language;
  final String resolution;
  final String codec;
  final bool recognized;
  final String note;
}

class FeedPreviewResult {
  const FeedPreviewResult({
    this.rows = const [],
    this.itemsSeen = 0,
    this.worksDetected = 0,
    this.needsReview = 0,
    this.summary = '',
  });

  final List<FeedPreviewRow> rows;
  final int itemsSeen;
  final int worksDetected;
  final int needsReview;
  final String summary;
}

abstract interface class SettingsRepository {
  Future<Result<Preferences, AppFailure>> getPreferences();

  Future<Result<Preferences, AppFailure>> updatePreferences(
    Preferences preferences,
  );

  /// Un champ absent conserve sa valeur sur le compte, même si elle a changé
  /// depuis l'ouverture des réglages sur cet appareil.
  Future<Result<Preferences, AppFailure>> updatePlaybackPreferences({
    List<String>? preferredLangs,
    List<String>? preferredResolutions,
    bool? dataSaver,
  });

  Future<Result<Unit, AppFailure>> resetPreferences();

  Future<Result<Preferences, AppFailure>> completeOnboarding({
    required List<String> preferredLangs,
    required List<String> preferredResolutions,
    required bool dataSaver,
  });

  Future<Result<FeedPreviewResult, AppFailure>> previewFeed(
    String url, {
    int limit,
  });
}
