import 'dart:io';
import 'dart:convert';

import 'package:anima/data/local/daos/catalog_cache_dao.dart';
import 'package:anima/data/local/database.dart';
import 'package:anima/data/sources/local_edits.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Edits extends Fake with LocalEdits {
  _Edits(this.cache);

  @override
  final CatalogCacheDao cache;
  @override
  String get profileKey => 'mon profil';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  group('v13 → v14', () {
    const film = 'anilist:21875';
    const tmdb = 'tmdb:movie:445030';
    const title = 'No Game No Life Zero';
    const flame = 'https://image.tmdb.org/t/p/original/flame.jpg';
    const cover =
        'https://s4.anilist.co/file/anilistcdn/media/anime/cover/21875.jpg';
    const banner =
        'https://s4.anilist.co/file/anilistcdn/media/anime/banner/21875.jpg';
    late AppDatabase old;
    late File file;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      final dir = await Directory.systemTemp.createTemp('nyanim-v13-');
      addTearDown(() => dir.delete(recursive: true));
      file = File('${dir.path}/old.db');
      old = AppDatabase.forTesting(NativeDatabase(file));
      addTearDown(old.close);
      await old.customStatement(
        '''INSERT INTO cached_animes
        (id,canonical_title,title_romaji,title_fr,synopsis,synopsis_fr,cover_image_url,
         banner_image_url,uhd_banner_url,banner_pixels,logo_image_url,artwork_at,episode_count)
        VALUES ('$film','$title','$title','Flame','Original','Résumé de Flame','$flame',
                '$flame','$flame',8294400,'logo',123,1),
               ('$tmdb','Flame','$title','Flame','Original','Résumé de Flame','$cover',
                '$banner',NULL,NULL,'logo',123,1),
               ('api:a:local','Local',NULL,'Privé',NULL,NULL,NULL,NULL,NULL,NULL,'logo',123,0)''',
      );
      await old.customStatement(
        '''INSERT INTO cached_episodes
        (id,anime_id,season_number,episode_number,title,title_fr,overview_fr,
         still_image_url,thumbnail_url,duration_seconds) VALUES
        ('$film:s1:e1','$film',1,1,'Début','Flame','Résumé de Flame','$flame','$flame',6400),
        ('opaque','$tmdb',1,1,'Flame','Flame','Résumé de Flame','$flame',NULL,6400)''',
      );
    });

    Future<AppDatabase> upgrade() async {
      await old.customStatement('PRAGMA user_version=13');
      await old.close();
      final db = AppDatabase.forTesting(
        NativeDatabase(file),
        profileKey: 'mon profil',
      );
      addTearDown(db.close);
      return db;
    }

    test('retire les enrichissements erronés sans perdre la bibliothèque ni la reprise', () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('edits:autre:anime:$film', '{"title":"Flame"}');
      await prefs.setString('edits:mon%20profil:episode:opaque', 'illisible');
      await old.customStatement(
        "INSERT INTO anime_states(anime_id,status,updated_at) VALUES ('$film','watching',123)",
      );
      await old.customStatement(
        "INSERT INTO episode_progress_table(episode_id,anime_id,progress_seconds,updated_at) VALUES ('$film:s1:e1','$film',754,123)",
      );
      final db = await upgrade();
      final cache = CatalogCacheDao(db, french: () => true);
      final library = await cache.watchLibraryCards().first;
      expect(library[film]?.displayTitle, title);
      final resume = (await cache.watchContinueWatching().first).single;
      expect(resume.progressSeconds, 754);
      expect(resume.durationSeconds, 6400);
      expect(resume.episodeTitle, 'Début');
      expect(resume.thumbnailUrl, isNull);
      expect(resume.bannerImageUrl, isNull);
      expect(resume.coverImageUrl, isNull);
      for (final id in [film, tmdb]) {
        final anime = (await cache.getAnime(id))!;
        expect(anime.canonicalTitle, title);
        expect(anime.titleFr, isNull);
        expect(anime.synopsis, 'Original');
        expect(anime.logoImageUrl, isNull);
        expect(anime.episodes.single.titleFr, isNull);
        expect(anime.episodes.single.overviewFr, isNull);
        expect(anime.episodes.single.stillImageUrl, isNull);
        final row = await db.managers.cachedAnimes
            .filter((a) => a.id(id))
            .getSingle();
        expect(row.artworkAt, isNull);
        expect(row.logoImageUrl, isNull);
        expect(row.uhdBannerUrl, isNull);
        expect(row.bannerPixels, isNull);
      }
      final portable = (await cache.getAnime(tmdb))!;
      expect(portable.coverImageUrl, cover);
      expect(portable.bannerImageUrl, banner);
      expect(portable.episodes.single.title, isNull);
      expect((await cache.getCard('api:a:local'))?.titleFr, 'Privé');
      expect(
        (await db.customSelect('PRAGMA user_version').getSingle()).read<int>(
          'user_version',
        ),
        14,
      );
    });

    test('préserve les choix du profil et assainit les originaux avant restauration', () async {
      final edits = _Edits(old.catalogCacheDao);
      await edits.setAnimeOverride(
        film,
        title: 'Mon film',
        synopsis: 'Mon résumé',
        coverPath: 'affiche',
        bannerPath: 'fond',
        logoPath: 'logo choisi',
      );
      await edits.setAnimeOverride(tmdb, coverPath: 'autre affiche');
      await edits.setEpisodeOverride(
        'opaque',
        animeId: tmdb,
        title: 'Mon épisode',
        synopsis: 'Mon texte',
        stillPath: 'capture',
        durationMinutes: 45,
      );
      final db = await upgrade();
      final cache = CatalogCacheDao(db, french: () => true);
      final repo = _Edits(cache);
      final card = (await cache.getCard(film))!;
      expect(card.displayTitle, 'Mon film');
      expect(card.synopsis, 'Mon résumé');
      expect(card.coverImageUrl, 'affiche');
      expect(card.bannerImageUrl, 'fond');
      expect(card.logoImageUrl, 'logo choisi');
      expect(card.bannerUhd, isFalse);
      final ep = (await cache.getAnime(tmdb))!.episodes.single;
      expect(ep.titleFr, 'Mon épisode');
      expect(ep.overviewFr, 'Mon texte');
      expect(ep.stillImageUrl, 'capture');
      expect(
        (await repo.getAnimeArtwork(film)).valueOrNull!.defaultBannerImageUrl,
        isNull,
      );
      expect(
        (await repo.getEpisodeArtwork('opaque'))
            .valueOrNull!
            .defaultStillImageUrl,
        isNull,
      );
      expect(
        (await repo.setAnimeOverride(film, reset: ['banner_image_url'])).isOk,
        isTrue,
      );
      expect((await cache.getCard(film))?.bannerImageUrl, isNull);
      expect((await cache.getCard(film))?.logoImageUrl, 'logo choisi');
      expect((await repo.clearAnimeOverride(film)).isOk, isTrue);
      expect((await repo.clearAnimeOverride(tmdb)).isOk, isTrue);
      expect(
        (await repo.clearEpisodeOverride('opaque', animeId: tmdb)).isOk,
        isTrue,
      );
      final restored = (await db.managers.cachedAnimes
          .filter((a) => a.id(film))
          .getSingle());
      expect(restored.canonicalTitle, title);
      expect(restored.titleFr, isNull);
      expect(restored.synopsis, 'Original');
      expect(restored.synopsisFr, isNull);
      expect(restored.coverImageUrl, isNull);
      expect(restored.uhdBannerUrl, isNull);
      expect(restored.bannerPixels, isNull);
      expect(restored.logoImageUrl, isNull);
      final portable = (await cache.getAnime(tmdb))!;
      expect(portable.coverImageUrl, cover);
      expect(portable.episodes.single.title, isNull);
      expect(portable.episodes.single.titleFr, isNull);
      expect(portable.episodes.single.overviewFr, isNull);
      expect(portable.episodes.single.stillImageUrl, isNull);
      expect(portable.episodes.single.durationSeconds, 6400);
    });

    test('invalide les références API publiques, garde Nyaa et les fiches privées', () async {
      await old.customStatement(
        "INSERT INTO source_aliases VALUES ('a','$tmdb:s1:e1','api:a:ep')",
      );
      for (final id in [film, tmdb, 'api:a:local']) {
        for (final source in ['nyaa', 'a@https://instance']) {
          await old.customStatement(
            "INSERT INTO cached_versions(source,anime_id,episode_id,target,candidates,checked_at) VALUES ('$source','$id','ep','target','[]',123)",
          );
          await old.customStatement(
            "INSERT INTO vostfr_proofs(source,anime_id,episode_id,checked_at) VALUES ('$source','$id','',123)",
          );
        }
      }
      final db = await upgrade();
      expect(await db.select(db.sourceAliases).get(), isEmpty);
      for (final table in ['cached_versions', 'vostfr_proofs']) {
        final rows = await db
            .customSelect("SELECT anime_id FROM $table WHERE source != 'nyaa'")
            .get();
        expect(rows.single.read<String>('anime_id'), 'api:a:local');
        expect(
          await db
              .customSelect("SELECT * FROM $table WHERE source = 'nyaa'")
              .get(),
          hasLength(3),
        );
      }
    });
  });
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
