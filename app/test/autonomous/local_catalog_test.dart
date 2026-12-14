import 'dart:async';

import 'package:anima/core/di/providers.dart';
import 'package:anima/data/local/daos/catalog_cache_dao.dart';
import 'package:anima/data/local/database.dart';
import 'package:anima/data/sources/plugins.dart';
import 'package:anima/data/sources/metadata.dart';
import 'package:anima/data/sources/local_catalog.dart';
import 'package:anima/data/sources/nyaa.dart';
import 'package:anima/domain/entities/anime.dart';
import 'package:anima/domain/entities/episode.dart';
import 'package:anima/domain/repositories/catalog_repository.dart';
import 'package:anima/features/catalog/catalog_controller.dart';
import 'package:anima/features/home/home_controller.dart';
import 'package:anima/main.dart';
import 'package:drift/drift.dart' show Value;
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Metadata extends Mock implements MetadataClient {}

class _Nyaa extends Mock implements NyaaClient {}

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
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    db = AppDatabase.inMemory();
    french = false;
    addTearDown(db.close);
    metadata = _Metadata();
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
    when(() => nyaa.latest()).thenThrow(const FormatException());
  });
  tearDown(() {
    expect(traffic, isEmpty);
  });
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
      isNull,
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
    verify(() => metadata.home()).called(2);
    verify(() => nyaa.latest()).called(1);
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
            _ => throw StateError(request.path),
          };
          handler.resolve(
            Response(requestOptions: request, data: data, statusCode: 200),
          );
        },
      ),
    );
    final catalog = app.read(catalogRepositoryProvider);
    final result = await catalog.getEpisodeSources(episode.id);
    expect(result.valueOrNull?.episodeId, episode.id);
    final source = result.valueOrNull!.defaultSource!;
    final before = paths.length;
    await catalog.getEpisodeSources(episode.id);
    expect(paths.skip(before), ['/api/episodes/$ep/sources']);
    expect(
      (await catalog.prepareStream(
        episode.id,
        releaseId: source.id,
      )).valueOrNull?.url,
      'https://perso.example/media/stream',
    );
    await app.read(pluginStoreProvider).save(api.change(enabled: false));
    expect(
      (await catalog.prepareStream(episode.id, releaseId: source.id)).isErr,
      isTrue,
    );
    expect(paths, hasLength(5));
    await app.read(pluginStoreProvider).save(api.change(enabled: true));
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
                'language_kind': 'vostfr',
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
    expect(paths, hasLength(4));
  });
  test('accueil, recherche, planning et fiche restent disponibles en cas de panne Nyaa', () async {
    final catalog = app.read(catalogRepositoryProvider);
    final home = app.read(homeRepositoryProvider);
    expect((await home.refreshHome()).isOk, isTrue);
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
    verify(() => nyaa.latest()).called(1);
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
