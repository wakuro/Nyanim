import 'dart:convert';

import 'package:anima/core/di/providers.dart';
import 'package:anima/data/local/database.dart';
import 'package:anima/data/remote/api_client.dart';
import 'package:anima/data/sources/plugins.dart';
import 'package:anima/domain/entities/user_anime_state.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('un deuxième appareil reçoit la progression et le retrait du plugin, sans adresse ou version vidéo', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final storage = TokenStorage(
      const FlutterSecureStorage(),
      serverUrl: 'https://compte.test',
    );
    addTearDown(storage.dispose);
    await storage.save(
      userId: 'user',
      accessToken: 'token',
      refreshToken: 'refresh',
      deviceId: 'mac',
    );
    final session = await storage.session;
    final db = AppDatabase.inMemory();
    addTearDown(db.close);
    final app = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        accountSessionProvider.overrideWithValue(session),
        tokenStorageProvider.overrideWithValue(storage),
      ],
    );
    addTearDown(app.dispose);
    final now = DateTime.now().toUtc();
    final paths = <String>[];
    final payloads = <String>[];
    final store = PluginStore(db, localOnly: false);
    final source = SourcePlugin.api('https://prive.example');
    await store.save(source);
    final accounts = app.read(sourceAccountsProvider);
    await accounts
        .storage(source)
        .save(
          userId: 'local',
          accessToken: 'private',
          refreshToken: 'local-refresh',
          deviceId: 'mac',
        );
    final repo = app.read(syncRepositoryProvider);
    await repo.upsertEpisodeProgress(
      UserEpisodeProgress(
        episodeId: 'anilist:1:s1:e1',
        animeId: 'anilist:1',
        updatedAt: now,
        preferredReleaseId: 'secret-hash',
        preferredAudioLang: 'ja',
      ),
    );
    app
        .read(apiClientProvider)
        .dio
        .interceptors
        .add(
          InterceptorsWrapper(
            onRequest: (request, handler) {
              paths.add(request.path);
              payloads.add(jsonEncode(request.data));
              handler.resolve(
                Response(
                  requestOptions: request,
                  statusCode: 200,
                  data: <String, dynamic>{
                    'server_time': now.toIso8601String(),
                    'next_sync_token': 2,
                    'applied': <String, dynamic>{},
                    if (request.method == 'POST')
                      'server_changes': <String, dynamic>{}
                    else
                      'changes': <String, dynamic>{
                        'plugins': [source.change(deleted: true).toJson()],
                        'episode_progress': [
                          {
                            'episode_id': 'anilist:1:s1:e1',
                            'anime_id': 'anilist:1',
                            'progress_seconds': 754,
                            'is_completed': false,
                            'is_deleted': false,
                            'updated_at': now.toIso8601String(),
                            'revision': 2,
                          },
                        ],
                      },
                  },
                ),
              );
            },
          ),
        );
    expect((await repo.pullDelta()).errorOrNull, isNull);
    expect(paths, ['/api/sync/v2/state', '/api/sync/v2/delta']);
    expect(payloads.first, contains('plugins'));
    for (final value in ['prive', 'secret-hash', 'preferred_']) {
      expect(payloads.first, isNot(contains(value)));
    }
    final row = await db.episodeProgressDao.getByEpisode('anilist:1:s1:e1');
    expect(row?.progressSeconds, 754);
    expect(row?.preferredAudioLang, 'ja');
    expect((await store.all()).last.deleted, isTrue);
    expect(await accounts.connected(source), isFalse);
    expect(await db.syncOutboxDao.pendingBatch(), isEmpty);
  });
}
