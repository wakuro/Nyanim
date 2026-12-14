import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:drift/drift.dart' as drift;
import 'package:flutter/foundation.dart' show listEquals;

import '../../core/result.dart';
import '../../domain/entities/anime.dart';
import '../../domain/entities/user_anime_state.dart';
import '../../domain/repositories/sync_repository.dart';
import '../local/daos/anime_state_dao.dart';
import '../local/daos/episode_progress_dao.dart';
import '../local/daos/sync_outbox_dao.dart';
import '../local/database.dart';
import '../remote/api_client.dart';
import '../remote/dto/sync_dto.dart';
import '../remote/failures.dart';
import '../remote/ws_client.dart';
import '../sources/plugins.dart';

String _randomId(String prefix) {
  final rand = Random.secure();
  final bytes = List<int>.generate(12, (_) => rand.nextInt(256));
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '$prefix-$hex';
}

/// Implémentation offline-first du protocole décrit dans
/// `contracts/sync-protocol.md` : drift est la source de vérité, l'outbox
/// est vidée vers `POST /api/sync/v2/state`, puis le planificateur récupère
/// les changements via `GET /api/sync/v2/delta`.
class SyncRepositoryImpl implements SyncRepository {
  SyncRepositoryImpl({
    required this._dio,
    required this._apiClient,
    required this._wsClient,
    required this._session,
    required this._animeStateDao,
    required this._episodeProgressDao,
    required this._outboxDao,
    this.localOnly = false,
    this.clearSource,
  });

  final bool localOnly;
  final Future<void> Function(SourcePlugin)? clearSource;

  final Dio _dio;
  final ApiClient _apiClient;
  final SyncWsClient _wsClient;
  final AccountSession? _session;
  final AnimeStateDao _animeStateDao;
  final EpisodeProgressDao _episodeProgressDao;
  final SyncOutboxDao _outboxDao;

  StreamSubscription<SyncWsMessage>? _wsSubscription;
  Timer? _debounce;
  bool _disposed = false;
  bool get _closed => _disposed || (_session?.isClosed ?? false);
  Future<Result<Unit, AppFailure>>? _syncInFlight;
  bool _pullRequested = false;

  // Drift stocke les dates à la seconde. Deux gestes locaux peuvent donc
  // produire exactement la même ligne (ex. favori activé puis désactivé).
  final _additions = <String, Object>{};

  @override
  Future<void> upsertAnimeState(UserAnimeState state) async {
    if (_closed) return;
    await _animeStateDao.transaction(() => _writeAnimeState(state));
    _scheduleDebouncedFlush();
  }

  Future<void> _writeAnimeState(UserAnimeState state) async {
    final row = AnimeStatesCompanion.insert(
      animeId: state.animeId,
      status: watchStatusToWire(state.status),
      totalWatchTimeSeconds: drift.Value(state.totalWatchTimeSeconds),
      episodesWatched: drift.Value(state.episodesWatched),
      score: drift.Value(state.score),
      isFavorite: drift.Value(state.isFavorite),
      notes: drift.Value(state.notes),
      startedAt: drift.Value(state.startedAt),
      completedAt: drift.Value(state.completedAt),
      isDeleted: drift.Value(state.isDeleted),
      updatedAt: state.updatedAt,
    );
    final dto = AnimeStateInDto(
      animeId: state.animeId,
      status: watchStatusToWire(state.status),
      totalWatchTimeSeconds: state.totalWatchTimeSeconds,
      episodesWatched: state.episodesWatched,
      score: state.score,
      isFavorite: state.isFavorite,
      notes: state.notes,
      startedAt: state.startedAt?.toUtc(),
      completedAt: state.completedAt?.toUtc(),
      isDeleted: state.isDeleted,
      updatedAt: state.updatedAt,
    );
    await _animeStateDao.upsert(row);
    _additions.remove(state.animeId);
    if (localOnly) return;
    await _outboxDao.enqueue(
      SyncOutboxCompanion.insert(
        entityType: OutboxEntityType.animeState,
        entityKey: state.animeId,
        payloadJson: jsonEncode(dto.toJson()),
        clientRequestId: _randomId('req'),
      ),
    );
  }

