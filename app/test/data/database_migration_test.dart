import 'dart:io';
import 'dart:convert';

import 'package:anima/data/local/database.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'v12 : distingue totaux connus, nombre diffusé et choix du profil',
    () async {
      final dir = await Directory.systemTemp.createTemp('nyanim-totaux-');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/old.db');
      final old = AppDatabase.forTesting(NativeDatabase(file));
      await old.customStatement('DROP TABLE cached_versions');
      await old.customStatement(
        '''INSERT INTO cached_animes(id,canonical_title,status,number_of_episodes,episode_count) VALUES
      ('anilist:1','Inconnu','releasing',8,8), ('anilist:2','Annoncé','releasing',12,8),
      ('anilist:3','Terminé','finished',8,8), ('anilist:4','Corrigé','releasing',8,8)''',
      );
      await old.customStatement(
        'INSERT INTO cached_seasons(anime_id,season_number,episode_count) SELECT id,1,number_of_episodes FROM cached_animes',
      );
      await old.customStatement('PRAGMA user_version=12');
      await old.close();
      SharedPreferences.setMockInitialValues({
        'edits:guest:anime:anilist:4': '{"number_of_episodes":8}',
        'edits:other:anime:anilist:1': '{"number_of_episodes":8}',
      });
      final db = AppDatabase.forTesting(
        NativeDatabase(file),
        profileKey: 'guest',
      );
      addTearDown(db.close);
      final rows = await db.select(db.cachedSeasons).get();
      expect(
        {for (final row in rows) row.animeId: row.episodeCount},
        {'anilist:1': null, 'anilist:2': 12, 'anilist:3': 8, 'anilist:4': 8},
      );
      expect((await db.catalogCacheDao.getCard('anilist:4'))?.episodeCount, 8);
    },
  );
  test(
    'v12 : renouvelle les visuels publics et initialise les versions locales',
    () async {
      final dir = await Directory.systemTemp.createTemp('nyanim-v12-');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/old.db');
      final old = AppDatabase.forTesting(NativeDatabase(file));
      await old.customStatement('DROP TABLE IF EXISTS cached_versions');
      await old.customStatement(
        "INSERT INTO cached_animes(id,canonical_title,artwork_at,number_of_episodes,episode_count) VALUES ('anilist:1','Titre',123,8,8)",
      );
      await old.customStatement('PRAGMA user_version=12');
      await old.close();
      final db = AppDatabase.forTesting(NativeDatabase(file));
      addTearDown(db.close);
      expect((await db.select(db.cachedAnimes).getSingle()).artworkAt, isNull);
      expect(
        (await db.catalogCacheDao.getCard('anilist:1'))?.episodeCount,
        isNull,
      );
      expect((await db.select(db.cachedAnimes).getSingle()).episodeCount, 8);
      expect(
        await db.customSelect('SELECT * FROM cached_versions').get(),
        isEmpty,
      );
    },
  );
  test(
    'v11 : les anciennes fiches ne constituent pas une preuve VOSTFR',
    () async {
      final dir = await Directory.systemTemp.createTemp('nyanim-v11-');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/old.db');
      final old = AppDatabase.forTesting(NativeDatabase(file));
      await old.customStatement('DROP TABLE IF EXISTS vostfr_proofs');
      await old.customStatement(
        "INSERT INTO cached_animes(id,canonical_title) VALUES ('anilist:1','Titre')",
      );
      await old.customStatement('PRAGMA user_version=11');
      await old.close();
      final db = AppDatabase.forTesting(NativeDatabase(file));
      addTearDown(db.close);
      expect(
        await db.customSelect('SELECT * FROM vostfr_proofs').get(),
        isEmpty,
      );
      expect(
        (await db.catalogCacheDao.getCard('anilist:1'))?.displayTitle,
        'Titre',
      );
    },
  );
  test('v9 : les clés du cache et du lot en vol rejoignent le suivi portable, saison spéciale comprise', () async {
    final dir = await Directory.systemTemp.createTemp('nyanim-v9-');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/old.db');
    final old = AppDatabase.forTesting(NativeDatabase(file));
    const anime = '6f8e9ba8-a4c1-437f-9394-3c3965538a44';
    const ep = '1f278dae-bdf3-4222-ab29-4ab057eeb18d';
    const unknown = '453c0dc6-d77c-4e29-aa23-eadc0260ae05';
    await old.customStatement(
      "INSERT INTO cached_animes(id,canonical_title,tmdb_id,media_type,episode_count) VALUES ('$anime','Titre',77,'tv',1)",
    );
    await old.customStatement(
      "INSERT INTO cached_episodes(id,anime_id,season_number,episode_number) VALUES ('$ep','$anime',0,2)",
    );
    for (final id in [anime, unknown]) {
      await old.animeStateDao.upsert(
        AnimeStatesCompanion.insert(
          animeId: id,
          status: 'watching',
          updatedAt: DateTime.utc(2026),
        ),
      );
    }
    await old.customStatement(
      "INSERT INTO episode_progress_table(episode_id,anime_id,progress_seconds,updated_at) VALUES ('$ep','$anime',754,123)",
    );
    await old.syncOutboxDao.enqueue(
      SyncOutboxCompanion.insert(
        entityType: OutboxEntityType.episodeProgress,
        entityKey: ep,
        payloadJson: jsonEncode({
          'anime_id': anime,
          'episode_id': ep,
          'progress_seconds': 754,
        }),
        clientRequestId: 'old-request',
      ),
    );
    await old.syncOutboxDao.stageBatch();
    await old.customStatement('DROP TABLE source_plugins');
    await old.customStatement('DROP TABLE source_aliases');
    await old.customStatement('DROP TABLE watched_sessions');
    await old.customStatement('PRAGMA user_version=9');
    await old.close();
    final db = AppDatabase.forTesting(NativeDatabase(file));
    addTearDown(db.close);
    final row = (await db.syncOutboxDao.stageBatch()).single;
    expect(row.entityKey, 'tmdb:tv:77:s0:e2');
    expect(row.clientRequestId, 'old-request');
    expect(jsonDecode(row.payloadJson), {
      'anime_id': 'tmdb:tv:77',
      'episode_id': row.entityKey,
      'progress_seconds': 754,
    });
    expect(
      (await db.animeStateDao.watchAll().first).map((s) => s.animeId),
      unorderedEquals(['tmdb:tv:77', 'legacy:$unknown']),
    );
    expect(
      (await db.catalogCacheDao.watchContinueWatching().first)
          .single
          .progressSeconds,
      754,
    );
    expect(
      (await db.catalogCacheDao.getAnime('tmdb:tv:77'))?.episodes.single.id,
      row.entityKey,
    );
  });
  for (final version in [1, 2, 3, 4, 5, 6, 7, 8, 9, 10]) {
    test(
      'migration Drift v$version : garde cache et travail local, reprend le delta',
      () async {
        final directory = await Directory.systemTemp.createTemp(
          'anima-migration-',
        );
        addTearDown(() => directory.delete(recursive: true));
        final file = File('${directory.path}/history.sqlite');
        final old = AppDatabase.forTesting(
          NativeDatabase(
            file,
            setup: (db) {
              db.execute('PRAGMA synchronous = OFF');
            },
          ),
        );
        try {
          await old.syncOutboxDao.writeCursor(99);
          await old.syncOutboxDao.enqueue(
            SyncOutboxCompanion.insert(
              entityType: OutboxEntityType.episodeProgress,
              entityKey: 'episode',
              payloadJson: '{}',
              clientRequestId: 'old-request',
            ),
          );
          await old.episodeProgressDao.upsert(
            EpisodeProgressTableCompanion.insert(
              episodeId: 'episode',
              animeId: 'anime',
              updatedAt: DateTime.utc(2026),
            ),
          );
          await old.customStatement(
            "INSERT INTO cached_animes (id, canonical_title) VALUES ('anime', 'Titre')",
          );
          for (final column in [
            'synopsis_fr',
            'banner_pixels',
            'artwork_at',
            'studios_csv',
            if (version < 10) 'uhd_banner_url',
            if (version < 10) 'duration_minutes',
            if (version < 8) 'media_type',
          ]) {
            await old.customStatement(
              'ALTER TABLE cached_animes DROP COLUMN $column',
            );
          }
          await old.customStatement(
            'ALTER TABLE cached_home_sections DROP COLUMN episode_numbers_json',
          );
          await old.customStatement(
            "INSERT INTO cached_home_sections (key,title,anime_ids_csv) VALUES ('top_month','Top','anime')",
          );
          // La v6 simule une migration interrompue après l'ajout de la colonne.
          if (version < 6) {
            await old.customStatement(
              'ALTER TABLE sync_cursor DROP COLUMN pending_batch_end',
            );
          }
          if (version < 5) {
            for (final column in [
              'title_english',
              'title_native',
              'season_name',
              'external_popularity',
              'vote_count',
              'tagline',
              'homepage',
              'in_production',
              'original_language',
              'origin_country_csv',
              'languages_csv',
              'number_of_episodes',
              'number_of_seasons',
              'episode_run_time_csv',
              'tmdb_type',
              'last_air_date',
              'next_airing_at',
              'networks_csv',
              'created_by_csv',
              'tmdb_id',
            ]) {
              await old.customStatement(
                'ALTER TABLE cached_animes DROP COLUMN $column',
              );
            }
            for (final column in [
              'title_fr',
              'still_image_url',
              'synopsis',
              'overview',
              'overview_fr',
              'tmdb_vote_average',
              'tmdb_vote_count',
            ]) {
              await old.customStatement(
                'ALTER TABLE cached_episodes DROP COLUMN $column',
              );
            }
          }
          if (version < 6) {
            await old.customStatement(
              'ALTER TABLE cached_animes DROP COLUMN title_fr',
            );
          }
          if (version < 4) {
            await old.customStatement(
              'ALTER TABLE cached_animes DROP COLUMN logo_image_url',
            );
          }
          if (version < 3) {
            await old.customStatement('DROP TABLE cached_seasons');
            await old.customStatement(
              'ALTER TABLE cached_episodes DROP COLUMN air_date',
            );
          }
          if (version == 1) {
            await old.customStatement('DROP TABLE cached_animes');
            await old.customStatement('DROP TABLE cached_episodes');
            await old.customStatement('DROP TABLE cached_home_sections');
          }
          if (version < 10) {
            await old.customStatement('DROP TABLE source_plugins');
            await old.customStatement('DROP TABLE source_aliases');
            await old.customStatement('DROP TABLE watched_sessions');
          }
          await old.customStatement('PRAGMA user_version = $version');
        } finally {
          await old.close();
        }

        final db = AppDatabase.forTesting(NativeDatabase(file));
        try {
          expect(
            await db.syncOutboxDao.readCursor(),
            version == 10 ? 99 : null,
          );
          if (version == 10) {
            final section =
                (await db.catalogCacheDao.watchHomeSections().first).single;
            expect(section.episodeNumbers, isEmpty);
            expect(section.items.single.displayTitle, 'Titre');
          }
          expect(
            (await db.syncOutboxDao.stageBatch()).single.entityKey,
            'episode',
          );
          expect(
            await db.episodeProgressDao.getByEpisode('episode'),
            isNotNull,
          );
          final cache = await db.select(db.cachedAnimes).get();
          if (version > 1) {
            expect(cache.single.canonicalTitle, 'Titre');
          } else {
            expect(cache, isEmpty);
          }
          expect(await db.select(db.cachedEpisodes).get(), isEmpty);
        } finally {
          await db.close();
        }
      },
    );
  }
}
