import 'anime.dart';

/// État LWW d'une œuvre dans la bibliothèque de l'utilisateur — miroir de
/// `AnimeStateOut`/`AnimeStateIn` (`contracts/openapi.json`).
class UserAnimeState {
  const UserAnimeState({
    required this.animeId,
    required this.status,
    required this.totalWatchTimeSeconds,
    required this.episodesWatched,
    required this.updatedAt,
    this.score,
    this.isFavorite = false,
    this.notes,
    this.startedAt,
    this.completedAt,
    this.isDeleted = false,
  });

  final String animeId;
  final WatchStatus status;

  /// Cumul local des sessions, réconcilié par le compte en V2.
  final int totalWatchTimeSeconds;
  final int episodesWatched;
  final int? score;
  final bool isFavorite;
  final String? notes;
  final DateTime? startedAt;
  final DateTime? completedAt;
  final bool isDeleted;

  /// Arbitre du LWW : la valeur dont l'horodatage client est le plus récent
  /// l'emporte.
  final DateTime updatedAt;

  UserAnimeState copyWith({
    WatchStatus? status,
    int? totalWatchTimeSeconds,
    int? episodesWatched,
    int? score,
    bool? isFavorite,
    String? notes,
    DateTime? startedAt,
    DateTime? completedAt,
    bool? isDeleted,
    DateTime? updatedAt,
  }) {
    return UserAnimeState(
      animeId: animeId,
      status: status ?? this.status,
      totalWatchTimeSeconds:
          totalWatchTimeSeconds ?? this.totalWatchTimeSeconds,
      episodesWatched: episodesWatched ?? this.episodesWatched,
      score: score ?? this.score,
      isFavorite: isFavorite ?? this.isFavorite,
      notes: notes ?? this.notes,
      startedAt: startedAt ?? this.startedAt,
      completedAt: completedAt ?? this.completedAt,
      isDeleted: isDeleted ?? this.isDeleted,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}

/// Progression d'un épisode — miroir de `EpisodeProgressOut`/`In`.
class UserEpisodeProgress {
  const UserEpisodeProgress({
    required this.episodeId,
    required this.animeId,
    required this.updatedAt,
    this.progressSeconds = 0,
    this.durationSeconds,
    this.isCompleted = false,
    this.completedAt,
    this.preferredReleaseId,
    this.preferredAudioLang,
    this.preferredSubLang,
    this.isDeleted = false,
  });

  final String episodeId;
  final String animeId;

  /// Volontairement PAS monotone : rembobiner est un geste légitime.
  final int progressSeconds;
  final int? durationSeconds;

  /// Conservé jusqu'à la commande explicite « non vu ».
  final bool isCompleted;
  final DateTime? completedAt;

  /// Choix manuel de source et de pistes propre à cet appareil.
  final String? preferredReleaseId;
  final String? preferredAudioLang;
  final String? preferredSubLang;
  final bool isDeleted;
  final DateTime updatedAt;

  UserEpisodeProgress copyWith({
    int? progressSeconds,
    int? durationSeconds,
    bool? isCompleted,
    DateTime? completedAt,
    String? preferredReleaseId,
    String? preferredAudioLang,
    String? preferredSubLang,
    bool? isDeleted,
    DateTime? updatedAt,
  }) {
    return UserEpisodeProgress(
      episodeId: episodeId,
      animeId: animeId,
      progressSeconds: progressSeconds ?? this.progressSeconds,
      durationSeconds: durationSeconds ?? this.durationSeconds,
      isCompleted: isCompleted ?? this.isCompleted,
      completedAt: completedAt ?? this.completedAt,
      preferredReleaseId: preferredReleaseId ?? this.preferredReleaseId,
      preferredAudioLang: preferredAudioLang ?? this.preferredAudioLang,
      preferredSubLang: preferredSubLang ?? this.preferredSubLang,
      isDeleted: isDeleted ?? this.isDeleted,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}