  static const _changed = AppFailure(
    code: 'library_changed',
    message: 'Ce titre a été modifié entre-temps. Votre dernière modification est conservée.',
  );
  static const _inactive = AppFailure(
    code: 'session_closed',
    message: 'La session a changé. Rouvrez la fiche pour réessayer.',
  );

  Future<Result<T, AppFailure>> _edit<T>(Future<T> Function() action) async {
    if (_closed) return const Result.err(_inactive);
    try {
      final result = await _animeStateDao.transaction(() async {
        if (_closed) throw _inactive;
        final value = await action();
        if (_closed) throw _inactive; // provoque le rollback, outbox comprise
        return value;
      });
      _scheduleDebouncedFlush();
      return Result.ok(result);
    } on AppFailure catch (failure) {
      return Result.err(failure);
    } catch (_) {
      return Result.err(
        AppFailure.unknown(
          'Impossible d’enregistrer la modification sur cet appareil.',
        ),
      );
    }
  }

  Future<List<EpisodeProgressTableData>> _progress(String id) {
    return (_episodeProgressDao.select(_episodeProgressDao.episodeProgressTable)
          ..where((t) => t.animeId.equals(id))
          ..orderBy([(t) => drift.OrderingTerm.asc(t.episodeId)]))
        .get();
  }

  @override
  Future<Result<LibraryChange, AppFailure>> editAnimeState(
    String animeId,
    UserAnimeState? Function(UserAnimeState? current) edit, {
    bool undoableAddition = false,
  }) => _edit(() async {
    final before = await _animeStateDao.getById(animeId);
    final current = before == null || before.isDeleted
        ? null
        : _toState(before);
    if (undoableAddition && current != null) throw _changed;
    final next = edit(current);
    if (next == null || next.animeId != animeId) throw _changed;
    await _writeAnimeState(next);
    if (!undoableAddition) return LibraryChange(next);

    // Comparer les lignes relues après stockage, pas les dates en mémoire.
    final added = await _animeStateDao.getById(animeId);
    if (added == null || added.isDeleted) throw _changed;
    final progress = await _progress(animeId);
    final token = _additions[animeId] = Object();
    return LibraryChange(
      next,
      undo: () => _edit(() async {
        if (_additions[animeId] != token ||
            await _animeStateDao.getById(animeId) != added ||
            !listEquals(await _progress(animeId), progress)) {
          throw _changed;
        }
        final now = DateTime.now().toUtc();
        await _writeAnimeState(
          (before == null ? next : _toState(before)).copyWith(
            isDeleted: true,
            updatedAt: now.isAfter(next.updatedAt)
                ? now
                : next.updatedAt.add(const Duration(microseconds: 1)),
          ),
        );
        return Unit.value;
      }),
    );
  });

  @override
  Future<void> upsertEpisodeProgress(UserEpisodeProgress progress) async {
    if (_closed) return;
    await _episodeProgressDao.transaction(() async {
      final before = await _episodeProgressDao.getByEpisode(progress.episodeId);
      final seen = before != null && !before.isDeleted && before.isCompleted;
      if (seen && !progress.isDeleted) {
        progress = progress.copyWith(
          isCompleted: true,
          completedAt: before.completedAt?.toUtc(),
        );
      }
      final completed = progress.isCompleted && !progress.isDeleted;
      await _writeProgress(progress);
      if (seen != completed) {
        await _count(
          progress.animeId,
          progress.updatedAt,
          episodes: completed ? 1 : -1,
        );
      }
    });
    _scheduleDebouncedFlush();
  }

