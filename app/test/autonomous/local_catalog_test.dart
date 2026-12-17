import 'dart:async';
import 'dart:io' show HttpDate;

import 'package:anima/core/di/providers.dart';
import 'package:anima/data/local/daos/catalog_cache_dao.dart';
import 'package:anima/data/local/database.dart';
import 'package:anima/data/sources/plugins.dart';
import 'package:anima/data/sources/metadata.dart';
import 'package:anima/data/sources/local_catalog.dart';
import 'package:anima/data/sources/nyaa.dart';
import 'package:anima/domain/entities/anime.dart';
import 'package:anima/domain/entities/episode.dart';
import 'package:anima/domain/entities/simulcast_entry.dart';
import 'package:anima/domain/entities/user.dart';
import 'package:anima/domain/repositories/catalog_repository.dart';
import 'package:anima/features/catalog/catalog_controller.dart';
import 'package:anima/features/catalog/similar_films.dart';
import 'package:anima/features/home/home_controller.dart';
import 'package:anima/features/player/player_controller.dart';
import 'package:anima/main.dart';
import 'package:drift/drift.dart' show Value;
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Metadata extends Mock implements MetadataClient {}

class _Nyaa extends Mock implements NyaaClient {
  @override
  Future<Set<String>> availableProgressive(
    List<AnimeCard> cards,
    Future<BroadcastNumbering?> Function(String) numbering, {
    required Future<void> Function(Set<String>) onPartial,
    bool interactive = false,
  }) async {
    final found = await available(cards, numbering);
    await onPartial(found);
    return found;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ProviderContainer app;
  late AppDatabase db;
  late _Metadata metadata;
  late _Nyaa nyaa;
  var french = false;
  final traffic = <String>[];
  const card = AnimeCard(
    id: 'anilist:1',
    canonicalTitle: 'Exemple',
    kind: 'tv',
    status: 'finished',
  );
  const episode = Episode(
    id: 'anilist:1:s1:e1',
    seasonNumber: 1,
    episodeNumber: 1,
  );
  const anime = Anime(
    id: 'anilist:1',
    canonicalTitle: 'Exemple',
    kind: 'tv',
    status: 'finished',
    episodes: [episode],
  );
  setUpAll(() {
    registerFallbackValue((String id) async => null as BroadcastNumbering?);
    registerFallbackValue(const HomeSection(key: '', title: ''));
    registerFallbackValue(anime);
    registerFallbackValue(episode);
    registerFallbackValue(const Preferences());
  });
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    db = AppDatabase.inMemory(profileKey: guestDatabaseFile);
    french = false;
    addTearDown(db.close);
    metadata = _Metadata();
    when(() => metadata.isAnimation(any())).thenAnswer(
      (inv) async => const [
        'tmdb:movie:77',
        'tmdb:tv:77',
      ].contains(inv.positionalArguments.single),
    );
    nyaa = _Nyaa();
    app = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        catalogCacheDaoProvider.overrideWithValue(
          CatalogCacheDao(db, french: () => french),
        ),
        metadataProvider.overrideWithValue(metadata),
        nyaaProvider.overrideWithValue(nyaa),
      ],
    );
    addTearDown(app.dispose);
    app
        .read(apiClientProvider)
        .dio
        .interceptors
        .add(
          InterceptorsWrapper(
            onRequest: (request, handler) {
              traffic.add(request.path);
              handler.reject(DioException(requestOptions: request));
            },
          ),
        );
    when(() => metadata.home()).thenAnswer(
      (_) async => [
        const HomeSection(key: 'top_month', title: 'Top', items: [card]),
      ],
    );
    when(() => metadata.detail(card.id)).thenAnswer((_) async => anime);
    when(() => metadata.search('Exemple')).thenAnswer((_) async => [card]);
    when(() => metadata.schedule()).thenAnswer((_) async => []);
    when(() => nyaa.available(any(), any())).thenAnswer(
      (inv) async => (inv.positionalArguments.first as List<AnimeCard>)
          .map((c) => c.id)
          .toSet(),
    );
  });
  tearDown(() {
    expect(traffic, isEmpty);
  });
  test('un goût restauré hors des affiches embarquées retrouve son titre, même un échec réseau ne supprime pas sa clé', () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList('local.taste.$guestDatabaseFile', [
      '+anilist:1',
      '+anilist:2',
      '-anilist:3',
    ]);
    final catalog = app.read(catalogRepositoryProvider);
    final taste = (await catalog.getTaste()).valueOrNull!;
    expect(taste.loved.first.displayTitle, 'Exemple');
    expect(taste.loved.last.id, 'anilist:2');
    expect(taste.disliked.single.id, 'anilist:3');
    expect(await (catalog as LocalCatalog).confirmedIds(), isEmpty);
  });
  LocalCatalog desktop({NyaaClient? client}) {
    final base = app.read(catalogRepositoryProvider) as LocalCatalog;
    return LocalCatalog(
      profileKey: base.profileKey,
      cache: base.cache,
      store: base.store,
      accounts: base.accounts,
      metadata: metadata,
      nyaa: client ?? nyaa,
      settings: base.settings,
      sync: base.sync,
      localPlayback: true,
    );
  }

  test(
    'le compteur cumule les saisons sans déplacer la reprise locale',
    () async {
      final catalog = desktop();
      const first = AnimeCard(
        id: 'anilist:154587',
        canonicalTitle: 'Frieren',
        kind: 'tv',
        status: 'finished',
        episodeCount: 28,
      );
      const second = AnimeCard(
        id: 'anilist:182255',
        canonicalTitle: 'Frieren 2',
        kind: 'tv',
        status: 'finished',
        episodeCount: 10,
      );
      await catalog.cache.upsertCards([first, second]);
      for (final id in [first.id, second.id]) {
        await db.episodeProgressDao.upsert(
          EpisodeProgressTableCompanion.insert(
            episodeId: '$id:s1:e1',
            animeId: id,
            isCompleted: const Value(true),
            updatedAt: DateTime.now(),
          ),
        );
      }
      final progress = (await catalog.viewing())[second.id]!;
      expect(progress.next, 2);
      expect(progress.label(second), '2/38 ép. · 5,3 %');
    },
  );

  EpisodeSources versions(String lang, {List<String> flags = const []}) =>
      EpisodeSources(
        episodeId: episode.id,
        ranked: [
          EpisodeSource(
            id: 'nyaa:$lang',
            infoHash: lang,
            magnetUri: 'magnet:$lang',
            resolution: '1080p',
            videoCodec: 'avc',
            audioCodec: 'aac',
            languageKind: lang,
            sourcePlatform: 'nyaa',
            flags: flags,
            sizeBytes: 2,
            seeders: 1,
            leechers: 1,
          ),
        ],
      );
  test(
    'les lots anciens sans convention de numérotation sont résolus à nouveau',
    () async {
      final catalog = desktop();
      when(() => metadata.numbering(any())).thenAnswer((_) async => null);
      var legacy = true;
      when(() => nyaa.sources(any(), any(), any(), numbering: null)).thenAnswer(
        (_) async =>
            versions('vostfr', flags: ['batch', if (!legacy) 'absolute_batch']),
      );
      expect(await catalog.warmEpisode(anime, episode), 1);
      legacy = false;
      expect(await catalog.cachedSourceCount(card.id, episode.id), isNull);
      expect(await catalog.warmEpisode(anime, episode), 1);
      expect(await catalog.cachedSourceCount(card.id, episode.id), 1);
    },
  );
  test(
    'une publication VOSTFR remplace immédiatement la VF seule en cache',
    () async {
      final catalog = desktop();
      await catalog.cache.upsertAnime(anime);
      var lang = 'vf';
      when(() => metadata.numbering(any())).thenAnswer((_) async => null);
      when(() => nyaa.sources(any(), any(), any(), numbering: null))
          .thenAnswer((_) async => versions(lang));
      expect(await catalog.warmEpisode(anime, episode), 1);
      lang = 'vostfr';
      final latest = HomeSection(
        key: 'latest_episodes',
        title: 'Sorties',
        items: [card],
        episodeNumbers: {card.id: 1},
        airedAt: {card.id: DateTime.now().toUtc()},
      );
      when(() => metadata.home()).thenAnswer((_) async => [latest]);
      when(() => nyaa.published(any(), any())).thenAnswer((_) async => latest);
      await catalog.refreshHome();
      expect(
        (await catalog.getEpisodeSources(episode.id))
            .valueOrNull
            ?.defaultSource
            ?.languageKind,
        'vostfr',
      );
    },
  );
  test('une instance lente ne bloque pas une VOSTFR déjà résolue', () async {
    final catalog = desktop();
    await catalog.cache.upsertAnime(anime);
    when(() => metadata.numbering(any())).thenAnswer((_) async => null);
    when(() => nyaa.sources(any(), any(), any(), numbering: null))
        .thenAnswer((_) async => versions('vostfr'));
    expect(await catalog.warmEpisode(anime, episode), 1);
    final gate = Completer<EpisodeReference?>();
    when(() => metadata.reference(episode.id)).thenAnswer((_) => gate.future);
    await catalog.store.save(SourcePlugin.api('https://perso.example'));
    final loading = catalog.warmEpisode(anime, episode);
    final update = Completer<EpisodeSources>();
    try {
      expect(await catalog.cachedSourceCount(card.id, episode.id), 1);
      final result = await catalog
          .getEpisodeSources(episode.id, onUpdated: update.complete)
          .timeout(const Duration(seconds: 1));
      expect(result.valueOrNull?.defaultSource?.languageKind, 'vostfr');
    } finally {
      gate.complete(null);
      await loading;
    }
    expect(
      (await update.future.timeout(const Duration(seconds: 2))).totalSources,
      1,
    );
    verify(() => metadata.reference(episode.id)).called(1);
  });
  test(
    'fermer le profil pendant la résolution abandonne les résultats tardifs',
    () async {
      final catalog = desktop();
      final pending = Completer<EpisodeSources>();
      final called = Completer<void>();
      when(() => metadata.numbering(any())).thenAnswer((_) async => null);
      when(() => nyaa.sources(any(), any(), any(), numbering: null))
          .thenAnswer((_) {
            called.complete();
            return pending.future;
          });
      final loading = catalog.warmEpisode(anime, episode);
      await called.future;
      await db.close();
      pending.complete(versions('vostfr'));
      expect(await loading, isNull);
    },
  );
  test(
    'une lecture en cache sans abonnement ne lance pas de complément orphelin',
    () async {
      final catalog = desktop();
      await catalog.cache.upsertAnime(anime);
      when(() => metadata.numbering(any())).thenAnswer((_) async => null);
      when(() => nyaa.sources(any(), any(), any(), numbering: null))
          .thenAnswer((_) async => versions('vostfr'));
      await catalog.warmEpisode(anime, episode);
      await catalog.store.save(SourcePlugin.api('https://perso.example'));
      when(() => metadata.reference(episode.id)).thenAnswer((_) async => null);
      final result = await catalog.getEpisodeSources(episode.id);
      expect(result.valueOrNull?.totalSources, 1);
      await pumpEventQueue();
      verifyNever(() => metadata.reference(episode.id));
    },
  );
  test('le lecteur reçoit la VF tardive après la VOSTFR en cache', () async {
    final catalog = desktop();
    await catalog.cache.upsertAnime(anime);
    when(() => metadata.numbering(any())).thenAnswer((_) async => null);
    when(() => nyaa.sources(any(), any(), any(), numbering: null))
        .thenAnswer((_) async => versions('vostfr'));
    await catalog.warmEpisode(anime, episode);
    final api = SourcePlugin.api('https://perso.example');
    await catalog.store.save(api);
    const raw = 'acade1ff-be51-4037-9f52-de3b4ea292bf';
    when(() => metadata.reference(episode.id))
        .thenAnswer((_) async => (tmdb: 77, type: 'tv', season: 1, episode: 1));
    await db
        .into(db.sourceAliases)
        .insert(
          SourceAliasesCompanion.insert(
            instance: api.id,
            portable: 'tmdb:tv:77:s1:e1',
            sourceId: 'api:${api.id}:$raw',
          ),
        );
    final gate = Completer<void>();
    final client = await catalog.accounts.client(api);
    client.dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) async {
          await gate.future;
          handler.resolve(
            Response(
              requestOptions: request,
              statusCode: 200,
              data: {
                'episode_id': raw,
                'default_source': {
                  'id': raw,
                  'info_hash': 'b' * 40,
                  'magnet_uri': '',
                  'resolution': '1080p',
                  'video_codec': 'avc',
                  'audio_codec': 'aac',
                  'language_kind': 'vf',
                  'source_platform': 'web',
                  'size_bytes': 15000,
                  'seeders': 4,
                  'leechers': 1,
                },
              },
            ),
          );
        },
      ),
    );
    final player = ProviderContainer(
      overrides: [catalogRepositoryProvider.overrideWithValue(catalog)],
    );
    addTearDown(player.dispose);
    final provider = episodeSourcesProvider(episode.id);
    final updated = Completer<EpisodeSources>();
    player.listen(provider, (_, next) {
      if (next.valueOrNull?.totalSources == 2 && !updated.isCompleted) {
        updated.complete(next.requireValue);
      }
    });
    final first = await player
        .read(provider.future)
        .timeout(const Duration(seconds: 2));
    expect(first.totalSources, 1);
    gate.complete();
    final all = await updated.future.timeout(const Duration(seconds: 2));
    expect(all.defaultSource?.id, first.defaultSource?.id);
    expect(all.ranked.map((s) => s.languageKind), ['vostfr', 'vf']);
  });
  test('annuler un vu prime sur l’ancien statut terminé', () async {
    final catalog = desktop();
    final now = DateTime.now().toUtc();
    await db.animeStateDao.upsert(
      AnimeStatesCompanion.insert(
        animeId: card.id,
        status: 'completed',
        episodesWatched: const Value(1),
        updatedAt: now,
      ),
    );
    expect((await catalog.viewing())[card.id]!.hide(card), isTrue);
    await db.episodeProgressDao.upsert(
      EpisodeProgressTableCompanion.insert(
        episodeId: episode.id,
        animeId: card.id,
        isDeleted: const Value(true),
        updatedAt: now,
      ),
    );
    expect((await catalog.viewing())[card.id]!.hide(card), isFalse);
  });
  test('la reprise et À suivre basculent ensemble au signal de fin', () async {
    final catalog = desktop();
    await catalog.cache.upsertAnime(anime);
    final now = DateTime.now().toUtc();
    final calendar = HomeSection(
      key: '_airings',
      title: 'Diffusions',
      items: [card],
      episodeNumbers: {card.id: 2},
      airedAt: {card.id: now},
    );
    for (final (seconds, finished) in [(93, false), (87, true)]) {
      await db.episodeProgressDao.upsert(
        EpisodeProgressTableCompanion.insert(
          episodeId: episode.id,
          animeId: card.id,
          updatedAt: now,
          progressSeconds: Value(seconds),
          isCompleted: Value(finished),
          durationSeconds: const Value(100),
        ),
      );
      expect((await catalog.viewing())[card.id]!.count, finished ? 1 : 0);
      expect((await catalog.watchContinueWatching().first).isEmpty, finished);
      expect(
        (await catalog.cache.watchNextEpisodes(calendar).first).map(
          (e) => e.episodeNumber,
        ),
        finished ? [2] : <int>[],
      );
    }
  });
  test(
    'après lecture, une œuvre proche et inédite avec un premier épisode VOSTFR',
    () async {
      final catalog = desktop();
      final now = DateTime.now().toUtc();
      final cards = [
        for (var i = 1; i <= 7; i++)
          AnimeCard(
            id: 'anilist:$i',
            canonicalTitle: 'Titre $i',
            kind: 'tv',
            status: 'finished',
            genres: i == 2
                ? ['Animation', 'Action']
                : i == 3
                ? ['Animation', 'Sport']
                : ['Animation', 'Action', 'Fantasy'],
          ),
      ];
      await catalog.cache.upsertCards(cards);
      for (final c in cards) {
        await db
            .into(db.vostfrProofs)
            .insert(
              VostfrProof(
                source: 'nyaa',
                animeId: c.id,
                episodeId: '${c.id}:s1:e${c == cards[3] ? 2 : 1}',
                checkedAt: now,
              ),
            );
      }
      await db.episodeProgressDao.upsert(
        EpisodeProgressTableCompanion.insert(
          episodeId: 'anilist:5:s1:e1',
          animeId: 'anilist:5',
          updatedAt: now,
          isCompleted: const Value(true),
        ),
      );
      await catalog.setTaste(lovedIds: [], dislikedIds: ['anilist:6']);
      expect(
        (await catalog.similarPremiere(card.id))?.episodeId,
        'anilist:7:s1:e1',
      );
      await db.episodeProgressDao.upsert(
        EpisodeProgressTableCompanion.insert(
          episodeId: 'anilist:7:s1:e1',
          animeId: 'anilist:7',
          updatedAt: now,
          progressSeconds: const Value(13),
        ),
      );
      expect(
        (await catalog.similarPremiere(card.id))?.episodeId,
        'anilist:2:s1:e1',
      );
      await catalog.store.save(SourcePlugin.nyaa().change(enabled: false));
      expect(await catalog.similarPremiere(card.id), isNull);
    },
  );
  group('films similaires', () {
    const film = Anime(
      id: 'anilist:1',
      tmdbId: 101,
      canonicalTitle: 'Film ouvert',
      titleRomaji: 'Sora',
      seasonYear: 2017,
      kind: 'movie',
      status: 'finished',
      genres: ['Animation', 'Action', 'Fantasy'],
      episodes: [],
    );
    AnimeCard movie(
      int n, {
      int? tmdb,
      String kind = 'movie',
      List<String> genres = const ['Action', 'Fantasy'],
      double score = 10,
    }) => AnimeCard(
      id: 'anilist:$n',
      tmdbId: tmdb,
      canonicalTitle: 'Titre $n',
      kind: kind,
      status: 'finished',
      genres: genres,
      averageScore: score,
    );

    test('classe et limite les films avec une preuve VOSTFR active', () async {
      final catalog = desktop();
      final preferred = movie(2, score: 6, genres: [' ACTION ', 'fantasy']);
      final partial = movie(3, genres: ['Animation', 'Action']);
      final related = movie(4);
      final disliked = movie(5, tmdb: 105);
      final confirmed = [
        movie(1),
        related,
        movie(20, tmdb: 105),
        disliked,
        movie(6, kind: 'tv'),
        partial,
        movie(7, score: 8),
        movie(8, score: 9),
        preferred,
        for (var n = 10; n < 20; n++)
          movie(n, genres: ['Fantasy'], score: (20 - n).toDouble()),
      ];
      await catalog.cache.upsertCards([...confirmed, movie(9)]);
      final now = DateTime.now().toUtc();
      await db.batch(
        (b) => b.insertAll(db.vostfrProofs, [
          for (final c in confirmed)
            VostfrProof(
              source: 'nyaa',
              animeId: c.id,
              episodeId: '${c.id}:s1:e1',
              checkedAt: now,
            ),
        ]),
      );
      final taste = (
        loved: {preferred.id, partial.id},
        disliked: {disliked.id},
      );
      final selections = StreamIterator(
        catalog.watchBrowseIndex().map(
          (index) => rankSimilarFilms(film, index.values, [related], taste),
        ),
      );
      addTearDown(selections.cancel);
      expect(await selections.moveNext(), isTrue);
      final result = selections.current;
      expect(result.first.id, preferred.id);
      expect(result, hasLength(12));
      expect(result.map((c) => c.id), [
        preferred.id,
        'anilist:8',
        'anilist:7',
        partial.id,
        for (var n = 10; n < 18; n++) 'anilist:$n',
      ]);
      await catalog.store.save(SourcePlugin.nyaa().change(enabled: false));
      expect(await selections.moveNext(), isTrue);
      expect(selections.current, isEmpty);
    });

    test('écarte Animation seule et les doublons TMDB entre films', () {
      final related = movie(2, tmdb: 102);
      final series = movie(3, kind: 'tv', tmdb: 103);
      final first = movie(9, tmdb: 103);
      final second = movie(8);
      final result = rankSimilarFilms(
        film,
        [
          movie(4, tmdb: 101),
          movie(5, tmdb: 102),
          movie(6, genres: ['Animation', 'Sport']),
          movie(10, genres: ['Fantastique']),
          movie(7, tmdb: 103, score: 5),
          first,
          second,
          second,
        ],
        [related, series],
        (loved: {}, disliked: {}),
      );
      expect(result.map((c) => c.id), [first.id, second.id, 'anilist:10']);
    });

    test(
      'reconnaît le même film sans identifiant partagé et garde le remake',
      () {
        AnimeCard version(
          int id,
          String title,
          int year, {
          String status = 'finished',
        }) => AnimeCard(
          id: 'anilist:$id',
          canonicalTitle: title,
          seasonYear: year,
          kind: 'movie',
          status: status,
          genres: ['Action'],
        );
        final result = rankSimilarFilms(
          film,
          [
            version(2, 'Sora', 2017),
            version(3, 'Sora', 2025),
            version(4, 'Umi', 2019),
            version(5, ' UMI ', 2019),
            version(6, 'Suite', 2028, status: 'not_yet_released'),
            version(7, 'Film ouvert', 2017),
          ],
          [],
          (loved: {}, disliked: {}),
        );
        expect(result.map((c) => c.id), ['anilist:3', 'anilist:4']);
      },
    );
    test('applique les goûts aux différentes fiches du même film', () {
      const alias = AnimeCard(
        id: 'api:7',
        canonicalTitle: 'Autre',
        tmdbId: 7,
        seasonYear: 2018,
        kind: 'movie',
        status: 'finished',
        genres: ['Action'],
      );
      final cards = [
        movie(4),
        const AnimeCard(
          id: 'anilist:8',
          canonicalTitle: 'Autre',
          seasonYear: 2018,
          kind: 'movie',
          status: 'finished',
          genres: ['Action', 'Fantasy'],
        ),
        alias,
        movie(7, tmdb: 7, genres: ['Action']),
      ];
      expect(
        rankSimilarFilms(film, cards, [], (
          loved: {},
          disliked: {'anilist:7'},
        )).map((c) => c.id),
        ['anilist:4'],
      );
      expect(
        rankSimilarFilms(film, cards, [], (
          loved: {'anilist:7'},
          disliked: {},
        )).map((c) => c.id),
        ['anilist:8', 'anilist:4'],
      );
    });
  });
  for (final move in [true, false]) {
    test(
      'une API ${move ? "déplacée" : "désactivée"} pendant la recherche ne fournit plus de version',
      () async {
        final catalog = desktop();
        final api = SourcePlugin.api('https://perso.example');
        await catalog.store.save(api);
        await catalog.store.save(SourcePlugin.nyaa().change(enabled: false));
        const raw = 'acade1ff-be51-4037-9f52-de3b4ea292bf';
        final id = 'api:${api.id}:$raw';
        await catalog.cache.upsertAnime(
          Anime(
            id: 'api:${api.id}:exemple',
            canonicalTitle: 'Exemple',
            kind: 'tv',
            status: 'finished',
            episodes: [Episode(id: id, seasonNumber: 1, episodeNumber: 1)],
          ),
        );
        final client = await catalog.accounts.client(api);
        final requested = Completer<void>();
        final release = Completer<void>();
        client.dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (request, handler) async {
              requested.complete();
              await release.future;
              handler.resolve(
                Response(
                  requestOptions: request,
                  statusCode: 200,
                  data: {
                    'episode_id': raw,
                    'default_source': {
                      'id': raw,
                      'info_hash': 'a' * 40,
                      'magnet_uri': '',
                      'resolution': '1080p',
                      'video_codec': 'avc',
                      'audio_codec': 'aac',
                      'language_kind': 'vostfr',
                      'source_platform': 'web',
                      'size_bytes': 15000,
                      'seeders': 4,
                      'leechers': 1,
                    },
                  },
                ),
              );
            },
          ),
        );
        final search = catalog.getEpisodeSources(id);
        await requested.future.timeout(const Duration(seconds: 2));
        await catalog.store.save(
          move
              ? api.change(url: 'https://autre.example')
              : api.change(enabled: false),
        );
        release.complete();
        expect((await search).isErr, isTrue);
        expect(await catalog.confirmedIds(), isEmpty);
        expect(
          await catalog.cachedSourceCount('api:${api.id}:exemple', id),
          isNull,
        );
      },
    );
  }
  test('une preuve globale après expiration ne suffit pas à réafficher une série à jour', () async {
    final catalog = desktop();
    const ongoing = AnimeCard(
      id: 'anilist:1',
      canonicalTitle: 'Série',
      kind: 'tv',
      status: 'releasing',
      episodeCount: 12,
    );
    final now = DateTime.now().toUtc();
    when(() => metadata.home()).thenAnswer(
      (_) async => [
        const HomeSection(key: 'top_month', title: 'Top', items: [ongoing]),
      ],
    );
    await db.episodeProgressDao.upsert(
      EpisodeProgressTableCompanion.insert(
        episodeId: episode.id,
        animeId: card.id,
        isCompleted: const Value(true),
        updatedAt: now,
      ),
    );
    Future<void> proof(int n, DateTime at) => db
        .into(db.vostfrProofs)
        .insert(
          VostfrProof(
            source: 'nyaa',
            animeId: card.id,
            episodeId: '${card.id}:s1:e$n',
            checkedAt: at,
          ),
        );
    await proof(1, now.subtract(const Duration(days: 2)));
    await catalog.refreshHome();
    expect(await catalog.confirmedIds(), contains(card.id));
    expect(await catalog.watchHomeSections().first, isEmpty);
    await proof(3, now);
    expect(await catalog.watchHomeSections().first, isEmpty);
    await proof(2, now);
    expect(await catalog.watchHomeSections().first, isNotEmpty);
  });
  test('le préchargement conserve la date Tsundere, reclasse et expire les références', () async {
    final catalog = desktop();
    final now = DateTime.now().toUtc();
    final latest = HomeSection(
      key: 'latest_episodes',
      title: 'Sorties',
      items: [card],
      episodeNumbers: {card.id: 1},
      airedAt: {card.id: now},
    );
    when(() => metadata.home()).thenAnswer((_) async => [latest]);
    when(() => nyaa.published(any(), any())).thenAnswer((_) async => latest);
    when(() => metadata.numbering(any())).thenAnswer((_) async => null);
    var requests = 0;
    when(() => nyaa.sources(any(), any(), any(), numbering: null))
        .thenAnswer((_) async {
          requests++;
          return EpisodeSources(
            episodeId: episode.id,
            ranked: [
              for (final lang in ['vf', 'vostfr'])
                EpisodeSource(
                  id: 'nyaa:$lang',
                  infoHash: lang,
                  magnetUri: 'magnet:$lang',
                  resolution: '1080p',
                  videoCodec: 'avc',
                  audioCodec: 'aac',
                  languageKind: lang,
                  sourcePlatform: 'nyaa',
                  sizeBytes: 2,
                  seeders: 1,
                  leechers: 1,
                ),
            ],
          );
        });
    await catalog.refreshHome();
    await catalog.settings.updatePlaybackPreferences(dataSaver: true);
    expect(await catalog.warmCard(card, 1), isNull);
    expect(requests, 0);
    await catalog.settings.updatePlaybackPreferences(dataSaver: false);
    expect(await catalog.warmCard(card, 1), 2);
    expect(
      (await catalog.watchHomeSections().first).single.episodeNumbers[card.id],
      1,
    );
    await catalog.settings.updatePlaybackPreferences(preferredLangs: ['vf']);
    expect(
      (await catalog.getEpisodeSources(episode.id))
          .valueOrNull!
          .defaultSource!
          .languageKind,
      'vf',
    );
    expect(requests, 1);
    await db.customStatement('UPDATE cached_versions SET checked_at=0');
    await catalog.warmEpisode(anime, episode);
    expect(requests, 2);
  });
  test(
    'accueil : 8/8 masqué, 9 diffusé insuffisant, 9 VOSTFR rétablit la série',
    () async {
      final catalog = app.read(catalogRepositoryProvider) as LocalCatalog;
      const ongoing = AnimeCard(
        id: 'anilist:1',
        canonicalTitle: 'Série',
        kind: 'tv',
        status: 'releasing',
        episodeCount: 12,
      );
      const movie = AnimeCard(
        id: 'anilist:2',
        canonicalTitle: 'Film',
        kind: 'movie',
        status: 'finished',
      );
      final now = DateTime.now().toUtc();
      HomeSection latest(int n) => HomeSection(
        key: 'latest_episodes',
        title: 'Sorties',
        items: [ongoing],
        episodeNumbers: {ongoing.id: n},
        airedAt: {ongoing.id: now},
      );
      var published = 8;
      when(() => metadata.home()).thenAnswer(
        (_) async => [
          const HomeSection(
            key: 'top_month',
            title: 'Top',
            items: [ongoing, movie],
          ),
          latest(9),
        ],
      );
      when(() => nyaa.published(any(), any()))
          .thenAnswer((_) async => latest(published));
      await catalog.refreshHome();
      Future<void> seen(String id, int n, {bool undo = false}) =>
          db.episodeProgressDao.upsert(
            EpisodeProgressTableCompanion.insert(
              episodeId: '$id:s1:e$n',
              animeId: id,
              isCompleted: Value(!undo),
              isDeleted: Value(undo),
              updatedAt: now,
            ),
          );
      await seen(movie.id, 1);
      for (var n = 1; n <= 4; n++) {
        await seen(ongoing.id, n);
      }
      final progress = (await catalog.viewing())[ongoing.id]!;
      expect(progress.fraction(ongoing), closeTo(1 / 3, .0001));
      expect(progress.label(ongoing), '4/12 ép. · 33,3 %');
      expect(progress.fraction(card), isNull);
      expect(progress.label(card), '4 ép. vus');
      await seen(ongoing.id, 4, undo: true);
      for (var n = 1; n <= 8; n++) {
        if (n != 4) await seen(ongoing.id, n);
      }
      expect(
        (await catalog.watchHomeSections().first).first.items.map((c) => c.id),
        [ongoing.id],
      );
      await seen(ongoing.id, 4);
      expect(await catalog.watchHomeSections().first, isEmpty);
      expect(
        (await catalog.watchBrowseIndex().first).keys,
        containsAll([ongoing.id, movie.id]),
      );
      await seen(ongoing.id, 4, undo: true);
      expect(await catalog.watchHomeSections().first, isNotEmpty);
      await seen(ongoing.id, 4);
      await catalog.refreshHome();
      expect(await catalog.watchHomeSections().first, isEmpty);
      published = 9;
      await catalog.refreshHome();
      expect((await catalog.watchHomeSections().first).length, 2);
    },
  );
  test(
    'une ancienne rangée AniList sans publication ne doit jamais réapparaître',
    () async {
      final catalog = app.read(catalogRepositoryProvider) as LocalCatalog;
      await catalog.cache.replaceHomeSections([
        HomeSection(
          key: 'latest_episodes',
          title: 'Diffusions',
          items: [card],
          episodeNumbers: {card.id: 12},
          airedAt: {card.id: DateTime.now().toUtc()},
        ),
        const HomeSection(key: 'top_month', title: 'Top', items: [card]),
      ]);
      expect(await catalog.watchHomeSections().first, isEmpty);
      expect((await catalog.cache.getCard(card.id))?.id, card.id);
    },
  );
  test('une preuve périmée ou désactivée ne passe ni en recherche ni dans Explorer', () async {
    final catalog = app.read(catalogRepositoryProvider) as LocalCatalog;
    const vf = AnimeCard(
      id: 'anilist:2',
      canonicalTitle: 'Exemple VF',
      kind: 'tv',
      status: 'finished',
    );
    when(() => metadata.search('Exemple')).thenAnswer((_) async => [vf, card]);
    when(() => nyaa.available(any(), any())).thenAnswer((_) async => {card.id});
    final instant = catalog.search('Exemple');
    final all = catalog.searchEverywhere('Exemple');
    expect((await instant).valueOrNull!.single.id, card.id);
    expect((await all).valueOrNull!.single.animeId, card.id);
    await catalog.cache.upsertCards([vf]);
    expect((await catalog.watchBrowseIndex().first).keys, [card.id]);
    when(() => metadata.search('Exemple')).thenThrow(const FormatException());
    expect(
      (await catalog.searchEverywhere('Exemple')).valueOrNull!.single.animeId,
      card.id,
    );
    await db.customStatement('UPDATE vostfr_proofs SET checked_at=0');
    expect(await catalog.watchBrowseIndex().first, isEmpty);
    expect(
      (await catalog.searchEverywhere('Exemple')).valueOrNull ?? [],
      isEmpty,
    );
    await catalog.refreshHome();
    expect(await catalog.watchHomeSections().first, isNotEmpty);
    await catalog.store.save(SourcePlugin.nyaa().change(enabled: false));
    expect(await catalog.watchHomeSections().first, isEmpty);
    expect(await catalog.watchBrowseIndex().first, isEmpty);
  });
  test(
    'les tendances se complètent après une première page sans VOSTFR',
    () async {
      final catalog = app.read(catalogRepositoryProvider) as LocalCatalog;
      final candidates = [
        for (var i = 1; i <= 20; i++)
          AnimeCard(
            id: 'anilist:$i',
            canonicalTitle: 'Série $i',
            kind: 'tv',
            status: 'finished',
          ),
      ];
      when(() => metadata.home()).thenAnswer(
        (_) async => [
          HomeSection(
            key: 'top_month',
            title: 'Top',
            items: candidates.take(10).toList(),
          ),
        ],
      );
      when(() => metadata.categoryPage('top_month', 2)).thenAnswer(
        (_) async => (items: candidates.skip(10).toList(), hasNext: false),
      );
      when(() => nyaa.available(any(), any())).thenAnswer(
        (inv) async => (inv.positionalArguments.first as List<AnimeCard>)
            .where((c) => candidates.indexOf(c) >= 10)
            .map((c) => c.id)
            .toSet(),
      );
      final list = (await catalog.refreshHome()).valueOrNull!;
      expect(
        list.single.items.map((c) => c.id),
        candidates.skip(10).map((c) => c.id),
      );
      expect(
        (await catalog.watchHomeSections().first).single.items,
        hasLength(10),
      );
    },
  );
  test(
    'le 11 publié remplace le 12 diffusé et reste seul en cas de panne du flux',
    () async {
      final catalog = app.read(catalogRepositoryProvider) as LocalCatalog;
      final now = DateTime.now().toUtc();
      HomeSection section(int n) => HomeSection(
        key: 'latest_episodes',
        title: 'Sorties',
        items: [card],
        episodeNumbers: {card.id: n},
        airedAt: {card.id: now},
      );
      when(() => metadata.home()).thenAnswer((_) async => [section(12)]);
      when(() => nyaa.published(any(), any()))
          .thenAnswer((_) async => section(11));
      expect(
        (await catalog.refreshHome()).valueOrNull!.single.episodeNumbers[card
            .id],
        11,
      );
      when(() => nyaa.published(any(), any()))
          .thenThrow(const FormatException());
      await catalog.refreshHome();
      expect(
        (await catalog.watchHomeSections().first).single.episodeNumbers[card
            .id],
        11,
      );
      await db.customStatement('UPDATE vostfr_proofs SET checked_at=0');
      await catalog.refreshHome();
      expect(await catalog.watchHomeSections().first, isEmpty);
    },
  );
  test('une page partielle ou un nouvel encodage ne fait pas reculer ou remonter une sortie', () async {
    final catalog = app.read(catalogRepositoryProvider) as LocalCatalog;
    final now = DateTime.now().toUtc();
    final first = now.subtract(const Duration(hours: 4));
    HomeSection section(int n, DateTime at) => HomeSection(
      key: 'latest_episodes',
      title: 'Sorties',
      items: [card],
      episodeNumbers: {card.id: n},
      airedAt: {card.id: at},
    );
    when(() => metadata.home()).thenAnswer((_) async => [section(12, now)]);
    var release = section(11, first);
    when(() => nyaa.published(any(), any())).thenAnswer((_) async => release);
    await catalog.refreshHome();
    for (final n in [11, 10, 12]) {
      release = section(n, now);
      await catalog.refreshHome();
      final row = (await catalog.watchHomeSections().first).single;
      expect(row.episodeNumbers[card.id], n == 12 ? 12 : 11);
      expect(
        row.airedAt[card.id]!.millisecondsSinceEpoch ~/ 1000,
        (n == 12 ? now : first).millisecondsSinceEpoch ~/ 1000,
      );
    }
  });
  test(
    'une recherche en cours ne réaffiche pas la source désactivée',
    () async {
      final pending = Completer<List<String>>();
      final started = Completer<void>();
      when(() => metadata.search('Exem')).thenAnswer((_) async => [card]);
      when(() => nyaa.discover('Exem')).thenAnswer((_) {
        started.complete();
        return pending.future;
      });
      final catalog = app.read(catalogRepositoryProvider) as LocalCatalog;
      final all = catalog.searchEverywhere('Exem');
      await started.future;
      await catalog.store.save(SourcePlugin.nyaa().change(enabled: false));
      final quick = catalog.search('Exem');
      pending.complete([]);
      expect((await all).valueOrNull, isEmpty);
      expect((await quick).valueOrNull, isEmpty);
    },
  );
  test(
    'une preuve déjà connue ne lève pas une ambiguïté entre deux films',
    () async {
      final catalog = app.read(catalogRepositoryProvider) as LocalCatalog;
      final films = [
        for (final year in [2000, 2020])
          AnimeCard(
            id: 'anilist:$year',
            canonicalTitle: 'Twin',
            kind: 'movie',
            seasonYear: year,
            status: 'finished',
          ),
      ];
      when(() => metadata.search('Twin'))
          .thenAnswer((_) async => [films.first]);
      await catalog.searchEverywhere('Twin');
      when(() => metadata.search('Twin')).thenAnswer((_) async => films);
      when(() => nyaa.available(any(), any())).thenAnswer((inv) async {
        final batch = inv.positionalArguments.first as List<AnimeCard>;
        return batch.length == 1 ? {batch.single.id} : <String>{};
      });
      expect(
        (await catalog.searchEverywhere('Twin')).valueOrNull!
            .map((h) => h.animeId),
        [films.first.id],
      );
    },
  );
  test(
    'À suivre vérifie le 11 chez les autres groupes, sans sauter au 12',
    () async {
      final catalog = desktop();
      final now = DateTime.now().toUtc();
      when(() => metadata.home()).thenAnswer(
        (_) async => [
          HomeSection(
            key: 'latest_episodes',
            title: 'Sorties',
            items: [card],
            episodeNumbers: {card.id: 12},
            airedAt: {card.id: now},
          ),
        ],
      );
      when(() => nyaa.published(any(), any())).thenAnswer(
        (_) async =>
            const HomeSection(key: 'latest_episodes', title: 'Sorties'),
      );
      await catalog.refreshHome();
      Future<void> watch(int n, bool done) => db.episodeProgressDao.upsert(
        EpisodeProgressTableCompanion.insert(
          episodeId: '${card.id}:s1:e$n',
          animeId: card.id,
          updatedAt: now,
          isCompleted: Value(done),
          progressSeconds: const Value(5),
        ),
      );
      await watch(10, true);
      var kind = 'vf';
      var pack = false;
      var packLookups = 0;
      when(() => metadata.numbering(any())).thenAnswer((_) async => null);
      when(() => nyaa.sources(any(), any(), any(), numbering: null))
          .thenAnswer((inv) async {
            final ep = inv.positionalArguments[1] as Episode;
            expect(ep.episodeNumber, 11);
            if (pack) packLookups++;
            return EpisodeSources(
              episodeId: ep.id,
              defaultSource: EpisodeSource(
                id: 'nyaa:1',
                infoHash: 'a',
                magnetUri: '',
                resolution: '1080p',
                videoCodec: '',
                audioCodec: '',
                languageKind: kind,
                flags: pack ? ['batch', 'unbounded_batch'] : [],
                sourcePlatform: 'nyaa',
                sizeBytes: 1,
                seeders: 1,
                leechers: 0,
                releaseGroup: 'Autre',
              ),
            );
          });
      expect(await catalog.watchNextEpisodes().first, isEmpty);
      kind = 'vostfr';
      pack = true;
      final pending = StreamIterator(catalog.watchNextEpisodes());
      addTearDown(pending.cancel);
      expect(
        await pending.moveNext().timeout(const Duration(seconds: 3)),
        isTrue,
      );
      expect(pending.current, isEmpty);
      await db
          .into(db.vostfrProofs)
          .insert(
            VostfrProof(
              animeId: 'anilist:3',
              episodeId: '',
              source: 'nyaa',
              checkedAt: now,
            ),
          );
      expect(
        await pending.moveNext().timeout(const Duration(seconds: 3)),
        isTrue,
      );
      expect(pending.current, isEmpty);
      await pending.cancel();
      expect(packLookups, 1);
      pack = false;
      expect(
        (await catalog.watchNextEpisodes().first).single.episodeNumber,
        11,
      );
      await watch(11, false);
      expect(await catalog.watchNextEpisodes().first, isEmpty);
    },
  );
  test(
    'un film numéroté seul ne masque pas la série à rechercher par mots',
    () async {
      const show = AnimeCard(
        id: 'anilist:113415',
        canonicalTitle: 'Jujutsu Kaisen',
        kind: 'tv',
        status: 'finished',
      );
      const movie = AnimeCard(
        id: 'anilist:131573',
        canonicalTitle: 'Jujutsu Kaisen 0',
        kind: 'movie',
        status: 'finished',
      );
      when(() => metadata.search('jujutsu kaisen'))
          .thenAnswer((_) async => [movie]);
      when(() => metadata.search('kaisen'))
          .thenAnswer((_) async => [show, movie, card]);
      when(() => metadata.search('jujutsu')).thenAnswer((_) async => [show]);
      when(() => nyaa.discover('jujutsu kaisen'))
          .thenAnswer((_) async => ['JUJUTSU KAISEN']);
      final hits =
          (await app
                  .read(catalogRepositoryProvider)
                  .searchEverywhere('jujutsu kaisen'))
              .valueOrNull!;
      expect(hits.map((h) => h.animeId), [show.id, movie.id]);
    },
  );
  test(
    'la recherche simple ouvre le cache même si les métadonnées tardent',
    () async {
      final catalog = app.read(catalogRepositoryProvider) as LocalCatalog;
      await catalog.searchEverywhere('Exemple');
      final pending = Completer<List<AnimeCard>>();
      when(() => metadata.search('Exemple')).thenAnswer((_) => pending.future);
      final quick = catalog.search('Exemple');
      final all = catalog.searchEverywhere('Exemple');
      try {
        final result = await quick.timeout(const Duration(seconds: 1));
        expect(result.valueOrNull!.single.id, card.id);
      } finally {
        pending.complete([card]);
        await all;
      }
    },
  );
  test('une suite hors index retrouve les anciennes saisons malgré une absence de sources', () async {
    final catalog = app.read(catalogRepositoryProvider) as LocalCatalog;
    const current = 'anilist:210482';
    const start = AnimeCard(
      id: 'anilist:14719',
      canonicalTitle: 'JoJo',
      kind: 'tv',
      status: 'finished',
    );
    const previous = AnimeCard(
      id: 'anilist:190327',
      canonicalTitle: 'Steel Ball Run',
      kind: 'ona',
      status: 'finished',
    );
    when(() => metadata.related(current)).thenReturn([previous]);
    when(() => metadata.seriesMembers(any())).thenAnswer(
      (_) async => [
        start,
        previous,
        const AnimeCard(
          id: current,
          canonicalTitle: 'Suite',
          kind: 'ona',
          status: 'finished',
        ),
      ],
    );
    when(() => nyaa.available(any(), any())).thenAnswer((_) async => {});
    final links = await catalog.related(current);
    expect(links.map((c) => c.id), unorderedEquals([start.id, previous.id]));
    expect(await catalog.confirmedIds(), isEmpty);
  });

  test(
    'Tower of God apparaît pendant la vérification, sans créer de preuve',
    () async {
      const tower = AnimeCard(
        id: 'anilist:115230',
        canonicalTitle: 'Kami no Tou',
        titleEnglish: 'Tower of God',
        kind: 'tv',
        status: 'finished',
      );
      const future = AnimeCard(
        id: 'anilist:2',
        canonicalTitle: 'Tour',
        kind: 'tv',
        status: 'not_yet_released',
      );
      final catalog = app.read(catalogRepositoryProvider) as LocalCatalog;
      final pending = Completer<Set<String>>();
      final started = Completer<void>();
      when(() => metadata.search('Tower of God'))
          .thenAnswer((_) async => [tower, future]);
      when(() => metadata.search('tower')).thenAnswer((_) async => []);
      when(() => metadata.search('god')).thenAnswer((_) async => []);
      when(() => nyaa.discover(any())).thenAnswer((_) async => []);
      when(() => nyaa.available(any(), any())).thenAnswer((_) {
        started.complete();
        return pending.future;
      });
      final stream = StreamIterator(catalog.watchSearchPage('Tower of God'));
      final next = stream.moveNext();
      final all = catalog.searchEverywhere('Tower of God');
      try {
        await started.future.timeout(const Duration(seconds: 2));
        expect(await next.timeout(const Duration(seconds: 1)), isTrue);
        expect(stream.current.cards.map((c) => c.id), [tower.id]);
        expect(stream.current.pending, {tower.id});
        expect(await catalog.confirmedIds(), isEmpty);
        expect(await catalog.watchBrowseIndex().first, isEmpty);
      } finally {
        pending.complete({});
        await all;
      }
      expect(await stream.moveNext(), isTrue);
      expect(stream.current.cards, isEmpty);
      await stream.cancel();
      expect((await all).valueOrNull, isEmpty);
      verify(() => metadata.search('Tower of God')).called(1);
    },
  );
  test(
    'une preuve connue répond avant la vérification des autres résultats',
    () async {
      final catalog = app.read(catalogRepositoryProvider) as LocalCatalog;
      await catalog.searchEverywhere('Exemple');
      const other = AnimeCard(
        id: 'anilist:2',
        canonicalTitle: 'Exemple 2',
        kind: 'tv',
        status: 'finished',
      );
      final pending = Completer<Set<String>>();
      final aliases = Completer<List<String>>();
      when(() => metadata.search('Exem'))
          .thenAnswer((_) async => [other, card]);
      when(() => nyaa.available(any(), any()))
          .thenAnswer((_) => pending.future);
      when(() => nyaa.discover('Exem')).thenAnswer((_) => aliases.future);
      final first = catalog.search('Exem');
      final all = catalog.searchEverywhere('Exem');
      final stream = StreamIterator(catalog.watchSearchCards('Exem'));
      const limit = Duration(seconds: 1);
      try {
        final quick = await first.timeout(limit);
        expect(quick.valueOrNull!.map((c) => c.id), [card.id]);
        expect(await stream.moveNext().timeout(limit), isTrue);
        expect(stream.current.map((c) => c.id), [card.id]);
        pending.complete({other.id});
        expect(await stream.moveNext().timeout(limit), isTrue);
        expect(stream.current.map((c) => c.id), [card.id, other.id]);
        await catalog.store.save(SourcePlugin.nyaa().change(enabled: false));
        expect(
          await catalog.watchSearchCards('Exem').first.timeout(limit),
          isEmpty,
        );
      } finally {
        if (!pending.isCompleted) pending.complete({});
        aliases.complete([]);
        await stream.cancel();
        await all;
      }
      expect((await all).valueOrNull, isEmpty);
      verify(() => metadata.search('Exem')).called(1);
    },
  );
  test(
    'les premiers résultats restent disponibles pendant la recherche RSS',
    () async {
      final pending = Completer<List<String>>();
      final started = Completer<void>();
      when(() => metadata.search('Exem')).thenAnswer((_) async => [card]);
      when(() => nyaa.discover('Exem')).thenAnswer((_) {
        started.complete();
        return pending.future;
      });
      final catalog = app.read(catalogRepositoryProvider);
      final quick = catalog.search('Exem');
      final all = catalog.searchEverywhere('Exem');
      await started.future;
      try {
        expect(
          (await quick.timeout(const Duration(seconds: 1)))
              .valueOrNull!
              .single
              .id,
          card.id,
        );
      } finally {
        pending.complete([]);
      }
      expect((await all).valueOrNull!.single.animeId, card.id);
      verify(() => metadata.search('Exem')).called(1);
    },
  );
  test(
    'à froid, le RSS permet de retrouver la série sans confondre son film',
    () async {
      const show = AnimeCard(
        id: 'anilist:113415',
        canonicalTitle: 'Jujutsu Kaisen',
        kind: 'tv',
        status: 'finished',
      );
      const movie = AnimeCard(
        id: 'anilist:131573',
        canonicalTitle: 'Jujutsu Kaisen 0',
        kind: 'movie',
        status: 'finished',
      );
      when(() => metadata.search(any())).thenAnswer(
        (inv) async =>
            inv.positionalArguments.single.toString().toLowerCase() ==
                'jujutsu kaisen'
            ? [show, movie]
            : [],
      );
      when(() => nyaa.discover(any()))
          .thenAnswer((_) async => ['JUJUTSU KAISEN']);
      final catalog = app.read(catalogRepositoryProvider);
      for (final q in ['jujustu kaisen', 'JJK']) {
        final hits = (await catalog.searchEverywhere(q)).valueOrNull!;
        expect(hits.first.animeId, show.id);
        expect(hits.where((e) => e.animeId == show.id), hasLength(1));
      }
      await app
          .read(pluginStoreProvider)
          .save(SourcePlugin.nyaa().change(enabled: false));
      await catalog.searchEverywhere('autre recherche');
      verifyNever(() => nyaa.discover('autre recherche'));
    },
  );
  test('la fiche ouverte passe devant les cartes en attente et les cartes quittées sont ignorées', () async {
    final catalog = app.read(catalogRepositoryProvider) as LocalCatalog;
    final cards = [
      for (var n = 1; n <= 3; n++)
        AnimeCard(
          id: 'anilist:$n',
          canonicalTitle: 'Série',
          kind: 'tv',
          status: 'finished',
        ),
    ];
    await catalog.cache.upsertCards(cards);
    final gate = Completer<PublicArtwork?>();
    final ready = Completer<void>();
    final calls = <String>[];
    when(() => metadata.artwork(any(), movie: false))
        .thenAnswer((invocation) async {
          final id = invocation.positionalArguments.single as String;
          calls.add(id);
          if (calls.length == 2) ready.complete();
          return id == cards.last.id ? null : await gate.future;
        });
    final listeners = [
      for (final c in cards) app.listen(cardArtworkProvider(c.id), (_, _) {}),
    ];
    await ready.future;
    await app.pump();
    expect(calls, hasLength(2));
    await app.read(detailArtworkProvider(cards.last.id).future);
    expect(calls.last, cards.last.id);
    listeners.last.close();
    await app.pump();
    gate.complete(null);
    await Future.wait(
      cards.take(2).map((c) => app.read(cardArtworkProvider(c.id).future)),
    );
    await app.pump();
    expect(calls, hasLength(3));
  });
  test(
    'une carte API ne dégrade pas le fond TMDB ni les corrections de la fiche',
    () async {
      french = true;
      final catalog = app.read(catalogRepositoryProvider) as LocalCatalog;
      const id = 'tmdb:tv:77';
      const remote = AnimeCard(
        id: id,
        canonicalTitle: 'Série',
        titleFr: 'Titre distant',
        kind: 'tv',
        status: 'finished',
        bannerImageUrl: 'hd',
        bannerUhd: false,
        synopsis: 'Distant',
        episodeCount: 12,
      );
      await catalog.cache.upsertCards([remote]);
      when(() => metadata.artwork(id, movie: false)).thenAnswer(
        (_) async => const PublicArtwork(
          title: 'Titre TMDB',
          banner: 'uhd',
          pixels: 8294400,
          uhd: true,
          verified: true,
        ),
      );
      await catalog.enrichCard(id);
      await catalog.cache.upsertCards([remote]);
      final enriched = await catalog.cache.getCard(id);
      expect(enriched?.bannerImageUrl, 'uhd');
      expect(enriched?.bannerUhd, isTrue);
      expect(enriched?.displayTitle, 'Titre TMDB');
      await catalog.setAnimeOverride(
        id,
        title: 'Personnel',
        numberOfEpisodes: 14,
        bannerPath: 'choix',
        synopsis: 'Résumé local',
      );
      const detail = Anime(
        id: id,
        canonicalTitle: 'Série',
        kind: 'tv',
        status: 'finished',
        episodes: [],
      );
      await catalog.cache.upsertAnime(
        await catalog.applyEdits(detail),
        edit: (await catalog.getAnimeOverride(id)).valueOrNull,
      );
      await catalog.cache.upsertCards([remote]);
      final saved = await catalog.cache.getCard(id);
      expect(saved?.bannerImageUrl, 'choix');
      expect(saved?.displayTitle, 'Personnel');
      expect(saved?.episodeCount, 14);
      french = false;
      expect((await catalog.cache.getCard(id))?.synopsis, 'Résumé local');
    },
  );
  test(
    'annuler une recherche avant la correspondance évite les appels à l’API',
    () async {
      final api = SourcePlugin.api('https://perso.example');
      await app.read(pluginStoreProvider).save(api);
      final client = await app.read(sourceAccountsProvider).client(api);
      final paths = <String>[];
      client.dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            paths.add(request.path);
            handler.resolve(
              Response(requestOptions: request, data: <dynamic>[]),
            );
          },
        ),
      );
      when(
        () => metadata.reference(episode.id),
      ).thenAnswer((_) async => (tmdb: 77, type: 'tv', season: 2, episode: 3));
      final result = await app
          .read(catalogRepositoryProvider)
          .getEpisodeSources(episode.id, untilCancelled: Future.value());
      expect(result.errorOrNull?.code, 'episode_source_search_cancelled');
      expect(paths, isEmpty);
      verifyNever(() => metadata.reference(episode.id));
    },
  );
  test('une série longue charge seulement la saison visible, même si les épisodes ont le même numéro', () async {
    french = true;
    final catalog = app.read(catalogRepositoryProvider) as LocalCatalog;
    const id = 'tmdb:tv:77';
    await catalog.cache.upsertAnime(
      const Anime(
        id: id,
        kind: 'tv',
        status: 'finished',
        canonicalTitle: 'Exemple',
        episodes: [
          Episode(id: '$id:s1:e1', seasonNumber: 1, episodeNumber: 1),
          Episode(id: '$id:s2:e1', seasonNumber: 2, episodeNumber: 1),
        ],
      ),
    );
    when(() => metadata.season(77, 2)).thenAnswer(
      (_) async => {
        1: (title: 'Suite', synopsis: 'Deuxième saison', image: 'still'),
      },
    );
    final detail = await catalog
        .enrichEpisodes(id, visibleSeason: 2, visibleEpisode: 1)
        .last;
    expect(detail.episodes.first.overviewFr, isNull);
    expect(detail.episodes.last.overviewFr, 'Deuxième saison');
    verifyNever(() => metadata.season(77, 1));
  });
  test('FR : enrichissement progressif, conservation hors ligne et priorité aux corrections', () async {
    french = true;
    final catalog = app.read(catalogRepositoryProvider) as LocalCatalog;
    when(() => metadata.detail(card.id)).thenAnswer(
      (_) async => const Anime(
        id: 'anilist:1',
        canonicalTitle: 'Exemple',
        kind: 'tv',
        status: 'finished',
        episodes: [episode],
        synopsis: 'Original',
        studios: ['Studio'],
        bannerImageUrl: 'low',
      ),
    );
    when(() => metadata.artwork(card.id, movie: false)).thenAnswer(
      (_) async => const PublicArtwork(
        title: 'Titre FR',
        synopsis: 'Résumé FR',
        banner: 'uhd',
        pixels: 8294400,
        uhd: true,
        verified: true,
      ),
    );
    when(() => metadata.clips(card.id, resolveSeason: false)).thenAnswer(
      (_) async => {
        1: (
          title: 'Départ',
          image: 'still',
          reference: (tmdb: 77, type: 'tv', season: 2, episode: 3),
        ),
      },
    );
    when(() => metadata.season(77, 2)).thenAnswer(
      (_) async => {
        3: (title: 'Départ', synopsis: 'Résumé de l’épisode', image: null),
      },
    );
    await catalog.getAnime(card.id);
    await catalog.enrichCard(card.id);
    final steps = await catalog.enrichEpisodes(card.id).toList();
    expect(steps.first.episodes.single.stillImageUrl, 'still');
    expect(steps.last.episodes.single.overviewFr, 'Résumé de l’épisode');
    await catalog.refreshHome();
    final refreshed = (await catalog.getAnime(card.id)).valueOrNull!;
    expect(refreshed.titleFr, 'Titre FR');
    expect(refreshed.bannerImageUrl, 'uhd');
    expect(refreshed.bannerUhd, isTrue);
    expect(refreshed.synopsis, 'Résumé FR');
    expect(refreshed.studios, ['Studio']);
    expect(refreshed.episodes.single.stillImageUrl, 'still');
    french = false;
    expect((await catalog.cache.getCard(card.id))?.synopsis, 'Original');
    expect(
      (await catalog.cache.getAnime(card.id))!.episodes.single.overviewFr,
      'Résumé de l’épisode',
    );
    french = true;
    await catalog.setAnimeOverride(
      card.id,
      title: 'Mon titre',
      synopsis: 'Mon résumé',
      bannerPath: 'perso',
    );
    await catalog.getAnime(card.id);
    await catalog.refreshHome();
    final saved = await catalog.cache.getCard(card.id);
    expect(saved?.displayTitle, 'Mon titre');
    expect(saved?.synopsis, 'Mon résumé');
    expect(saved?.bannerImageUrl, 'perso');
    expect(saved?.bannerUhd, isFalse);
    await catalog.clearAnimeOverride(card.id);
    final restored = await catalog.cache.getCard(card.id);
    expect(restored?.synopsis, 'Résumé FR');
    expect(restored?.displayTitle, 'Titre FR');
    expect(restored?.bannerUhd, isTrue);
  });
  test('une découverte TMDB est importée sur son instance uniquement à l’ouverture', () async {
    final api = SourcePlugin.api('https://perso.example');
    await app.read(pluginStoreProvider).save(api);
    final client = await app.read(sourceAccountsProvider).client(api);
    const raw = 'acade1ff-be51-4037-9f52-de3b4ea292bf';
    final paths = <String>[];
    client.dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) {
          paths.add(request.path);
          if (request.method == 'POST') {
            expect(request.data, {'tmdb_id': 77, 'media_type': 'movie'});
          }
          final Object data = switch (request.path) {
            '/api/search' => [
              {'title': 'Exemple', 'tmdb_id': 77, 'media_type': 'movie'},
              {'title': 'Flame', 'tmdb_id': 60808, 'media_type': 'movie'},
            ],
            '/api/anime/import' => {
              'id': raw,
              'canonical_title': 'Exemple',
              'kind': 'movie',
              'status': 'finished',
            },
            _ => throw StateError(request.path),
          };
          handler.resolve(
            Response(requestOptions: request, data: data, statusCode: 200),
          );
        },
      ),
    );
    final catalog = app.read(catalogRepositoryProvider);
    final quick = catalog.search('Exemple');
    final hits = (await catalog.searchEverywhere('Exemple')).valueOrNull!;
    expect((await quick).valueOrNull!.single.id, 'anilist:1');
    expect(hits.singleWhere((h) => h.tmdbId == 77).animeId, isNull);
    expect(hits.where((h) => h.tmdbId == 60808), isEmpty);
    expect(paths, ['/api/search']);
    final card = (await catalog.importAnime(
      77,
      mediaType: 'movie',
    )).valueOrNull!;
    expect(card.id, 'tmdb:movie:77');
    expect(paths, ['/api/search', '/api/anime/import']);
    expect((await db.catalogCacheDao.getCard(card.id))?.isMovie, isTrue);
  });
  test('un delta sans fiche reconstruit la reprise même si une ancienne saison est en cache', () async {
    await db.catalogCacheDao.upsertAnime(
      const Anime(
        id: 'anilist:1',
        canonicalTitle: 'Exemple',
        kind: 'tv',
        status: 'finished',
        episodes: [
          Episode(id: 'anilist:1:s1:e2', seasonNumber: 1, episodeNumber: 2),
        ],
      ),
    );
    await db.episodeProgressDao.upsert(
      EpisodeProgressTableCompanion.insert(
        episodeId: episode.id,
        animeId: anime.id,
        progressSeconds: const Value(754),
        updatedAt: DateTime.utc(2026),
      ),
    );
    await app.read(resumeCacheProvider.future);
    final item =
        (await db.catalogCacheDao.watchContinueWatching().first).single;
    expect(item.episodeId, episode.id);
    expect(item.progressSeconds, 754);
  });
  test('une modification des sources rafraîchit les rails ouverts', () async {
    app.read(sourceRefreshProvider);
    await app.read(sourcePluginsProvider.future);
    await app.read(homeRefreshProvider.future);
    final changed = app
        .read(pluginStoreProvider)
        .save(SourcePlugin.nyaa().change(enabled: false));
    await changed;
    await app
        .read(pluginStoreProvider)
        .watch()
        .firstWhere((p) => !p.single.enabled);
    await app.pump();
    await app.read(homeRefreshProvider.future);
    verify(() => metadata.home()).called(1);
    verify(() => nyaa.available(any(), any())).called(1);
  });
  test(
    'À suivre réagit à une preuve exacte, sans écriture du catalogue',
    () async {
      final catalog = desktop();
      final now = DateTime.now().toUtc();
      await catalog.cache.replaceHomeSections([
        HomeSection(
          key: '_airings',
          title: 'Diffusions',
          items: [card],
          episodeNumbers: {card.id: 2},
          airedAt: {card.id: now},
        ),
      ]);
      await db.episodeProgressDao.upsert(
        EpisodeProgressTableCompanion.insert(
          episodeId: episode.id,
          animeId: card.id,
          updatedAt: now,
          isCompleted: const Value(true),
        ),
      );
      final stream = StreamIterator(catalog.watchNextEpisodes());
      addTearDown(stream.cancel);
      expect(await stream.moveNext(), isTrue);
      expect(stream.current, isEmpty);
      await db
          .into(db.vostfrProofs)
          .insert(
            VostfrProof(
              animeId: card.id,
              episodeId: '${card.id}:s1:e2',
              source: 'nyaa',
              checkedAt: now,
            ),
          );
      expect(
        await stream.moveNext().timeout(const Duration(seconds: 3)),
        isTrue,
      );
      expect(stream.current.single.episodeNumber, 2);
    },
  );
  test(
    'une actualisation lente conserve la sortie RSS et le calendrier avancé',
    () async {
      const work = AnimeCard(
        id: 'anilist:1',
        canonicalTitle: 'Exemple',
        kind: 'tv',
        status: 'releasing',
      );
      final now = DateTime.now().toUtc();
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            handler.resolve(
              Response<String>(
                requestOptions: options,
                statusCode: 200,
                data:
                    '''<rss xmlns:n="https://nyaa.si/xmlns/nyaa"><channel>
        <item><title>Exemple S01E02 VOSTFR 1080p</title><n:infoHash>${'a' * 40}</n:infoHash><pubDate>${HttpDate.format(now)}</pubDate></item>
        </channel></rss>''',
              ),
            );
          },
        ),
      );
      final catalog = desktop(client: NyaaClient(dio));
      final started = Completer<void>();
      final response = Completer<List<HomeSection>>();
      when(metadata.home).thenAnswer((_) {
        started.complete();
        return response.future;
      });
      when(metadata.schedule).thenAnswer(
        (_) async => [
          SimulcastEntry(anime: work, episodeNumber: 2, airsAt: now),
        ],
      );
      final full = catalog.refreshHome();
      await started.future.timeout(const Duration(seconds: 3));
      await catalog.refreshReleases();
      response.complete([
        HomeSection(
          key: 'latest_episodes',
          title: 'Sorties',
          items: [work],
          episodeNumbers: {work.id: 1},
          airedAt: {work.id: now.subtract(const Duration(days: 7))},
        ),
      ]);
      await full;
      final sections = await catalog.cache.watchHomeSections().first;
      for (final key in ['_airings', 'latest_episodes']) {
        expect(
          sections
              .where((s) => s.key == key)
              .firstOrNull
              ?.episodeNumbers[work.id],
          2,
          reason: key,
        );
      }
    },
  );

  test('la veille RSS rattrape le planning et réveille les deux rangées en une requête', () async {
    const work = AnimeCard(
      id: 'anilist:1',
      canonicalTitle: 'Exemple',
      kind: 'tv',
      status: 'releasing',
      episodeCount: 12,
    );
    final now = DateTime.now().toUtc();
    final dio = Dio();
    final requests = <Uri>[];
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          requests.add(options.uri);
          handler.resolve(
            Response<String>(
              requestOptions: options,
              statusCode: 200,
              data:
                  '''
      <rss xmlns:n="https://nyaa.si/xmlns/nyaa"><channel>
        <item><title>Exemple S01E02 VOSTFR 1080p</title><n:infoHash>${'a' * 40}</n:infoHash><pubDate>${HttpDate.format(now)}</pubDate></item>
        <item><title>Exemple S01E03 VOSTFR 720p</title><n:infoHash>${'b' * 40}</n:infoHash><pubDate>${HttpDate.format(now)}</pubDate></item>
      </channel></rss>''',
            ),
          );
        },
      ),
    );
    final catalog = desktop(client: NyaaClient(dio));
    when(metadata.schedule).thenAnswer(
      (_) async => [
        SimulcastEntry(
          anime: work,
          episodeNumber: 2,
          airsAt: now.subtract(const Duration(minutes: 10)),
        ),
        SimulcastEntry(
          anime: work,
          episodeNumber: 3,
          airsAt: now.add(const Duration(days: 1)),
        ),
      ],
    );
    await catalog.cache.replaceHomeSections([
      HomeSection(
        key: '_airings',
        title: 'Diffusions',
        items: [work],
        episodeNumbers: {work.id: 1},
        airedAt: {work.id: now.subtract(const Duration(days: 7))},
      ),
    ]);
    await db.episodeProgressDao.upsert(
      EpisodeProgressTableCompanion.insert(
        episodeId: episode.id,
        animeId: work.id,
        updatedAt: now,
        isCompleted: const Value(true),
      ),
    );
    final next = catalog.watchNextEpisodes().firstWhere(
      (rows) => rows.isNotEmpty,
    );
    final latest = catalog.watchHomeSections().firstWhere(
      (rows) => rows.isNotEmpty,
    );
    await Future.wait([catalog.refreshReleases(), catalog.refreshReleases()]);
    expect(requests.single.query, 'page=rss&c=1_0&u=Tsundere-Raws');
    expect(
      (await next.timeout(const Duration(seconds: 3))).single.episodeNumber,
      2,
    );
    expect(
      (await latest.timeout(const Duration(seconds: 3)))
          .single
          .episodeNumbers[work.id],
      2,
    );
    expect(
      (await db.select(db.vostfrProofs).get()).single.episodeId,
      '${work.id}:s1:e2',
    );
    verifyNever(metadata.home);
    verify(metadata.schedule).called(1);
    await catalog.store.save(SourcePlugin.nyaa().change(enabled: false));
    await catalog.refreshReleases();
    expect(await catalog.watchNextEpisodes().first, isEmpty);
    expect(await catalog.watchHomeSections().first, isEmpty);
  });
  test('une publication après ouverture réveille À suivre et Derniers épisodes sans rouvrir l’accueil', () async {
    final catalog = desktop();
    final now = DateTime.now().toUtc();
    var number = 1;
    HomeSection releases() => HomeSection(
      key: 'latest_episodes',
      title: 'Sorties',
      items: const [
        AnimeCard(
          id: 'anilist:1',
          canonicalTitle: 'Exemple',
          kind: 'tv',
          status: 'releasing',
          episodeCount: 12,
        ),
      ],
      episodeNumbers: {card.id: number},
      airedAt: {card.id: now},
    );
    when(metadata.home).thenAnswer((_) async => [releases()]);
    when(() => nyaa.published(any(), any()))
        .thenAnswer((_) async => releases());
    await db.episodeProgressDao.upsert(
      EpisodeProgressTableCompanion.insert(
        episodeId: episode.id,
        animeId: card.id,
        updatedAt: now,
        isCompleted: const Value(true),
      ),
    );
    await catalog.refreshHome();
    expect(await catalog.watchHomeSections().first, isEmpty);
    expect(await catalog.watchNextEpisodes().first, isEmpty);
    final next = catalog.watchNextEpisodes().firstWhere(
      (items) => items.isNotEmpty,
    );
    final latest = catalog.watchHomeSections().firstWhere(
      (items) => items.isNotEmpty,
    );
    number = 2;
    await catalog.refreshHome();
    expect((await next).single.episodeNumber, 2);
    expect((await latest).single.episodeNumbers[card.id], 2);
  });
  test('reprise AniList sur mobile : API choisie par TMDB typé et numéro vérifié, jamais par titre', () async {
    final api = SourcePlugin.api('https://perso.example');
    await app.read(pluginStoreProvider).save(api);
    final client = await app.read(sourceAccountsProvider).client(api);
    const raw = 'acade1ff-be51-4037-9f52-de3b4ea292bf';
    const ep = 'eed435cf-4fc7-4ee3-a729-4a571d8ae372';
    const release = '44209836-6cf4-4747-8416-130c02c5e72a';
    when(() => metadata.reference(episode.id))
        .thenAnswer((_) async => (tmdb: 77, type: 'tv', season: 2, episode: 3));
    final paths = <String>[];
    client.dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) {
          paths.add(request.path);
          final Object data = switch (request.path) {
            '/api/search' => [
              {
                'anime_id': ep,
                'title': 'Exemple',
                'tmdb_id': 77,
                'media_type': 'movie',
              },
              {
                'anime_id': raw,
                'title': 'Exemple',
                'tmdb_id': 77,
                'media_type': 'tv',
              },
            ],
            '/api/anime/$raw' => {
              'id': raw,
              'canonical_title': 'Exemple',
              'tmdb_id': 77,
              'media_type': 'tv',
              'kind': 'tv',
              'status': 'finished',
              'episodes': [
                {'id': raw, 'season_number': 1, 'episode_number': 1},
                {'id': ep, 'season_number': 2, 'episode_number': 3},
              ],
            },
            '/api/episodes/$ep/sources' => {
              'episode_id': ep,
              'default_source': {
                'id': release,
                'info_hash': 'a' * 40,
                'magnet_uri': 'magnet:?xt=urn:btih:${'a' * 40}',
                'resolution': '1080p',
                'video_codec': 'avc',
                'audio_codec': 'aac',
                'language_kind': 'vostfr',
                'source_platform': 'web',
                'size_bytes': 15000,
                'seeders': 4,
                'leechers': 1,
              },
            },
            '/api/episodes/$ep/stream' => {'url': '/media/stream'},
            '/api/episodes/$ep/skips' => {
              'segments': [
                {'kind': 'ed', 'start': 85, 'end': 100},
              ],
            },
            _ => throw StateError(request.path),
          };
          handler.resolve(
            Response(requestOptions: request, data: data, statusCode: 200),
          );
        },
      ),
    );
    final catalog = app.read(catalogRepositoryProvider) as LocalCatalog;
    await catalog.getAnime(card.id);
    await Future.wait([
      catalog.warmEpisode(anime, episode),
      catalog.warmEpisode(anime, episode),
    ]);
    expect(paths.where((p) => p.endsWith('/sources')), hasLength(1));
    final before = paths.length;
    app.invalidate(catalogRepositoryProvider);
    final reopened = LocalCatalog(
      profileKey: catalog.profileKey,
      cache: catalog.cache,
      store: catalog.store,
      accounts: catalog.accounts,
      metadata: catalog.metadata,
      nyaa: catalog.nyaa,
      settings: catalog.settings,
      sync: catalog.sync,
    );
    final result = await reopened.getEpisodeSources(episode.id);
    expect(result.valueOrNull?.episodeId, episode.id);
    expect((await catalog.watchBrowseIndex().first).keys, [card.id]);
    final source = result.valueOrNull!.defaultSource!;
    await catalog.getEpisodeSources(episode.id);
    expect(paths.skip(before), isEmpty);
    expect(
      (await reopened.prepareStream(
        episode.id,
        releaseId: source.id,
      )).valueOrNull?.url,
      'https://perso.example/media/stream',
    );
    Future<List<String>> endings() async => (await reopened.getEpisodeSkips(
      episode.id,
      releaseId: source.id,
    )).valueOrNull!.map((s) => s.kind).toList();
    expect(await endings(), ['ed']);
    await app.read(pluginStoreProvider).save(api.change(enabled: false));
    expect(await endings(), isEmpty);
    expect(await catalog.watchBrowseIndex().first, isEmpty);
    expect(await catalog.cachedSourceCount(card.id, episode.id), isNull);
    expect(
      (await catalog.prepareStream(episode.id, releaseId: source.id)).isErr,
      isTrue,
    );
    expect(paths, hasLength(5));
    await app
        .read(pluginStoreProvider)
        .save(api.change(enabled: true, url: 'https://autre.example'));
    expect(await endings(), isEmpty);
    expect(await catalog.cachedSourceCount(card.id, episode.id), isNull);
    await app.read(pluginStoreProvider).save(api.change(enabled: true));
    expect(await catalog.cachedSourceCount(card.id, episode.id), 1);
    final results = (await catalog.searchEverywhere('Exemple')).valueOrNull!;
    expect(
      results.map((h) => h.animeId),
      containsAll(['tmdb:movie:77', 'tmdb:tv:77']),
    );
    final portable = (await catalog.getAnime('tmdb:tv:77')).valueOrNull!;
    expect(portable.episodes.last.id, 'tmdb:tv:77:s2:e3');
    final versions = (await catalog.getEpisodeSources(
      portable.episodes.last.id,
    )).valueOrNull!;
    expect(versions.defaultSource?.id, source.id);
  });
  test(
    'le calendrier reste utilisable avec une API seule et sans requête Nyaa',
    () async {
      final catalog = app.read(catalogRepositoryProvider) as LocalCatalog;
      final api = SourcePlugin.api('https://perso.example');
      await catalog.store.save(api);
      await catalog.store.save(SourcePlugin.nyaa().change(enabled: false));
      final client = await app.read(sourceAccountsProvider).client(api);
      client.dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            handler.resolve(
              Response(
                requestOptions: request,
                data: {'sections': []},
                statusCode: 200,
              ),
            );
          },
        ),
      );
      final now = DateTime.now().toUtc();
      when(() => metadata.home()).thenAnswer(
        (_) async => [
          HomeSection(
            key: 'latest_episodes',
            title: 'Sorties',
            items: [card],
            episodeNumbers: {card.id: 2},
            airedAt: {card.id: now},
          ),
        ],
      );
      await db.episodeProgressDao.upsert(
        EpisodeProgressTableCompanion.insert(
          episodeId: episode.id,
          animeId: card.id,
          updatedAt: now,
          isCompleted: const Value(true),
        ),
      );
      await db
          .into(db.vostfrProofs)
          .insert(
            VostfrProof(
              source: '${api.id}@${api.url}',
              animeId: card.id,
              episodeId: '${card.id}:s1:e2',
              checkedAt: now,
            ),
          );
      await catalog.refreshHome();
      expect((await catalog.watchNextEpisodes().first).single.episodeNumber, 2);
      expect(await catalog.watchHomeSections().first, isEmpty);
      verifyNever(() => nyaa.published(any(), any()));
    },
  );
  test('API : la VOSTFR du milieu de saison valide la fiche et sa seule saison AniList', () async {
    final catalog = app.read(catalogRepositoryProvider) as LocalCatalog;
    final api = SourcePlugin.api('https://perso.example');
    await catalog.store.save(api);
    final client = await app.read(sourceAccountsProvider).client(api);
    const raw = 'acade1ff-be51-4037-9f52-de3b4ea292bf';
    String ep(int n) =>
        'eed435cf-4fc7-4ee3-a729-${n.toString().padLeft(12, '0')}';
    when(() => nyaa.available(any(), any())).thenAnswer((_) async => {});
    when(() => metadata.clips(card.id)).thenAnswer(
      (_) async => {
        for (var n = 1; n <= 12; n++)
          n: (
            title: null,
            image: null,
            reference: (tmdb: 77, type: 'tv', season: 2, episode: n + 12),
          ),
      },
    );
    client.dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) {
          final id = request.path.startsWith('/api/episodes/')
              ? request.path.split('/')[3]
              : '';
          final Object data = switch (request.path) {
            '/api/search' => [
              {
                'anime_id': raw,
                'title': 'Exemple',
                'tmdb_id': 77,
                'media_type': 'tv',
              },
            ],
            '/api/anime/by-tmdb/tv/77' => {'id': raw},
            '/api/anime/$raw' => {
              'id': raw,
              'canonical_title': 'Exemple',
              'tmdb_id': 77,
              'media_type': 'tv',
              'kind': 'tv',
              'status': 'finished',
              'episodes': [
                for (var n = 13; n <= 25; n++)
                  {
                    'id': ep(n),
                    'season_number': 2,
                    'episode_number': n,
                    'source_count': 1,
                  },
              ],
            },
            _ => {
              'episode_id': id,
              'default_source': {
                'id': raw,
                'info_hash': 'a' * 40,
                'magnet_uri': '',
                'resolution': '1080p',
                'video_codec': 'avc',
                'audio_codec': 'aac',
                'language_kind': id == ep(18) ? 'vostfr' : 'vf',
                'source_platform': 'web',
                'size_bytes': 15000,
                'seeders': 4,
                'leechers': 1,
              },
            },
          };
          handler.resolve(
            Response(requestOptions: request, data: data, statusCode: 200),
          );
        },
      ),
    );
    final hits = (await catalog.searchEverywhere('Exemple')).valueOrNull!;
    expect(
      hits.map((h) => h.animeId),
      unorderedEquals([card.id, 'tmdb:tv:77']),
    );
    final proofs = await db.select(db.vostfrProofs).get();
    expect(
      proofs.map((p) => p.episodeId),
      unorderedEquals(['${card.id}:s1:e6', 'tmdb:tv:77:s2:e18']),
    );
  });
  test('API personnelle : recherche, cache, lecture et désactivation sans appel au compte', () async {
    final api = SourcePlugin.api('https://perso.example').change(priority: 0);
    final store = app.read(pluginStoreProvider);
    await store.save(api);
    await store.save(SourcePlugin.nyaa().change(enabled: false));
    final client = await app.read(sourceAccountsProvider).client(api);
    const raw = 'acade1ff-be51-4037-9f52-de3b4ea292bf';
    const ep = 'eed435cf-4fc7-4ee3-a729-4a571d8ae372';
    const release = '44209836-6cf4-4747-8416-130c02c5e72a';
    final prefix = 'api:${api.id}:';
    final paths = <String>[];
    var language = 'vf';
    client.dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) {
          paths.add(request.path);
          expect(request.uri.host, 'perso.example');
          expect(request.headers.containsKey('Authorization'), isFalse);
          final Object data = switch (request.path) {
            '/api/search' => [
              {'anime_id': raw, 'title': 'Exemple', 'kind': 'tv'},
            ],
            '/api/anime/$raw' => {
              'id': raw,
              'canonical_title': 'Exemple',
              'kind': 'tv',
              'status': 'finished',
              'cover_image_url': '/media/cover',
              'genres': [
                {'slug': 'animation', 'name_fr': 'Animation'},
              ],
              'episodes': [
                {'id': ep, 'season_number': 1, 'episode_number': 1},
              ],
            },
            '/api/episodes/$ep/sources' => {
              'episode_id': ep,
              'default_source': {
                'id': release,
                'info_hash': 'a' * 40,
                'magnet_uri': 'magnet:?xt=urn:btih:${'a' * 40}',
                'resolution': '1080p',
                'video_codec': 'avc',
                'audio_codec': 'aac',
                'language_kind': language,
                'source_platform': 'web',
                'size_bytes': 15000,
                'seeders': 4,
                'leechers': 1,
              },
            },
            '/api/episodes/$ep/stream' => {'url': '/media/stream'},
            _ => throw StateError(request.path),
          };
          if (request.path.endsWith('/stream')) {
            expect(request.queryParameters['release_id'], release);
          }
          handler.resolve(
            Response(requestOptions: request, data: data, statusCode: 200),
          );
        },
      ),
    );
    final catalog = app.read(catalogRepositoryProvider);
    when(() => metadata.search('Exemple')).thenThrow(const FormatException());
    expect((await catalog.searchEverywhere('Exemple')).valueOrNull, isEmpty);
    language = 'vostfr';
    paths.clear();
    expect(
      (await catalog.searchEverywhere('Exemple')).valueOrNull!.single.animeId,
      '$prefix$raw',
    );
    final detail = (await catalog.getAnime('$prefix$raw')).valueOrNull!;
    expect(
      resolveArtwork(detail.coverImageUrl, [api]),
      'https://perso.example/media/cover',
    );
    expect(
      resolveArtwork(detail.coverImageUrl, [api.change(enabled: false)]),
      isNull,
    );
    expect(
      resolveArtwork(detail.coverImageUrl, [
        api.change(url: 'https://autre.example'),
      ]),
      isNull,
    );
    expect(resolveArtwork(detail.coverImageUrl, []), isNull);
    final id = detail.episodes.single.id;
    expect(id, '$prefix$ep');
    final source = (await catalog.getEpisodeSources(id))
        .valueOrNull!
        .defaultSource!;
    expect(source.id, '$prefix$release');
    expect(
      (await catalog.prepareStream(id, releaseId: source.id)).valueOrNull?.url,
      'https://perso.example/media/stream',
    );
    await store.save(api.change(enabled: false));
    expect((await catalog.getEpisodeSources(id)).isErr, isTrue);
    expect(
      (await catalog.prepareStream(id, releaseId: source.id)).isErr,
      isTrue,
    );
    expect(paths, [
      '/api/search',
      '/api/anime/$raw',
      '/api/episodes/$ep/sources',
      '/api/anime/$raw',
      '/api/episodes/$ep/stream',
    ]);
  });
  test('accueil, recherche, planning et fiche restent disponibles avec une preuve récente', () async {
    final catalog = app.read(catalogRepositoryProvider);
    final home = app.read(homeRepositoryProvider);
    expect((await home.refreshHome()).isOk, isTrue);
    when(() => nyaa.available(any(), any())).thenThrow(const FormatException());
    expect(
      (await home.watchHomeSections().first).single.items.single.id,
      card.id,
    );
    expect(
      (await catalog.searchEverywhere('Exemple')).valueOrNull!.single.animeId,
      card.id,
    );
    expect((await catalog.getSimulcast()).isOk, isTrue);
    expect((await catalog.getAnime(card.id)).isOk, isTrue);
    expect(
      (await db.catalogCacheDao.getAnime(card.id))!.episodes.single.id,
      episode.id,
    );
    await app
        .read(pluginStoreProvider)
        .save(SourcePlugin.nyaa().change(enabled: false));
    expect((await catalog.getEpisodeSources(episode.id)).isErr, isTrue);
    expect((await catalog.prepareStream(episode.id)).isErr, isTrue);
    verify(() => nyaa.available(any(), any())).called(1);
    verifyNoMoreInteractions(nyaa);
  });
  test('deux instances ont leurs propres sessions même si le domaine est identique', () async {
    final accounts = app.read(sourceAccountsProvider);
    final first = SourcePlugin.api('https://api.example');
    final other = SourcePlugin.api(first.url!);
    await accounts
        .storage(first)
        .save(
          userId: 'user',
          accessToken: 'secret',
          refreshToken: 'refresh',
          deviceId: 'mac',
        );
    expect(await accounts.connected(first), isTrue);
    expect(await accounts.connected(other), isFalse);
    expect(
      await accounts.connected(first.change(url: 'https://new.example')),
      isFalse,
    );
    expect(await app.read(tokenStorageProvider).session, isNull);
  });
}
