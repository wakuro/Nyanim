import 'dart:convert';

import 'package:anima/core/di/providers.dart';
import 'package:anima/data/local/database.dart';
import 'package:anima/domain/entities/anime.dart';
import 'package:anima/domain/entities/user_anime_state.dart';
import 'package:anima/domain/repositories/sync_repository.dart';
import 'package:anima/features/catalog/catalog_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;
  late ProviderContainer container;
  late SyncRepository repo;
  const id = 'anime';

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    db = AppDatabase.inMemory();
    container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        localOnlyProvider.overrideWithValue(false),
      ],
    );
    repo = container.read(syncRepositoryProvider);
    addTearDown(() async {
      container.dispose();
      await db.close();
    });
  });

  test(
    'statut et favori sans abonnement : chaque geste conserve le précédent',
    () async {
      await repo.upsertAnimeState(
        UserAnimeState(
          animeId: id,
          status: WatchStatus.watching,
          totalWatchTimeSeconds: 100,
          episodesWatched: 3,
          notes: 'à reprendre',
          updatedAt: DateTime.utc(2025),
        ),
      );
      await container.read(setWatchStatusProvider)(id, WatchStatus.completed);
      await container.read(toggleFavoriteProvider)(id);
      final row = (await db.animeStateDao.getById(id))!;
      expect(row.status, 'completed');
      expect(row.completedAt, isNotNull);
      expect(row.isFavorite, isTrue);
      expect(row.totalWatchTimeSeconds, 100);
      expect(row.episodesWatched, 3);
      expect(row.notes, 'à reprendre');
      final last = (await db.syncOutboxDao.pendingBatch()).last;
      expect(jsonDecode(last.payloadJson)['is_favorite'], isTrue);
    },
  );

  Future<LibraryChange> add() async =>
      (await container.read(addToLibraryProvider)(id)).valueOrNull!;

  test('deux ajouts concurrents hors ligne : une seule écriture, annulable une fois', () async {
    final results = await Future.wait([
      container.read(addToLibraryProvider)(id),
      container.read(addToLibraryProvider)(id),
    ]);
    final change = results.singleWhere((r) => r.isOk).valueOrNull!;
    expect((await db.animeStateDao.getById(id))!.status, 'plan_to_watch');
    expect(await db.syncOutboxDao.pendingBatch(), hasLength(1));
    expect((await change.undo!()).isOk, isTrue);
    expect((await change.undo!()).isErr, isTrue);
    expect((await db.animeStateDao.getById(id))!.isDeleted, isTrue);
    expect(await repo.watchAnimeStates().first, isEmpty);
    final batch = await db.syncOutboxDao.pendingBatch();
    expect(batch, hasLength(2));
    expect(jsonDecode(batch.last.payloadJson)['is_deleted'], isTrue);
  });

  test(
    'un état supprimé est absent puis restauré tel quel à l’annulation',
    () async {
      await repo.upsertAnimeState(
        UserAnimeState(
          animeId: id,
          status: WatchStatus.dropped,
          isFavorite: true,
          isDeleted: true,
          totalWatchTimeSeconds: 100,
          episodesWatched: 3,
          updatedAt: DateTime.utc(2025),
        ),
      );
      final change = await add();
      expect(change.state.isFavorite, isFalse);
      expect(change.state.isDeleted, isFalse);
      expect((await change.undo!()).isOk, isTrue);
      final row = (await db.animeStateDao.getById(id))!;
      expect(row.isDeleted, isTrue);
      expect(row.isFavorite, isTrue);
      expect(row.status, 'dropped');
      expect(row.episodesWatched, 3);
    },
  );

  for (final edit in [
    'statut',
    'favori',
    'progression',
    'retour au même statut',
    'aller-retour du favori',
    'activité de lecture',
  ]) {
    test('annulation refusée après : $edit', () async {
      final change = await add();
      switch (edit) {
        case 'aller-retour du favori':
          await container.read(toggleFavoriteProvider)(id);
          await container.read(toggleFavoriteProvider)(id);
        case 'activité de lecture':
          await repo.pushWatchSession(
            animeId: id,
            clientSessionId: 'session',
            startedAt: DateTime.now(),
            watchedSeconds: 30,
          );
        case 'favori':
          await container.read(toggleFavoriteProvider)(id);
        case 'progression':
          await repo.upsertEpisodeProgress(
            UserEpisodeProgress(
              animeId: id,
              episodeId: 'e',
              progressSeconds: 45,
              updatedAt: DateTime.now(),
            ),
          );
        default:
          await container.read(setWatchStatusProvider)(
            id,
            WatchStatus.watching,
          );
          if (edit != 'statut') {
            await container.read(setWatchStatusProvider)(
              id,
              WatchStatus.planToWatch,
            );
          }
      }
      final before = await db.animeStateDao.getById(id);
      final batch = await db.syncOutboxDao.pendingBatch();
      expect((await change.undo!()).isErr, isTrue);
      expect(await db.animeStateDao.getById(id), before);
      expect(await db.syncOutboxDao.pendingBatch(), batch);
    });
  }

  test(
    'une ligne modifiée hors du dépôt avec le même horodatage est protégée',
    () async {
      final change = await add();
      final row = (await db.animeStateDao.getById(id))!;
      await db.animeStateDao.upsert(
        row.copyWith(episodesWatched: 1).toCompanion(false),
      );
      expect((await change.undo!()).isErr, isTrue);
      expect((await db.animeStateDao.getById(id))!.episodesWatched, 1);
      expect(await db.syncOutboxDao.pendingBatch(), hasLength(1));
    },
  );

  test(
    'une progression préexistante et un autre titre ne bloquent pas Annuler',
    () async {
      await repo.upsertEpisodeProgress(
        UserEpisodeProgress(
          animeId: id,
          episodeId: 'e',
          progressSeconds: 45,
          updatedAt: DateTime.utc(2025),
        ),
      );
      final change = await add();
      await container.read(toggleFavoriteProvider)('autre');
      expect((await change.undo!()).isOk, isTrue);
      expect(
        (await db.episodeProgressDao.getByEpisode('e'))!.progressSeconds,
        45,
      );
      expect((await db.animeStateDao.getById('autre'))!.isFavorite, isTrue);
    },
  );

  test('échec de l’outbox : pas d’état partiel, réessai possible', () async {
    await db.customStatement(
      "CREATE TRIGGER panne BEFORE INSERT ON sync_outbox BEGIN SELECT RAISE(ABORT, 'pleine'); END",
    );
    expect((await container.read(addToLibraryProvider)(id)).isErr, isTrue);
    expect(await db.animeStateDao.getById(id), isNull);
    await db.customStatement('DROP TRIGGER panne');
    expect((await add()).state.status, WatchStatus.planToWatch);
  });

  test(
    'après changement de compte, l’ancienne annulation ne peut plus écrire',
    () async {
      final storage = container.read(tokenStorageProvider);
      Future<void> connect(String user) async {
        await storage.save(
          userId: user,
          deviceId: 'd',
          accessToken: 'a',
          refreshToken: 'r',
        );
      }

      await connect('a');
      final first = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          accountSessionProvider.overrideWithValue(await storage.session),
        ],
      );
      addTearDown(first.dispose);
      final change = (await first.read(addToLibraryProvider)(id)).valueOrNull!;
      await connect('b');
      expect((await change.undo!()).isErr, isTrue);
      expect((await first.read(toggleFavoriteProvider)(id)).isErr, isTrue);
      expect((await db.animeStateDao.getById(id))!.isDeleted, isFalse);
      expect(await db.syncOutboxDao.pendingBatch(), hasLength(1));
    },
  );
}