  // Le serveur applique les mêmes incréments à partir des sessions et des
  // progressions. Ne pas republier les favoris et notes à chaque sauvegarde.
  Future<void> _count(
    String id,
    DateTime at, {
    int seconds = 0,
    int episodes = 0,
  }) async {
    final before = await _animeStateDao.getById(id);
    if (before?.isDeleted == true || (before == null && episodes < 0)) return;
    final row = AnimeStatesCompanion.insert(
      animeId: id,
      status: before?.status ?? 'watching',
      updatedAt: before?.updatedAt ?? at,
      startedAt: drift.Value(before?.startedAt ?? at),
      episodesWatched: drift.Value(
        max(0, (before?.episodesWatched ?? 0) + episodes),
      ),
      totalWatchTimeSeconds: drift.Value(
        (before?.totalWatchTimeSeconds ?? 0) + seconds,
      ),
    );
    await _animeStateDao.upsert(row);
  }

  Future<void> _writeProgress(UserEpisodeProgress progress) async {
    final row = EpisodeProgressTableCompanion.insert(
      episodeId: progress.episodeId,
      animeId: progress.animeId,
      progressSeconds: drift.Value(progress.progressSeconds),
      durationSeconds: drift.Value(progress.durationSeconds),
      isCompleted: drift.Value(progress.isCompleted),
      completedAt: drift.Value(progress.completedAt),
      preferredReleaseId: drift.Value(progress.preferredReleaseId),
      preferredAudioLang: drift.Value(progress.preferredAudioLang),
      preferredSubLang: drift.Value(progress.preferredSubLang),
      isDeleted: drift.Value(progress.isDeleted),
      updatedAt: progress.updatedAt,
    );
    final dto = EpisodeProgressInDto(
      episodeId: progress.episodeId,
      animeId: progress.animeId,
      progressSeconds: progress.progressSeconds,
      durationSeconds: progress.durationSeconds,
      isCompleted: progress.isCompleted,
      completedAt: progress.completedAt,
      preferredReleaseId: progress.preferredReleaseId,
      preferredAudioLang: progress.preferredAudioLang,
      preferredSubLang: progress.preferredSubLang,
      isDeleted: progress.isDeleted,
      updatedAt: progress.updatedAt,
    );
    await _episodeProgressDao.upsert(row);
    _additions.remove(progress.animeId);
    if (localOnly) return;
    await _outboxDao.enqueue(
      SyncOutboxCompanion.insert(
        entityType: OutboxEntityType.episodeProgress,
        entityKey: progress.episodeId,
        payloadJson: jsonEncode(dto.toJson()),
        clientRequestId: _randomId('req'),
      ),
    );
  }

