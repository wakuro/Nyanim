import 'dart:convert';

import 'package:anima/core/di/providers.dart';
import 'package:anima/data/local/database.dart';
import 'package:anima/data/remote/api_client.dart';
import 'package:anima/data/repositories/first_run_store.dart';
import 'package:anima/data/repositories/local_settings.dart';
import 'package:anima/domain/entities/anime.dart';
import 'package:anima/domain/entities/user_anime_state.dart';
import 'package:anima/features/onboarding/first_run_library.dart';
import 'package:anima/features/sync/sync_scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Scheduler extends Mock implements SyncScheduler {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SharedPreferences prefs;
  late AppDatabase db;
  final cards = starterCards.values.take(5).toList();
  final ids = cards.map((card) => card.id).toList();
  final date = DateTime.utc(2025);
  const profile = guestDatabaseFile;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    db = AppDatabase.inMemory();
    addTearDown(db.close);
  });

  ProviderContainer scope([List<Override> overrides = const []]) {
    final container = ProviderContainer(
      overrides: [databaseProvider.overrideWithValue(db), ...overrides],
    );
    addTearDown(container.dispose);
    return container;
  }

  test(
    'préserve suivi, suppression, reprise et historique, y compris sans fiche',
    () async {
      final container = scope();
      final sync = container.read(syncRepositoryProvider);
      for (final id in ids.take(2)) {
        await sync.upsertAnimeState(
          UserAnimeState(
            animeId: id,
            status: WatchStatus.onHold,
            totalWatchTimeSeconds: 354,
            episodesWatched: 2,
            updatedAt: date,
            score: 7,
            isFavorite: true,
            notes: 'pause',
            isDeleted: id == ids[1],
          ),
        );
      }
      final states = await db.select(db.animeStates).get();
      await db.episodeProgressDao.upsert(
        EpisodeProgressTableCompanion.insert(
          episodeId: 'ep',
          animeId: ids[2],
          updatedAt: date,
        ),
      );
      await db
          .into(db.watchedSessions)
          .insert(
            WatchedSessionsCompanion.insert(
              sessionId: 'session',
              animeId: ids[3],
              seconds: 35,
              startedAt: date,
            ),
          );
      await FirstRunStore.save(profile, 'vf', cards);
      await container.read(firstRunLibraryProvider.future);
      expect(await db.select(db.animeStates).get(), hasLength(3));
      for (final state in states) {
        expect(await db.animeStateDao.getById(state.animeId), state);
      }
      expect((await db.animeStateDao.getById(ids.last))!.status, 'completed');
      expect((await db.select(db.watchedSessions).get()).single.seconds, 35);
      expect(
        (await db.select(db.episodeProgressTable).get()).single.isCompleted,
        isFalse,
      );
      await db.delete(db.animeStates).go();
      await scope().read(firstRunLibraryProvider.future);
      expect(await db.select(db.animeStates).get(), isEmpty);
    },
  );

  test(
    'ancien profil : seules les vignettes réellement sélectionnées font foi',
    () async {
      await LocalSettingsRepository(profile).completeOnboarding(
        preferredLangs: ['vf'],
        preferredResolutions: ['720p'],
        dataSaver: true,
      );
      final tastes = [for (final id in ids) '+$id'];
      await prefs.setStringList('local.taste.$profile', tastes);
      await scope().read(firstRunLibraryProvider.future);
      expect(await db.select(db.animeStates).get(), isEmpty);
      await prefs.setStringList('welcome.cards.$profile', [
        'invalide',
        jsonEncode({
          'id': 'tmdb:movie:25',
          'title': 'Film',
          'kind': 'movie',
          'genres': [],
        }),
      ]);
      await scope().read(firstRunLibraryProvider.future);
      expect(
        (await db.select(db.animeStates).get()).single.animeId,
        'tmdb:movie:25',
      );
      expect(prefs.getStringList('local.taste.$profile'), tastes);
      expect(await db.select(db.cachedAnimes).get(), isEmpty);
    },
  );

  test('compte neuf : attendre le delta, conserver les retraits et synchroniser les seuls ajouts', () async {
    final tokens = TokenStorage(
      const FlutterSecureStorage(),
      serverUrl: 'https://test.example',
    );
    addTearDown(tokens.dispose);
    await tokens.save(
      userId: 'u',
      accessToken: 'a',
      refreshToken: 'r',
      deviceId: 'd',
    );
    final session = (await tokens.session)!;
    await FirstRunStore.save(session.databaseFile, 'vf', cards);
    final scheduler = _Scheduler();
    final container = scope([
      accountSessionProvider.overrideWithValue(session),
      syncSchedulerProvider.overrideWithValue(scheduler),
      syncFailureProvider.overrideWith((_) => 'Hors ligne'),
    ]);
    when(scheduler.maintenant).thenAnswer((_) async {});
    await container.read(firstRunLibraryProvider.future);
    expect(await db.select(db.animeStates).get(), isEmpty);
    when(scheduler.maintenant).thenAnswer((_) async {
      await db.animeStateDao.upsert(
        AnimeState(
          animeId: ids.first,
          status: 'dropped',
          updatedAt: date,
          isDeleted: true,
          totalWatchTimeSeconds: 40,
          episodesWatched: 1,
          isFavorite: false,
        ).toCompanion(true),
      );
    });
    container.read(syncFailureProvider.notifier).state = null;
    await container.read(firstRunLibraryProvider.future);
    expect((await db.animeStateDao.getById(ids.first))!.isDeleted, isTrue);
    final pending = await db.syncOutboxDao.pendingBatch();
    expect(pending.map((r) => r.entityKey), unorderedEquals(ids.skip(1)));
    for (final row in pending) {
      expect(row.entityType, OutboxEntityType.animeState);
      expect(jsonDecode(row.payloadJson)['status'], 'completed');
    }
    expect(await db.select(db.watchedSessions).get(), isEmpty);
  });

  test(
    'panne au deuxième ajout : annulation du lot et reprise au démarrage',
    () async {
      await FirstRunStore.save(profile, 'vf', cards);
      await db.customStatement('''
      CREATE TRIGGER panne BEFORE INSERT ON sync_outbox
      WHEN (SELECT count(*) FROM sync_outbox) = 1
      BEGIN SELECT RAISE(ABORT, 'pleine'); END
    ''');
      final overrides = [localOnlyProvider.overrideWithValue(false)];
      await expectLater(
        scope(overrides).read(firstRunLibraryProvider.future),
        throwsA(anything),
      );
      expect(await db.select(db.animeStates).get(), isEmpty);
      expect(await db.syncOutboxDao.pendingBatch(), isEmpty);
      await db.customStatement('DROP TRIGGER panne');
      await scope(overrides).read(firstRunLibraryProvider.future);
      expect(await db.select(db.animeStates).get(), hasLength(5));
      expect(await db.syncOutboxDao.pendingBatch(), hasLength(5));
    },
  );

  test('restauration : rejette un lot partiel, dupliqué ou non portable', () {
    for (final selection in [
      ids.take(2).toList(),
      [...ids, 'anilist:20'],
      [ids.first, ...ids.take(2)],
      [...ids.take(3), 42],
      [...ids.take(3), 'anilist:0'],
    ]) {
      expect(FirstRunStore.selectionIds(selection), isEmpty);
    }
  });
}
