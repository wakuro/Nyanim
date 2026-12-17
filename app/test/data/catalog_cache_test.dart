import 'dart:async';

import 'package:anima/core/config/app_config.dart';
import 'package:anima/core/di/providers.dart';
import 'package:anima/data/local/database.dart';
import 'package:anima/data/remote/api_client.dart';
import 'package:anima/data/repositories/catalog_repository_impl.dart';
import 'package:anima/data/repositories/home_repository_impl.dart';
import 'package:anima/domain/entities/anime.dart';
import 'package:anima/domain/entities/episode.dart';
import 'package:anima/domain/repositories/catalog_repository.dart';
import 'package:anima/features/catalog/catalog_controller.dart';
import 'package:anima/features/search/title_search.dart';
import 'package:dio/dio.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('À suivre attend tous les épisodes de la saison précédente', () async {
    final db = AppDatabase.inMemory();
    addTearDown(db.close);
    final dao = db.catalogCacheDao;
    const first = 'anilist:154587';
    const second = 'anilist:182255';
    await dao.upsertCards(const [
      AnimeCard(
        id: first,
        canonicalTitle: 'Frieren',
        kind: 'tv',
        status: 'finished',
        episodeCount: 3,
      ),
    ]);
    final section = HomeSection(
      key: '_airings',
      title: 'Diffusions',
      items: const [
        AnimeCard(
          id: second,
          canonicalTitle: 'Frieren 2',
          kind: 'tv',
          status: 'releasing',
        ),
      ],
      episodeNumbers: const {second: 4},
      airedAt: {second: DateTime.now().toUtc()},
    );
    Future<void> save(String id, int n, bool complete) =>
        db.episodeProgressDao.upsert(
          EpisodeProgressTableCompanion.insert(
            episodeId: '$id:s1:e$n',
            animeId: id,
            isCompleted: Value(complete),
            progressSeconds: const Value(120),
            updatedAt: DateTime.now(),
          ),
        );
    await save(first, 1, true);
    await save(first, 3, true);
    expect(await dao.watchNextEpisodes(section).first, isEmpty);
    await save(first, 2, true);
    expect(
      (await dao.watchNextEpisodes(section).first).single.episodeId,
      '$second:s1:e1',
    );
    await save(second, 1, false);
    expect(await dao.watchNextEpisodes(section).first, isEmpty);
    await save(second, 1, true);
    expect(
      (await dao.watchNextEpisodes(section).first).single.episodeId,
      '$second:s1:e2',
    );
  });
  test('À suivre : prochain inédit sans sauter un épisode, puis passage en reprise', () async {
    final db = AppDatabase.inMemory();
    addTearDown(db.close);
    final dao = db.catalogCacheDao;
    const show = AnimeCard(
      id: 'anilist:5',
      canonicalTitle: 'Série',
      kind: 'tv',
      status: 'releasing',
    );
    final date = DateTime.now().toUtc().subtract(const Duration(hours: 2));
    await dao.replaceHomeSections([
      HomeSection(
        key: 'latest_episodes',
        title: 'Sorties',
        items: [show],
        episodeNumbers: {show.id: 12},
        airedAt: {show.id: date},
      ),
    ]);
    final section = (await dao.watchHomeSections().first).single;
    expect(section.airedAt[show.id], date);
    Future<void> save(int n, bool complete) => db.episodeProgressDao.upsert(
      EpisodeProgressTableCompanion.insert(
        episodeId: 'anilist:5:s1:e$n',
        animeId: show.id,
        isCompleted: Value(complete),
        progressSeconds: const Value(120),
        updatedAt: DateTime.now(),
      ),
    );
    expect(await dao.watchNextEpisodes(section).first, isEmpty);
    await save(10, true);
    final next = (await dao.watchNextEpisodes(section).first).single;
    expect(next.episodeId, 'anilist:5:s1:e11');
    expect(next.progressSeconds, 0);
    await dao.upsertAnime(
      Anime(
        id: show.id,
        canonicalTitle: show.canonicalTitle,
        kind: 'tv',
        status: 'releasing',
        episodes: [
          Episode(
            id: next.episodeId,
            seasonNumber: 1,
            episodeNumber: 11,
            thumbnailUrl: 'preview',
            stillImageUrl: 'original',
          ),
        ],
      ),
    );
    await db.episodeProgressDao.upsert(
      EpisodeProgressTableCompanion.insert(
        episodeId: next.episodeId,
        animeId: show.id,
        progressSeconds: const Value(12),
        updatedAt: DateTime.now(),
      ),
    );
    expect(await dao.watchNextEpisodes(section).first, isEmpty);
    expect(
      (await dao.watchContinueWatching().first).single.thumbnailUrl,
      'original',
    );
    expect(
      (await dao.watchContinueWatching().first).single.episodeId,
      next.episodeId,
    );
    await save(11, true);
    expect(
      (await dao.watchNextEpisodes(section).first).single.episodeNumber,
      12,
    );
    await save(12, true);
    expect(await dao.watchNextEpisodes(section).first, isEmpty);
    await save(8, true);
    expect(
      (await dao.watchNextEpisodes(section).first).single.episodeNumber,
      9,
    );
  });
  test(
    'numéro du dernier épisode conservé hors ligne, uniquement sur sa rangée',
    () async {
      final db = AppDatabase.inMemory();
      addTearDown(db.close);
      const card = AnimeCard(
        id: 'anilist:21',
        canonicalTitle: 'One Piece',
        kind: 'tv',
        status: 'releasing',
      );
      await db.catalogCacheDao.replaceHomeSections(const [
        HomeSection(
          key: 'latest_episodes',
          title: 'Derniers épisodes sortis',
          items: [card],
          episodeNumbers: {'anilist:21': 1200},
        ),
        HomeSection(key: 'top_month', title: 'Top', items: [card]),
      ]);
      final rows = await db.catalogCacheDao.watchHomeSections().first;
      expect(rows.first.episodeNumbers[card.id], 1200);
      expect(rows.first.items.single.episodeCount, null);
      expect(rows.last.episodeNumbers, isEmpty);
    },
  );
  test('ancien serveur : un seul enrichissement par titre et priorité au choix personnel', () async {
    final db = AppDatabase.inMemory();
    addTearDown(db.close);
    final dio = Dio(BaseOptions(baseUrl: 'https://test.invalid'));
    addTearDown(dio.close);
    final requests = <String>[];
    final card = <String, dynamic>{
      'id': 'a',
      'canonical_title': 'La mer',
      'kind': 'tv',
      'status': 'finished',
      'banner_image_url': '/hd.jpg',
      'average_score': 8.9,
      'logo_image_url': '/logo.png',
    };
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) {
          requests.add(request.path);
          final custom = request.path.contains('/b/');
          handler.resolve(
            Response(
              requestOptions: request,
              data: <String, dynamic>{
                if (request.path == '/api/home') ...{
                  'generated_at': '2026-12-10',
                  'season_year': 2026,
                  'season_name': 'fall',
                  'sections': [
                    {
                      'key': 'top_month',
                      'title': 'Top',
                      'items': [
                        card,
                        card,
                        {...card, 'id': 'b'},
                      ],
                    },
                  ],
                } else if (request.path.endsWith('/images')) ...{
                  'anime_id': custom ? 'b' : 'a',
                  'banner_image_url': custom
                      ? '/perso.jpg'
                      : card['banner_image_url'],
                  'default_banner_image_url': '/hd.jpg',
                  'images': [
                    {
                      'kind': 'backdrop',
                      'path': '/uhd.jpg',
                      'full_url': '/uhd.jpg',
                      'thumb_url': '/thumb.jpg',
                      'width': 3840,
                      'height': 2160,
                    },
                  ],
                } else ...{
                  ...card,
                  'synopsis': 'Une île.',
                  'episode_run_time': [24],
                },
              },
            ),
          );
        },
      ),
    );
    final repo = HomeRepositoryImpl(dio: dio, cache: db.catalogCacheDao);
    await repo.refreshHome();
    final items = (await repo.watchHomeSections().first).single.items;
    expect(items.first.bannerUhd, isTrue);
    expect(items.first.bannerImageUrl, 'https://test.invalid/uhd.jpg');
    expect(items.first.durationMinutes, 24);
    expect(items.last.bannerUhd, isFalse);
    expect(requests.where((s) => s.endsWith('/a/images')), hasLength(1));
    expect(requests, isNot(contains('/api/anime/b')));
    card['banner_image_url'] = '/media/choix.jpg';
    await repo.refreshHome();
    final corrected = (await repo.watchHomeSections().first).single.items.first;
    expect(corrected.bannerImageUrl, 'https://test.invalid/media/choix.jpg');
    expect(corrected.bannerUhd, isFalse);
  });
  test(
    'la preuve UHD reste liée au bon fond et le planning ne la remplace pas',
    () async {
      final db = AppDatabase.inMemory();
      addTearDown(db.close);
      final dio = Dio(BaseOptions(baseUrl: 'https://test.invalid'));
      addTearDown(dio.close);
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            expect(request.path, '/api/home');
            handler.resolve(
              Response(
                requestOptions: request,
                data: <String, dynamic>{
                  'generated_at': '2026-12-10',
                  'season_year': 2026,
                  'season_name': 'fall',
                  'sections': [
                    {
                      'key': 'top_month',
                      'title': 'Top',
                      'items': [
                        {
                          'id': 'a',
                          'canonical_title': 'La mer',
                          'kind': 'tv',
                          'status': 'finished',
                          'banner_image_url': '/uhd.jpg',
                          'banner_uhd': true,
                          'duration_minutes': 24,
                          'synopsis': 'Une île.',
                          'genres': [
                            {'slug': 'mer', 'name_fr': 'Mer'},
                          ],
                          'number_of_episodes': 12,
                          'average_score': 8.9,
                          'logo_image_url': '/logo.png',
                        },
                      ],
                    },
                  ],
                },
              ),
            );
          },
        ),
      );
      final cache = db.catalogCacheDao;
      final repo = HomeRepositoryImpl(dio: dio, cache: cache);
      await repo.refreshHome();
      Future<AnimeCard> read() async =>
          (await repo.watchHomeSections().first).single.items.single;
      final card = await read();
      expect(card.synopsis, 'Une île.');
      expect(card.genres, ['Mer']);
      expect(card.durationMinutes, 24);
      expect(card.bannerUhd, isTrue);
      expect(card.episodeCount, 12);
      await cache.upsertCards(const [
        AnimeCard(
          id: 'a',
          canonicalTitle: 'La mer',
          kind: 'tv',
          status: 'finished',
          bannerImageUrl: 'https://test.invalid/sd.jpg',
        ),
      ]);
      expect((await read()).bannerImageUrl, 'https://test.invalid/uhd.jpg');
      await cache.upsertAnime(
        const Anime(
          id: 'a',
          canonicalTitle: 'La mer',
          kind: 'tv',
          status: 'finished',
          episodes: [],
          bannerImageUrl: 'https://test.invalid/manual.jpg',
        ),
      );
      expect((await read()).bannerUhd, isFalse);
    },
  );
  test(
    'une correction dépasse la lecture en cours sans rétablir son ancien titre',
    () async {
      final db = AppDatabase.inMemory();
      addTearDown(db.close);
      const config = AppConfig(
        apiBaseUrl: 'https://test.invalid',
        environment: AppEnvironment.dev,
      );
      final storage = TokenStorage(
        const FlutterSecureStorage(),
        serverUrl: config.apiBaseUrl,
      );
      addTearDown(storage.dispose);
      final api = ApiClient(config: config, tokenStorage: storage);
      addTearDown(api.dio.close);
      final repository = CatalogRepositoryImpl(
        api: api,
        cache: db.catalogCacheDao,
      );
      final started = Completer<void>();
      final searches = Completer<void>();
      var searching = 0;
      final release = Completer<void>();
      var reads = 0;
      api.dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) async {
            if (request.method == 'PATCH') {
              handler.resolve(
                Response(requestOptions: request, data: <String, dynamic>{}),
              );
              return;
            }
            if (request.queryParameters.containsKey('q')) {
              if (++searching == 2) searches.complete();
              await release.future;
              handler.resolve(
                Response(
                  requestOptions: request,
                  data: [
                    if (request.path == '/api/search')
                      {
                        'anime_id': 'a',
                        'title': 'Ancien',
                        'tmdb_id': 42,
                        'cover_image_url': '/avant.jpg',
                      }
                    else
                      {
                        'id': 'a',
                        'canonical_title': 'Ancien',
                        'kind': 'tv',
                        'status': 'finished',
                      },
                  ],
                ),
              );
              return;
            }
            expect(request.queryParameters['compact'], isTrue);
            final old = ++reads == 1;
            if (old) {
              started.complete();
              await release.future;
            }
            handler.resolve(
              Response(
                requestOptions: request,
                data: <String, dynamic>{
                  'id': 'a',
                  'canonical_title': old ? 'Ancien' : 'Corrigé',
                  'kind': 'tv',
                  'status': 'finished',
                },
              ),
            );
          },
        ),
      );
      final old = repository.getAnime('a');
      await started.future;
      final shared = repository.getAnime('a');
      final quick = repository.search('Ancien');
      final remote = repository.searchEverywhere('Ancien');
      await searches.future;
      final session = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          catalogRepositoryProvider.overrideWithValue(repository),
        ],
      );
      addTearDown(session.dispose);
      final edit = session.read(editDetailProvider)(
        'a',
        (repo) => repo.setAnimeOverride('a', title: 'Corrigé'),
      );
      try {
        final card = await db.catalogCacheDao
            .watchCard('a')
            .firstWhere((card) => card?.canonicalTitle == 'Corrigé')
            .timeout(const Duration(seconds: 2), onTimeout: () => null);
        expect(card?.canonicalTitle, 'Corrigé');
      } finally {
        release.complete();
        await Future.wait([old, shared, edit, quick, remote]);
      }
      expect((await quick).valueOrNull, isEmpty);
      expect((await remote).valueOrNull, isEmpty);
      expect((await db.catalogCacheDao.getCard('a'))?.coverImageUrl, null);
      expect(reads, 2);
      expect(
        session.read(recentDetailsProvider)['a']?.canonicalTitle,
        'Corrigé',
      );
      expect(
        (await db.catalogCacheDao.getCard('a'))?.canonicalTitle,
        'Corrigé',
      );
    },
  );
  test(
    'la fiche hors ligne reprend le dernier lot complet, sans épisodes retirés',
    () async {
      final db = AppDatabase.inMemory();
      addTearDown(db.close);
      final cache = db.catalogCacheDao;
      for (final n in [2, 1]) {
        await cache.upsertAnime(
          Anime(
            id: 'a',
            canonicalTitle: 'Nana',
            kind: 'tv',
            status: 'finished',
            genres: const ['Musique'],
            seasons: [AnimeSeasonInfo(seasonNumber: n, title: 'Partie $n')],
            episodes: [
              Episode(
                id: 'ep$n',
                seasonNumber: n,
                episodeNumber: 1,
                sourceCount: 3,
                overviewFr: 'Le départ',
              ),
            ],
          ),
        );
      }
      final cached = await cache.getAnime('a');
      expect(cached!.seasons.single.title, 'Partie 1');
      expect(cached.episodes.single.id, 'ep1');
      expect(cached.episodes.single.overviewFr, 'Le départ');
      expect(cached.genres, ['Musique']);
    },
  );
  test(
    'un format personnalisé ne change pas l’identité TMDB en cache',
    () async {
      final db = AppDatabase.inMemory();
      addTearDown(db.close);
      const serie = SearchHit(
        title: 'Nana',
        animeId: 's',
        kind: 'movie',
        mediaType: 'tv',
        tmdbId: 7,
      );
      const film = SearchHit(
        title: 'Nana',
        kind: 'movie',
        mediaType: 'movie',
        tmdbId: 7,
      );
      final search = TitleSearch('Nana');
      final online = search.results({}, [serie, film], SearchKind.all);
      expect(online.map((h) => h.mediaType), ['tv', 'movie']);
      await db.catalogCacheDao.upsertCards([serie.toCard()], fromSearch: true);
      await db.catalogCacheDao.upsertAnime(
        const Anime(
          id: 's',
          canonicalTitle: 'Nana',
          kind: 'movie',
          status: 'finished',
          episodes: [],
        ),
      );
      final index = await db.catalogCacheDao.watchCardIndex().first;
      final hits = search.results(index, [
        film,
        const SearchHit(title: 'Nana', tmdbId: 7),
      ], SearchKind.all);
      expect(hits.singleWhere((h) => h.mediaType == 'tv').animeId, 's');
      expect(hits.singleWhere((h) => h.mediaType == 'movie').animeId, null);
    },
  );

  test('une recherche distante ne remplace pas le titre original et reste utilisable si le cache refuse l’écriture', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final cache = db.catalogCacheDao;
    await cache.upsertCards(const [
      AnimeCard(
        id: 'a',
        canonicalTitle: 'Attack on Titan',
        titleFr: 'L’Attaque des Titans',
        kind: 'tv',
        status: 'finished',
      ),
    ]);
    const config = AppConfig(
      apiBaseUrl: 'https://test.invalid',
      environment: AppEnvironment.dev,
    );
    final storage = TokenStorage(
      const FlutterSecureStorage(),
      serverUrl: config.apiBaseUrl,
    );
    addTearDown(storage.dispose);
    final api = ApiClient(config: config, tokenStorage: storage);
    addTearDown(api.dio.close);
    api.dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          handler.resolve(
            Response(
              requestOptions: options,
              data: [
                {
                  'anime_id': 'a',
                  'title': 'L’Attaque des Titans',
                  'tmdb_id': 42,
                },
                {
                  'anime_id': 'b',
                  'title': 'Géant',
                  'matched_title': 'Titan',
                  'tmdb_id': 43,
                },
              ],
            ),
          );
        },
      ),
    );
    final repository = CatalogRepositoryImpl(api: api, cache: cache);
    final response = await repository.searchEverywhere('titan');
    expect(response.isOk, isTrue);
    final cards = await cache.watchCardIndex().first;
    final hits = TitleSearch('titan')
        .results(cards, response.valueOrNull!, SearchKind.all);
    expect(hits.first.title, 'Géant');
    expect(hits.first.titleRomaji, 'Titan');
    expect(cards['b']!.titleRomaji, null);
    expect(TitleSearch('attack').matches(cards['a']!), isTrue);
    expect(cards['b']!.tmdbId, 43);
    await db.customStatement('PRAGMA query_only = ON');
    final online = await repository.searchEverywhere('titan');
    expect(online.valueOrNull?.length, 2);
  });

  test('la recherche conserve les alias du cache et reconnaît une fiche TMDB déjà ouverte', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    await db.catalogCacheDao.upsertAnime(
      const Anime(
        id: 'a',
        canonicalTitle: 'Mon voisin Totoro',
        titleRomaji: 'Tonari no Totoro',
        titleNative: 'となりのトトロ',
        titleEnglish: 'My Neighbor Totoro',
        kind: 'movie',
        tmdbId: 7,
        tmdbType: 'movie',
        status: 'finished',
        episodes: [],
      ),
    );
    await db.catalogCacheDao.upsertCards([
      const SearchHit(
        animeId: 'a',
        title: 'Mon voisin Totoro',
        kind: 'movie',
        mediaType: 'movie',
      ).toCard(),
    ]);
    final index = await db.catalogCacheDao.watchCardIndex().first;
    for (final query in ['Tonari', 'となり', 'My Neighbor']) {
      final search = TitleSearch(query);
      expect(search.matches(index['a']!), isTrue, reason: query);
      expect(search.results(index, [], SearchKind.all).single.animeId, 'a');
    }
    final hits = TitleSearch('Totoro').results(index, const [
      SearchHit(tmdbId: 7, mediaType: 'movie', title: 'Totoro'),
      SearchHit(tmdbId: 7, mediaType: 'tv', title: 'Totoro'),
    ], SearchKind.all);
    expect(hits.map((hit) => hit.animeId), ['a', null]);
    expect(hits.last.mediaType, 'tv');
  });

  test('un lot réseau concurrent partage les fiches manquantes', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final dao = db.catalogCacheDao;
    final started = Completer<void>();
    final releaseResponse = Completer<void>();
    final requested = <List<String>>[];
    const config = AppConfig(
      apiBaseUrl: 'https://test.invalid',
      environment: AppEnvironment.dev,
    );
    final storage = TokenStorage(
      const FlutterSecureStorage(),
      serverUrl: config.apiBaseUrl,
    );
    addTearDown(storage.dispose);
    final api = ApiClient(config: config, tokenStorage: storage);
    final dio = api.dio;
    addTearDown(dio.close);
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) async {
          expect(options.path, '/api/anime/cards');
          final ids = options.queryParameters['ids'] as List<String>;
          requested.add(ids);
          if (!started.isCompleted) started.complete();
          await releaseResponse.future;
          handler.resolve(
            Response(
              requestOptions: options,
              data: [
                for (final id in ids)
                  {
                    'id': id,
                    'canonical_title': id,
                    'kind': 'tv',
                    'status': 'finished',
                  },
              ],
            ),
          );
        },
      ),
    );
    final repository = CatalogRepositoryImpl(api: api, cache: dao);
    final first = repository.cacheMissingCards(['a', 'b']);
    await started.future;
    final second = repository.cacheMissingCards(['b', 'c']);
    releaseResponse.complete();

    expect((await first).isOk, isTrue);
    expect((await second).isOk, isTrue);
    expect((await repository.cacheMissingCards(['a', 'b', 'c'])).isOk, isTrue);
    expect(requested, [
      ['a', 'b'],
      ['c'],
    ]);
    expect(await dao.cachedCardIds(['a', 'b', 'c']), {'a', 'b', 'c'});
  });

  test(
    'les cartes locales suivent les ajouts et retraits de la bibliothèque',
    () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      await db.catalogCacheDao.upsertCards([
        const AnimeCard(
          id: 'a',
          canonicalTitle: 'A',
          kind: 'tv',
          status: 'finished',
        ),
        const AnimeCard(
          id: 'b',
          canonicalTitle: 'B',
          kind: 'tv',
          status: 'finished',
        ),
      ]);
      final cards = StreamIterator(db.catalogCacheDao.watchLibraryCards());
      addTearDown(cards.cancel);
      expect(await cards.moveNext(), isTrue);
      expect(cards.current, isEmpty);

      final state = AnimeStatesCompanion.insert(
        animeId: 'a',
        status: 'watching',
        updatedAt: DateTime.utc(2026),
      );
      await db.animeStateDao.upsert(state);
      expect(
        await cards.moveNext().timeout(const Duration(seconds: 5)),
        isTrue,
      );
      expect(cards.current.keys, ['a']);

      await db.animeStateDao.upsert(
        state.copyWith(isDeleted: const Value(true)),
      );
      expect(
        await cards.moveNext().timeout(const Duration(seconds: 5)),
        isTrue,
      );
      expect(cards.current, isEmpty);
    },
  );

  test(
    'une affiche corrigée actualise les sections sans les réécrire',
    () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      const anime = AnimeCard(
        id: 'a',
        canonicalTitle: 'A',
        kind: 'tv',
        status: 'finished',
        coverImageUrl: 'old',
      );
      await db.catalogCacheDao.replaceHomeSections([
        const HomeSection(key: 'top', title: 'Top', items: [anime]),
      ]);

      final changes = StreamIterator(
        db.catalogCacheDao.watchHomeSections().map(
          (sections) => sections.single.items.single.coverImageUrl,
        ),
      );
      addTearDown(changes.cancel);
      expect(await changes.moveNext(), isTrue);
      expect(changes.current, 'old');
      await db.catalogCacheDao.upsertCards([
        const AnimeCard(
          id: 'a',
          canonicalTitle: 'A',
          kind: 'tv',
          status: 'finished',
          coverImageUrl: 'new',
        ),
      ]);
      expect(
        await changes.moveNext().timeout(const Duration(seconds: 5)),
        isTrue,
      );
      expect(changes.current, 'new');
    },
  );
}
