import 'package:anima/core/di/providers.dart';
import 'package:anima/data/local/database.dart';
import 'package:anima/data/sources/import_guest.dart';
import 'package:anima/data/sources/plugins.dart';
import 'package:anima/domain/entities/anime.dart';
import 'package:anima/domain/entities/user_anime_state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('deux imports cumulent les sessions distinctes sans remplacer les réglages du compte', () async {
    final guest = AppDatabase.inMemory();
    final db = AppDatabase.inMemory();
    addTearDown(guest.close);
    addTearDown(db.close);
    ProviderContainer profile(AppDatabase database, bool local) {
      final app = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(database),
          localOnlyProvider.overrideWithValue(local),
        ],
      );
      addTearDown(app.dispose);
      return app;
    }

    final local = profile(guest, true).read(syncRepositoryProvider);
    final account = profile(db, false).read(syncRepositoryProvider);
    final source = SourcePlugin.api('https://invite.example');
    final sources = PluginStore(guest, localOnly: true);
    final target = PluginStore(db, localOnly: false);
    await sources.save(source);
    const id = 'anilist:1';
    for (final (repo, number) in [(account, 1), (local, 2)]) {
      final at = DateTime.utc(2026, 1, number);
      await repo.upsertEpisodeProgress(
        UserEpisodeProgress(
          animeId: id,
          episodeId: '$id:s1:e$number',
          updatedAt: at,
          isCompleted: true,
        ),
      );
      await repo.pushWatchSession(
        clientSessionId: 'session-$number',
        animeId: id,
        episodeId: '$id:s1:e$number',
        startedAt: at,
        watchedSeconds: 100 * number,
      );
    }
    await mergeGuest(guest, db, account, () => true);
    await target.configure(source.change(url: 'https://compte.example'));
    await sources.save(source.change(priority: 5));
    await local.pushWatchSession(
      clientSessionId: 'session-2',
      animeId: id,
      episodeId: '$id:s1:e2',
      startedAt: DateTime.utc(2026, 1, 2),
      watchedSeconds: 210,
    );
    for (var i = 0; i < 2; i++) {
      await mergeGuest(guest, db, account, () => true);
      final entry = (await account.watchAnimeStates().first).single;
      expect(entry.totalWatchTimeSeconds, 310);
      expect(entry.episodesWatched, 2);
      expect((await target.all()).last.url, 'https://compte.example');
      expect(
        (await db.syncOutboxDao.pendingBatch()).where(
          (e) => e.clientSessionId == 'session-2',
        ),
        hasLength(2),
      );
    }
  });
  test('import explicite rejouable : conserve le profil et les modifications récentes du compte', () async {
    final guest = AppDatabase.inMemory();
    addTearDown(guest.close);
    final db = AppDatabase.inMemory();
    addTearDown(db.close);
    final app = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        localOnlyProvider.overrideWithValue(false),
      ],
    );
    addTearDown(app.dispose);
    final now = DateTime.utc(2026, 1, 1);
    final source = SourcePlugin.api('https://perso.example');
    await PluginStore(guest, localOnly: true).save(source);
    await guest.animeStateDao.upsert(
      AnimeStatesCompanion.insert(
        animeId: 'anilist:1',
        status: 'completed',
        updatedAt: now,
      ),
    );
    await guest.episodeProgressDao.upsert(
      EpisodeProgressTableCompanion.insert(
        episodeId: 'anilist:1:s1:e1',
        animeId: 'anilist:1',
        updatedAt: now,
      ),
    );
    await db.animeStateDao.upsert(
      AnimeStatesCompanion.insert(
        animeId: 'anilist:1',
        status: 'watching',
        updatedAt: DateTime.utc(2026, 2, 1),
      ),
    );
    for (var i = 0; i < 2; i++) {
      await mergeGuest(guest, db, app.read(syncRepositoryProvider), () => true);
    }
    expect((await db.animeStateDao.getById('anilist:1'))?.status, 'watching');
    expect(
      (await guest.animeStateDao.getById('anilist:1'))?.status,
      'completed',
    );
    expect(await db.syncOutboxDao.pendingBatch(), hasLength(2));
    expect(
      (await PluginStore(db, localOnly: false).all()).last.url,
      source.url,
    );
  });
  test(
    'visiteur : la bibliothèque et la reprise sont locales sans file réseau',
    () async {
      final db = AppDatabase.inMemory();
      addTearDown(db.close);
      final app = ProviderContainer(
        overrides: [databaseProvider.overrideWithValue(db)],
      );
      addTearDown(app.dispose);
      final repo = app.read(syncRepositoryProvider);
      final now = DateTime.now().toUtc();
      await repo.upsertAnimeState(
        UserAnimeState(
          animeId: 'anilist:1',
          status: WatchStatus.watching,
          totalWatchTimeSeconds: 0,
          episodesWatched: 0,
          updatedAt: now,
          isFavorite: true,
        ),
      );
      await repo.upsertEpisodeProgress(
        UserEpisodeProgress(
          episodeId: 'anilist:1:s1:e1',
          animeId: 'anilist:1',
          updatedAt: now,
          progressSeconds: 754,
        ),
      );
      await repo.pushWatchSession(
        clientSessionId: 'test',
        animeId: 'anilist:1',
        startedAt: now,
        watchedSeconds: 754,
      );
      expect((await repo.watchAnimeStates().first).single.isFavorite, isTrue);
      await repo.pushWatchSession(
        clientSessionId: 'test',
        animeId: 'anilist:1',
        startedAt: now,
        watchedSeconds: 780,
      );
      expect(
        (await repo.watchAnimeStates().first).single.totalWatchTimeSeconds,
        780,
      );
      await repo.upsertEpisodeProgress(
        UserEpisodeProgress(
          episodeId: 'anilist:1:s1:e2',
          animeId: 'anilist:1',
          updatedAt: now,
          isCompleted: true,
        ),
      );
      expect((await repo.watchAnimeStates().first).single.episodesWatched, 1);
      expect(
        (await repo.watchEpisodeProgress('anilist:1:s1:e1').first)
            ?.progressSeconds,
        754,
      );
      expect(await db.syncOutboxDao.pendingBatch(), isEmpty);
    },
  );
}
