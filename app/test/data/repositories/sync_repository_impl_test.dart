import 'dart:async';

import 'package:anima/core/config/app_config.dart';
import 'package:anima/data/local/database.dart';
import 'package:anima/data/remote/api_client.dart';
import 'package:anima/data/remote/ws_client.dart';
import 'package:anima/data/repositories/sync_repository_impl.dart';
import 'package:anima/domain/entities/user_anime_state.dart';
import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const config = AppConfig(
    apiBaseUrl: 'https://sync.test',
    environment: AppEnvironment.dev,
  );
  late AppDatabase db;
  late TokenStorage storage;
  late Dio transport;
  late SyncRepositoryImpl repository;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    storage = TokenStorage(
      const FlutterSecureStorage(),
      serverUrl: config.apiBaseUrl,
    );
    await storage.save(
      userId: 'compte-a',
      deviceId: 'appareil-a',
      accessToken: 'access',
      refreshToken: 'refresh',
    );
    final session = await storage.session;
    final client = ApiClient(
      config: config,
      tokenStorage: storage,
      session: session,
    );
    final ws = SyncWsClient(config: config);
    transport = Dio();
    db = AppDatabase.inMemory();
    repository = SyncRepositoryImpl(
      dio: transport,
      apiClient: client,
      wsClient: ws,
      session: session,
      animeStateDao: db.animeStateDao,
      episodeProgressDao: db.episodeProgressDao,
      outboxDao: db.syncOutboxDao,
    );
    addTearDown(() async {
      repository.dispose();
      ws.dispose();
      transport.close(force: true);
      client.dio.close(force: true);
      await db.close();
      await storage.dispose();
    });
  });

  final oldTime = DateTime.utc(2026, 1, 1);
  final editTime = DateTime.utc(2026, 1, 2);

  Map<String, dynamic> progress(String id, int position) => {
    'episode_id': id,
    'anime_id': 'anime',
    'progress_seconds': position,
    'is_completed': true,
    'is_deleted': false,
    'updated_at': oldTime.toIso8601String(),
    'revision': 1,
  };

  Map<String, dynamic> page(
    int cursor,
    List<Map<String, dynamic>> rows, {
    bool more = false,
  }) => {
    'server_time': oldTime.toIso8601String(),
    'next_sync_token': cursor,
    'has_more': more,
    'changes': {'episode_progress': rows},
  };

  Map<String, dynamic> pushed(
    int cursor, {
    bool more = false,
    List<Object> conflicts = const [],
  }) => {
    'server_time': oldTime.toIso8601String(),
    'next_sync_token': cursor,
    'has_more': more,
    'applied': <String, dynamic>{},
    'server_changes': <String, dynamic>{},
    'conflicts': conflicts,
  };

  Future<void> edit(String id, int position) =>
      repository.upsertEpisodeProgress(
        UserEpisodeProgress(
          episodeId: id,
          animeId: 'anime',
          progressSeconds: position,
          updatedAt: editTime,
        ),
      );

  void respond(
    FutureOr<Map<String, dynamic>> Function(RequestOptions) callback,
  ) {
    transport.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) async {
          handler.resolve(
            Response(requestOptions: request, data: await callback(request)),
          );
        },
      ),
    );
  }

  test('la résolution s’applique malgré l’horodatage et les pages GET sont drainées', () async {
    await edit('e1', 42);
    final requests = <int?>[];
    respond((request) {
      if (request.method == 'POST') {
        return pushed(
          1,
          more: true,
          conflicts: [
            {
              'entity': 'episode_progress',
              'key': 'e1',
              'reason': 'stale_write',
              'server_value': progress('e1', 100),
            },
          ],
        );
      }
      final since = request.queryParameters['since'] as int?;
      requests.add(since);
      if (since == 1) return page(2, [progress('e2', 200)], more: true);
      return page(3, [progress('e3', 300)]);
    });

    expect((await repository.flushOutbox()).isOk, isTrue);
    expect(requests, [1, 2]);
    expect(
      (await db.episodeProgressDao.getByEpisode('e1'))?.progressSeconds,
      100,
    );
    expect(
      (await db.episodeProgressDao.getByEpisode('e3'))?.progressSeconds,
      300,
    );
    expect(await db.syncOutboxDao.pendingBatch(), isEmpty);
    expect(await db.syncOutboxDao.readCursor(), 3);
  });

  test('un conflit illisible annule la page et rejoue le même lot malgré une nouvelle édition', () async {
    await edit('e1', 42);
    final batches = <Map<String, dynamic>>[];
    respond((request) {
      final batch = request.data as Map<String, dynamic>;
      batches.add(batch);
      if (batches.length == 1) {
        return pushed(
          7,
          conflicts: [
            {
              'entity': 'episode_progress',
              'key': 'e1',
              'reason': 'stale_write',
              'server_value': <String, dynamic>{},
            },
          ],
        );
      }
      return pushed(7);
    });

    expect((await repository.flushOutbox()).isErr, isTrue);
    expect(await db.syncOutboxDao.readCursor(), isNull);
    expect(await db.syncOutboxDao.pendingBatch(), hasLength(1));
    await edit('e2', 50);
    expect((await repository.flushOutbox()).isOk, isTrue);
    expect(batches, hasLength(3));
    expect(batches[1]['client_request_id'], batches[0]['client_request_id']);
    expect(batches[1]['episode_progress'], hasLength(1));
    expect(
      batches[2]['client_request_id'],
      isNot(batches[0]['client_request_id']),
    );
    expect(await db.syncOutboxDao.pendingBatch(), isEmpty);
    expect(await db.syncOutboxDao.readCursor(), 7);
  });

  test('un delta portable conserve les préférences locales', () async {
    await db.episodeProgressDao.upsert(
      EpisodeProgressTableCompanion.insert(
        episodeId: 'e1',
        animeId: 'anime',
        updatedAt: editTime,
      ).copyWith(preferredAudioLang: const Value('ja')),
    );
    respond((_) => page(1, [progress('e1', 42)]));

    expect((await repository.pullDelta()).isOk, isTrue);
    expect(
      (await db.episodeProgressDao.getByEpisode('e1'))?.preferredAudioLang,
      'ja',
    );
  });

  test(
    'un POST de rattrapage peut livrer la révision du curseur initial',
    () async {
      await db.syncOutboxDao.writeCursor(2);
      await edit('e1', 42);
      respond((request) {
        if (request.method == 'POST') return pushed(2, more: true);
        expect(request.queryParameters['since'], 2);
        return page(3, [progress('e2', 75)]);
      });

      expect((await repository.flushOutbox()).isOk, isTrue);
      expect(await db.syncOutboxDao.readCursor(), 3);
      expect(await db.syncOutboxDao.pendingBatch(), isEmpty);
    },
  );

  test(
    'un delta et un envoi simultanés ne doublent pas le lot en vol',
    () async {
      await edit('e1', 42);
      final started = Completer<void>();
      final finish = Completer<void>();
      final requests = <String>[];
      respond((request) async {
        requests.add(request.method);
        if (request.method == 'GET') return page(2, []);
        started.complete();
        await finish.future;
        return pushed(1);
      });
      final flush = repository.flushOutbox();
      await started.future;
      final pull = repository.pullDelta();
      expect(requests, ['POST']);
      finish.complete();
      expect((await flush).isOk, isTrue);
      expect((await pull).isOk, isTrue);
      expect(requests, ['POST', 'GET']);
    },
  );

  test(
    'une réponse reçue après déconnexion ne touche ni curseur ni outbox',
    () async {
      await edit('e1', 42);
      final started = Completer<void>();
      final finish = Completer<void>();
      respond((request) async {
        started.complete();
        await finish.future;
        return pushed(1);
      });
      final flush = repository.flushOutbox();
      await started.future;
      await storage.clear();
      finish.complete();
      await flush;
      expect(await db.syncOutboxDao.readCursor(), isNull);
      expect(await db.syncOutboxDao.pendingBatch(), hasLength(1));
    },
  );
}
