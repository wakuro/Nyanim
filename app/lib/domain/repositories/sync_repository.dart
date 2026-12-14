import '../../core/result.dart';
import '../entities/user_anime_state.dart';

/// Reçu d'une écriture locale validée. L'annulation reste liée au dépôt et
/// à la session qui ont enregistré l'ajout, même après avoir quitté la fiche.
class LibraryChange {
  const LibraryChange(this.state, {this.undo});

  final UserAnimeState state;
  final Future<Result<Unit, AppFailure>> Function()? undo;
}

abstract interface class SyncRepository {
  /// Écrit dans drift + empile l'outbox dans la même transaction locale.
  /// N'attend jamais le réseau : c'est la synchro différée qui purge
  /// l'outbox (`app/README.md`, `contracts/sync-protocol.md`).
  Future<void> upsertAnimeState(UserAnimeState state);

  /// Relit puis modifie le titre dans la même transaction que l'outbox.
  /// Un état supprimé est absent. Renvoyer null refuse une action périmée.
  Future<Result<LibraryChange, AppFailure>> editAnimeState(
    String animeId,
    UserAnimeState? Function(UserAnimeState? current) edit, {
    bool undoableAddition = false,
  });

  Future<void> upsertEpisodeProgress(UserEpisodeProgress progress);

  Future<void> pushWatchSession({
    required String clientSessionId,
    required String animeId,
    String? episodeId,
    required DateTime startedAt,
    DateTime? endedAt,
    required int watchedSeconds,
    int fromPositionSeconds = 0,
    int toPositionSeconds = 0,
    String? releaseId,
  });

  Stream<List<UserAnimeState>> watchAnimeStates();

  Stream<UserEpisodeProgress?> watchEpisodeProgress(String episodeId);

  /// Vide l'outbox vers `POST /api/sync/state`, applique les conflits et les
  /// `server_changes` renvoyés par le serveur.
  Future<Result<Unit, AppFailure>> flushOutbox();

  /// `GET /api/sync/delta?since=<curseur>` — appelé systématiquement à
  /// chaque reconnexion réseau ou WebSocket, jamais remplacé par le temps
  /// réel seul.
  Future<Result<Unit, AppFailure>> pullDelta();

  void connectRealtime();

  void disconnectRealtime();
}