  @override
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
  }) async {
    if (_closed || watchedSeconds <= 0) return;
    final db = _outboxDao.attachedDatabase;
    await db.transaction(() async {
      final prev = await (db.select(
        db.watchedSessions,
      )..where((t) => t.sessionId.equals(clientSessionId))).getSingleOrNull();
      if (prev != null &&
          (prev.animeId != animeId ||
              prev.episodeId != episodeId ||
              prev.seconds >= watchedSeconds)) {
        return;
      }
      await db
          .into(db.watchedSessions)
          .insertOnConflictUpdate(
            WatchedSessionsCompanion.insert(
              sessionId: clientSessionId,
              animeId: animeId,
              episodeId: drift.Value(episodeId),
              startedAt: startedAt,
              seconds: watchedSeconds,
            ),
          );
      await _count(
        animeId,
        startedAt,
        seconds: watchedSeconds - (prev?.seconds ?? 0),
      );
      _additions.remove(animeId);
      if (localOnly) return;
      final dto = WatchSessionInDto(
        clientSessionId: clientSessionId,
        animeId: animeId,
        episodeId: episodeId,
        startedAt: startedAt,
        endedAt: endedAt,
        watchedSeconds: watchedSeconds,
        fromPositionSeconds: fromPositionSeconds,
        toPositionSeconds: toPositionSeconds,
        releaseId: releaseId,
      );
      await _outboxDao.enqueue(
        SyncOutboxCompanion.insert(
          entityType: OutboxEntityType.watchSession,
          entityKey: clientSessionId,
          payloadJson: jsonEncode(dto.toJson()),
          clientRequestId: _randomId('req'),
          clientSessionId: drift.Value(clientSessionId),
        ),
      );
    });
    _scheduleDebouncedFlush();
  }

  @override
  Stream<List<UserAnimeState>> watchAnimeStates() {
    return _animeStateDao.watchAll().map((rows) => rows.map(_toState).toList());
  }

  UserAnimeState _toState(AnimeState r) => UserAnimeState(
    animeId: r.animeId,
    status: watchStatusFromWire(r.status),
    totalWatchTimeSeconds: r.totalWatchTimeSeconds,
    episodesWatched: r.episodesWatched,
    score: r.score,
    isFavorite: r.isFavorite,
    notes: r.notes,
    startedAt: r.startedAt,
    completedAt: r.completedAt,
    isDeleted: r.isDeleted,
    updatedAt: r.updatedAt,
  );

  @override
  Stream<UserEpisodeProgress?> watchEpisodeProgress(String episodeId) {
    return _episodeProgressDao
        .watchByEpisode(episodeId)
        .map(
          (r) => r == null
              ? null
              : UserEpisodeProgress(
                  episodeId: r.episodeId,
                  animeId: r.animeId,
                  progressSeconds: r.progressSeconds,
                  durationSeconds: r.durationSeconds,
                  isCompleted: r.isCompleted,
                  completedAt: r.completedAt,
                  preferredReleaseId: r.preferredReleaseId,
                  preferredAudioLang: r.preferredAudioLang,
                  preferredSubLang: r.preferredSubLang,
                  isDeleted: r.isDeleted,
                  updatedAt: r.updatedAt,
                ),
        );
  }

  void _scheduleDebouncedFlush() {
    if (_closed || _session == null) return;
    _debounce?.cancel();
    // ~2 s d'anti-rebond, comme prescrit par `app/README.md`.
    _debounce = Timer(const Duration(seconds: 2), () {
      unawaited(flushOutbox());
    });
  }

  @override
  Future<Result<Unit, AppFailure>> flushOutbox() => _synchronize();

  @override
  Future<Result<Unit, AppFailure>> pullDelta() => _synchronize(pull: true);

  Future<Result<Unit, AppFailure>> _synchronize({bool pull = false}) {
    final session = _session;
    if (session == null || _closed) {
      return Future.value(const Result.ok(Unit.value));
    }
    _pullRequested |= pull;
    return _syncInFlight ??= _runSync(session.deviceId).whenComplete(() {
      _syncInFlight = null;
    });
  }

  Future<Result<Unit, AppFailure>> _runSync(String deviceId) async {
    try {
      while (!_closed) {
        final pending = await _outboxDao.stageBatch();
        if (_closed) break;
        if (pending.isNotEmpty) {
          final hasMore = await _pushBatch(deviceId, pending);
          _pullRequested |= hasMore;
          continue;
        }
        if (!_pullRequested) break;
        _pullRequested = false;
        final hasMore = await _pullPage();
        _pullRequested |= hasMore;
      }
      return const Result.ok(Unit.value);
    } on DioException catch (error) {
      if (_closed) return const Result.ok(Unit.value);
      if (error.response?.statusCode == 404 ||
          error.response?.statusCode == 405) {
        return const Result.err(
          AppFailure(
            code: 'sync_upgrade',
            message: 'Mettez à jour le serveur de compte pour synchroniser. Vos modifications restent sur cet appareil.',
          ),
        );
      }
      return Result.err(failureFromDio(error, repli: 'Hors-ligne'));
    } catch (error) {
      if (_closed) return const Result.ok(Unit.value);
      return Result.err(
        AppFailure.unknown('Synchronisation interrompue : $error'),
      );
    }
  }

  Future<bool> _pushBatch(String deviceId, List<SyncOutboxData> pending) async {
    final animeStates = <AnimeStateInDto>[];
    final episodeProgress = <EpisodeProgressInDto>[];
    final watchSessions = <WatchSessionInDto>[];
    final plugins = <Map<String, dynamic>>[];
    for (final row in pending) {
      final json = jsonDecode(row.payloadJson) as Map<String, dynamic>;
      switch (row.entityType) {
        case OutboxEntityType.plugin:
          plugins.add(SourcePlugin.fromJson(json).toJson());
        case OutboxEntityType.animeState:
          animeStates.add(AnimeStateInDto.fromJson(json));
        case OutboxEntityType.episodeProgress:
          episodeProgress.add(EpisodeProgressInDto.fromJson(json));
        case OutboxEntityType.watchSession:
          watchSessions.add(WatchSessionInDto.fromJson(json));
      }
    }

    final cursor = await _outboxDao.readCursor();
    final requestDto = SyncStateRequestDto(
      deviceId: deviceId,
      clientRequestId: pending.last.clientRequestId,
      lastSyncToken: cursor,
      clientTime: DateTime.now().toUtc(),
      animeStates: animeStates,
      episodeProgress: episodeProgress,
      watchSessions: watchSessions,
    );

    if (_closed) return false;
    final response = await _dio.post<Map<String, dynamic>>(
      '/api/sync/v2/state',
      data: {
        ...requestDto.toJson(),
        'plugins': plugins,
        // Filtrer aussi les anciennes mutations v1 en attente sur l'appareil.
        'episode_progress': [
          for (final p in episodeProgress)
            p.toJson()..removeWhere((key, _) => key.startsWith('preferred_')),
        ],
        'watch_sessions': [
          for (final s in watchSessions) s.toJson()..remove('release_id'),
        ],
      },
    );
    if (_closed) return false;
    final dto = SyncStateResponseDto.fromJson(response.data!);
    // Un POST qui repart de zéro peut livrer une page dont la dernière
    // révision coïncide avec l'ancien curseur. L'acquittement fait avancer
    // la boucle ; le GET suivant doit ensuite livrer les révisions restantes.
    await _outboxDao.transaction(() async {
      await _outboxDao.removeByIds(pending.map((r) => r.id).toList());
      final protected = await _outboxDao.pendingEntities();
      await _applyServerChanges(dto.serverChanges, protected);
      await _applyConflicts(dto.conflicts, protected);
      await _outboxDao.writeCursor(dto.nextSyncToken, acknowledgeBatch: true);
    });
    return dto.hasMore;
  }

  Future<bool> _pullPage() async {
    final cursor = await _outboxDao.readCursor();
    if (_closed) return false;
    final response = await _dio.get<Map<String, dynamic>>(
      '/api/sync/v2/delta',
      queryParameters: {if (cursor != null) 'since': cursor},
    );
    if (_closed) return false;
    final dto = SyncDeltaResponseDto.fromJson(response.data!);
    _checkPage(cursor, dto.nextSyncToken, dto.hasMore);
    await _outboxDao.transaction(() async {
      await _applyServerChanges(
        dto.changes,
        await _outboxDao.pendingEntities(),
      );
      await _outboxDao.writeCursor(dto.nextSyncToken);
    });
    return dto.hasMore;
  }

  void _checkPage(int? previous, int next, bool hasMore) {
    if (hasMore && next == previous) {
      throw const FormatException(
        'Le serveur renvoie deux fois le même curseur.',
      );
    }
  }

  Future<void> _applyServerChanges(
    SyncServerChangesDto changes,
    Set<(OutboxEntityType, String)> protected,
  ) async {
    final store = PluginStore(_outboxDao.attachedDatabase, localOnly: false);
    for (final plugin in changes.plugins) {
      if (!protected.contains((
        OutboxEntityType.plugin,
        plugin['id'] as String,
      ))) {
        if (plugin['is_deleted'] == true && clearSource != null) {
          final previous = (await store.all())
              .where((p) => p.id == plugin['id'] && p.url != null)
              .firstOrNull;
          if (previous != null) await clearSource!(previous);
        }
        await store.receive(plugin);
      }
    }
    for (final s in changes.animeStates) {
      if (protected.contains((OutboxEntityType.animeState, s.animeId))) {
        continue;
      }
      await _animeStateDao.upsert(
        AnimeState(
          animeId: s.animeId,
          status: s.status,
          totalWatchTimeSeconds: s.totalWatchTimeSeconds,
          episodesWatched: s.episodesWatched,
          score: s.score,
          isFavorite: s.isFavorite,
          notes: s.notes,
          startedAt: s.startedAt,
          completedAt: s.completedAt,
          isDeleted: s.isDeleted,
          updatedAt: s.updatedAt,
        ).toCompanion(false),
      );
    }
    for (final p in changes.episodeProgress) {
      if (protected.contains((OutboxEntityType.episodeProgress, p.episodeId))) {
        continue;
      }
      await _episodeProgressDao.upsert(
        EpisodeProgressTableData(
              episodeId: p.episodeId,
              animeId: p.animeId,
              progressSeconds: p.progressSeconds,
              durationSeconds: p.durationSeconds,
              isCompleted: p.isCompleted,
              completedAt: p.completedAt,
              isDeleted: p.isDeleted,
              updatedAt: p.updatedAt,
            )
            .toCompanion(false)
            .copyWith(
              preferredReleaseId: const drift.Value.absent(),
              preferredAudioLang: const drift.Value.absent(),
              preferredSubLang: const drift.Value.absent(),
            ),
      );
    }
  }

  /// Le serveur arbitre : on applique `server_value` tel quel, sans
  /// discuter (`app/README.md`).
  Future<void> _applyConflicts(
    List<SyncConflictDto> conflicts,
    Set<(OutboxEntityType, String)> protected,
  ) async {
    final anime = <AnimeStateOutDto>[];
    final progress = <EpisodeProgressOutDto>[];
    final plugins = <Map<String, dynamic>>[];
    for (final conflict in conflicts) {
      switch (conflict.entity) {
        case 'plugin':
          plugins.add(conflict.serverValue);
        case 'anime_state':
          anime.add(AnimeStateOutDto.fromJson(conflict.serverValue));
        case 'episode_progress':
          progress.add(EpisodeProgressOutDto.fromJson(conflict.serverValue));
        default:
          throw FormatException(
            'Conflit de synchronisation inconnu : ${conflict.entity}',
          );
      }
    }
    await _applyServerChanges(
      SyncServerChangesDto(
        animeStates: anime,
        episodeProgress: progress,
        plugins: plugins,
      ),
      protected,
    );
  }

  @override
  void connectRealtime() {
    if (_closed || _session == null || _wsSubscription != null) return;
    _wsSubscription = _wsClient.messages.listen((message) {
      if (message is! SyncPingMessage) {
        unawaited(pullDelta());
      }
    });
    unawaited(_openRealtime(_wsSubscription!));
  }

  Future<void> _openRealtime(
    StreamSubscription<SyncWsMessage> subscription,
  ) async {
    int? cursor;
    try {
      cursor = await _outboxDao.readCursor();
    } on Exception {
      // Le prochain tour de synchronisation rendra l'erreur locale visible.
    }
    if (_closed || _wsSubscription != subscription) return;
    _wsClient.connect(
      tokenProvider: _apiClient.validAccessToken,
      since: cursor,
    );
  }

  @override
  void disconnectRealtime() {
    _wsSubscription?.cancel();
    _wsSubscription = null;
    _wsClient.disconnect();
  }

  void dispose() {
    _disposed = true;
    _debounce?.cancel();
    disconnectRealtime();
  }
}
