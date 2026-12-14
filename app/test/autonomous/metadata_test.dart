import 'package:anima/data/sources/metadata.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

const _series = {
  'id': 1,
  'title': {
    'romaji': 'Cowboy Bebop',
    'english': 'Cowboy Bebop',
    'native': 'カウボーイビバップ',
  },
  'format': 'TV',
  'status': 'FINISHED',
  'episodes': 26,
  'duration': 24,
  'averageScore': 86,
  'seasonYear': 1998,
  'season': 'SPRING',
  'description': 'Spike &amp; Jet.<br><br>\n<i>Faye</i> arrive.',
  'genres': ['Action', 'Sci-Fi'],
  'coverImage': {'extraLarge': 'https://img/cover', 'color': '#aaccbb'},
  'bannerImage': 'https://img/banner',
};

const _movie = {
  'id': 199,
  'title': {
    'romaji': 'Sen to Chihiro no Kamikakushi',
    'english': 'Spirited Away',
  },
  'format': 'MOVIE',
  'status': 'FINISHED',
  'episodes': null,
  'coverImage': {'large': 'https://img/film'},
};

MetadataClient _client(Object Function(RequestOptions) respond) {
  final dio = Dio();
  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (request, handler) {
        handler.resolve(
          Response(requestOptions: request, data: respond(request)),
        );
      },
    ),
  );
  return MetadataClient(dio);
}

void main() {
  test('une limite ani.zip interrompt les autres requêtes de correspondance du lot', () async {
    final dio = Dio();
    var count = 0;
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) {
          count++;
          handler.reject(
            DioException(
              requestOptions: request,
              response: Response(
                requestOptions: request,
                statusCode: 429,
                headers: Headers.fromMap({
                  'retry-after': ['60'],
                }),
              ),
            ),
          );
        },
      ),
    );
    final client = MetadataClient(dio);
    await expectLater(
      client.numbering('anilist:1:s1:e1'),
      throwsA(isA<DioException>()),
    );
    await expectLater(
      client.numbering('anilist:2:s1:e1'),
      throwsA(isA<Exception>()),
    );
    expect(count, 1);
  });
  test(
    'numérotation de diffusion TVDB indépendante du découpage TMDB',
    () async {
      final client = _client(
        (_) => {
          'mappings': {
            'anilist_id': 172463,
            'type': 'TV',
            'thetvdb_id': 377543,
          },
          'episodes': {
            '1': {
              'tvdbShowId': 377543,
              'seasonNumber': 3,
              'episodeNumber': 1,
              'absoluteEpisodeNumber': 48,
            },
          },
        },
      );
      expect(await client.numbering('anilist:172463:s1:e1'), (
        season: 3,
        episode: 1,
        absolute: 48,
      ));
      expect(await client.numbering('anilist:172463:s1:e2'), isNull);
    },
  );
  test('la fiche TMDB conserve les coordonnées de référence des saisons et spéciaux', () async {
    final client = _client(
      (r) => r.method == 'GET'
          ? {
              'mappings': {'anilist_id': 1, 'themoviedb_id': 77, 'type': 'TV'},
              'episodes': {
                '1': {'seasonNumber': 2, 'episodeNumber': 3},
                '2': {'seasonNumber': 0, 'episodeNumber': 1},
              },
            }
          : {
              'data': {
                'Media': {..._series, 'episodes': 2},
              },
            },
    );
    final anime = await client.detail('tmdb:tv:77');
    expect(
      anime.episodes.map((e) => e.id),
      unorderedEquals(['tmdb:tv:77:s2:e3', 'tmdb:tv:77:s0:e1']),
    );
    expect(anime.seasons.map((s) => s.seasonNumber), unorderedEquals([0, 2]));
  });
  test('passerelle AniList vers API : respecte la saison et rejette une correspondance incertaine', () async {
    final client = _client(
      (r) => {
        'mappings': {'anilist_id': 1, 'themoviedb_id': '77', 'type': 'TV'},
        'episodes': {
          '1': {'seasonNumber': 2, 'episodeNumber': 3},
        },
      },
    );
    expect(await client.reference('anilist:1:s1:e1'), (
      tmdb: 77,
      type: 'tv',
      season: 2,
      episode: 3,
    ));
    expect(await client.reference('anilist:1:s1:e2'), isNull);
    expect(await client.reference('anilist:2:s1:e1'), isNull);
  });
  test('accueil sans clé : tendances enrichies, saison, derniers épisodes et films', () async {
    final requests = <RequestOptions>[];
    final client = _client((r) {
      requests.add(r);
      final now = r.data['variables']['now'] as int;
      final ongoing = {..._series, 'status': 'RELEASING', 'episodes': null};
      final seasonal = {
        ..._series,
        'id': 3,
        'season': r.data['variables']['season'],
        'seasonYear': r.data['variables']['year'],
      };
      return {
        'data': {
          'top_month': {
            'media': [_series],
          },
          'current_season': {
            'media': [_series],
          },
          'latest_episodes': {
            'airingSchedules': [
              {'media': _series, 'airingAt': now - 1, 'episode': 4},
              {
                'media': {
                  ..._series,
                  'id': 4,
                  'endDate': {
                    'year': DateTime.now().year,
                    'month': DateTime.now().month,
                    'day': DateTime.now().day,
                  },
                },
                'airingAt': now - 70,
                'episode': 26,
              },
              {'media': _movie, 'airingAt': now - 2, 'episode': 1},
              {'media': ongoing, 'airingAt': now - 60, 'episode': 1199},
              {
                'media': {...ongoing, 'id': 5},
                'airingAt': now + 100,
                'episode': 1,
              },
              {
                'media': {...ongoing, 'id': 6},
                'airingAt': now - 700000,
                'episode': 2,
              },
              {
                'media': {...ongoing, 'id': 7, 'format': 'SPECIAL'},
                'airingAt': now - 5,
                'episode': 5,
              },
              {
                'media': {...ongoing, 'id': 8, 'isAdult': true},
                'airingAt': now - 5,
                'episode': 5,
              },
              {'media': seasonal, 'airingAt': now - 30, 'episode': 26},
              {'media': ongoing, 'airingAt': now - 10, 'episode': 1200},
            ],
          },
          'movies': {
            'media': [_movie],
          },
        },
      };
    });
    final rails = await client.home();
    expect(requests.single.uri.host, 'graphql.anilist.co');
    expect(requests.single.method, 'POST');
    expect(requests.single.headers.containsKey('Authorization'), isFalse);
    expect(rails.map((s) => s.key), [
      'top_month',
      'latest_episodes',
      'current_season',
      'movies',
    ]);
    final card = rails.first.withBanner.single;
    expect(card.id, 'anilist:1');
    expect(card.displayTitle, 'Cowboy Bebop');
    expect(card.coverImageUrl, 'https://img/cover');
    expect(card.bannerImageUrl, 'https://img/banner');
    expect(card.bannerUhd, isNull);
    expect(card.synopsis, 'Spike & Jet.\n\nFaye arrive.');
    expect(card.genres, ['Action', 'Sci-Fi']);
    expect(card.averageScore, 8.6);
    expect(card.durationMinutes, 24);
    expect(card.status, 'finished');
    expect(rails[1].items.map((c) => c.id), [
      card.id,
      'anilist:3',
      'anilist:4',
    ]);
    expect(rails[1].episodeNumbers, {
      card.id: 1200,
      'anilist:3': 26,
      'anilist:4': 26,
    });
    expect(requests.single.data['query'], contains('episode airingAt'));
    expect(rails.last.items.single.isMovie, isTrue);
  });

  test('le calendrier couvre aussi les épisodes de la page suivante, sans doublons', () async {
    final client = _client((r) {
      final v = r.data['variables'];
      final now = v['now'] as int;
      final next = v['page'] == 2;
      final media = {..._series, 'status': 'RELEASING'};
      return {
        'data': {
          'top_month': {'media': []},
          'current_season': {'media': []},
          'movies': {'media': []},
          'latest_episodes': {
            'pageInfo': {'hasNextPage': !next},
            'airingSchedules': [
              {
                'media': media,
                'episode': next ? 3 : 4,
                'airingAt': now - (next ? 100 : 10),
              },
              if (next)
                {
                  'media': {...media, 'id': 2},
                  'episode': 9,
                  'airingAt': now - 120,
                },
            ],
          },
        },
      };
    });
    final rows = await client.home();
    expect(rows.single.episodeNumbers, {'anilist:1': 4, 'anilist:2': 9});
    expect(rows.single.airedAt.length, 2);
  });
  test(
    'voir tout prolonge le classement au-delà des dix premières œuvres',
    () async {
      final client = _client((r) {
        expect(r.data['variables']['page'], 2);
        expect(r.data['variables']['size'], 10);
        expect(r.data['query'], contains('TRENDING_DESC'));
        return {
          'data': {
            'Page': {
              'media': [_series],
              'pageInfo': {'hasNextPage': false},
            },
          },
        };
      });
      final page = await client.categoryPage('top_month', 2);
      expect(page.items.single.id, 'anilist:1');
      expect(page.hasNext, false);
    },
  );

  test('recherche par variable, sans requête vide, conserve les titres alternatifs', () async {
    final requests = <RequestOptions>[];
    final client = _client((r) {
      requests.add(r);
      return {
        'data': {
          'Page': {
            'media': [_movie, _series],
          },
        },
      };
    });
    expect(await client.search('  '), isEmpty);
    final cards = await client.search('  Spirited "Away"  ');
    expect(requests.single.data['variables']['search'], 'Spirited "Away"');
    expect(requests.single.data['query'], isNot(contains('Spirited')));
    expect(cards.first.titleRomaji, 'Sen to Chihiro no Kamikakushi');
    expect(cards.first.titleEnglish, 'Spirited Away');
    expect(cards.first.coverImageUrl, 'https://img/film');
    expect(cards.first.mediaType, 'movie');
    expect(cards.last.mediaType, 'tv');
    expect(cards.last.titleNative, 'カウボーイビバップ');
  });

  test(
    'fiche : identifiants portables, métadonnées par numéro et non par index',
    () async {
      final client = _client(
        (_) => {
          'data': {
            'Media': {
              ..._series,
              'studios': {
                'nodes': [
                  {'name': 'Sunrise'},
                ],
              },
              'streamingEpisodes': [
                {
                  'title': 'Episode 2 - Stray Dog Strut',
                  'thumbnail': 'https://img/2',
                },
                {'title': 'Episode 1.5 - Special'},
                {'title': 'Episode 1 - Asteroid Blues'},
              ],
            },
          },
        },
      );
      final anime = await client.detail('anilist:1');
      expect(anime.id, 'anilist:1');
      expect(anime.episodes.first.id, 'anilist:1:s1:e1');
      expect(anime.episodes.first.title, 'Asteroid Blues');
      expect(anime.episodes[1].thumbnailUrl, 'https://img/2');
      expect(anime.episodes.last.id, 'anilist:1:s1:e26');
      expect(anime.episodes.last.durationSeconds, 1440);
      expect(anime.seasons.single.episodeCount, 26);
      expect(anime.studios, ['Sunrise']);
      expect(anime.seasonName, 'spring');
      expect(anime.titleNative, 'カウボーイビバップ');
    },
  );

  test(
    'série longue : aucun plafond de page, pas de sortie future proposée',
    () async {
      final client = _client(
        (_) => {
          'data': {
            'Media': {
              ..._series,
              'id': 21,
              'status': 'RELEASING',
              'episodes': null,
              'nextAiringEpisode': {'episode': 1181, 'airingAt': 1798985760},
            },
          },
        },
      );
      final anime = await client.detail('anilist:21');
      expect(anime.episodes.length, 1180);
      expect(anime.episodes.last.id, 'anilist:21:s1:e1180');
      expect(anime.nextAiringAt?.millisecondsSinceEpoch, 1798985760000);
    },
  );

  test('série en cours : le dernier numéro diffusé distingue disponibles et prévus', () async {
    final client = _client(
      (_) => {
        'data': {
          'Media': {..._series, 'status': 'RELEASING', 'episodes': 12},
          'Page': {
            'airingSchedules': [
              {'episode': 4, 'airingAt': 1700000000},
            ],
          },
        },
      },
    );
    final anime = await client.detail('anilist:1');
    expect(anime.numberOfEpisodes, 12);
    expect(anime.episodes.length, 4);
    expect(anime.episodes.last.airDate?.millisecondsSinceEpoch, 1700000000000);
  });

  test(
    'un film sorti est lisible en une fois, un film annoncé reste vide',
    () async {
      var status = 'FINISHED';
      final client = _client(
        (_) => {
          'data': {
            'Media': {..._movie, 'status': status},
          },
        },
      );
      final movie = await client.detail('anilist:199');
      expect(movie.kind, 'movie');
      expect(movie.episodes.single.id, 'anilist:199:s1:e1');
      status = 'NOT_YET_RELEASED';
      expect((await client.detail('anilist:199')).episodes, isEmpty);
    },
  );

  test(
    'planning : fenêtre locale J-2 à J+4, pages, doublons et tri horaire',
    () async {
      final requests = <RequestOptions>[];
      final now = DateTime.now();
      final midnight = DateTime(now.year, now.month, now.day);
      final at = midnight.millisecondsSinceEpoch ~/ 1000;
      final client = _client((request) {
        requests.add(request);
        final first = requests.length == 1;
        return {
          'data': {
            'Page': {
              'pageInfo': {'hasNextPage': first},
              'airingSchedules': [
                {'episode': 3, 'airingAt': at + 3600, 'media': _series},
                if (!first) {'episode': 2, 'airingAt': at, 'media': _series},
                {'episode': 1, 'airingAt': at, 'media': null},
              ],
            },
          },
        };
      });
      final entries = await client.schedule();
      expect(requests.map((r) => r.data['variables']['page']), [1, 2]);
      final vars = requests.first.data['variables'];
      expect(
        vars['from'],
        DateTime(now.year, now.month, now.day - 2).millisecondsSinceEpoch ~/
                1000 -
            1,
      );
      expect(
        vars['until'],
        DateTime(now.year, now.month, now.day + 5).millisecondsSinceEpoch ~/
            1000,
      );
      expect(entries.map((e) => e.episodeNumber), [2, 3]);
      expect(entries.first.airsAt, midnight);
      expect(entries.first.airsAt.isUtc, isFalse);
      expect(entries.first.timeIsEstimated, isTrue);
      expect(entries.first.anime.id, 'anilist:1');
    },
  );

  test(
    'TMDB : vérifie la correspondance, conserve la clé de suivi historique',
    () async {
      final requests = <RequestOptions>[];
      final client = _client((r) {
        requests.add(r);
        if (r.method == 'GET') {
          return {
            'mappings': {
              'themoviedb_id': '129',
              'anilist_id': 199,
              'type': 'MOVIE',
            },
            'titles': {'fr': 'Le Voyage de Chihiro'},
          };
        }
        return {
          'data': {'Media': _movie},
        };
      });
      final anime = await client.detail('tmdb:movie:129');
      expect(requests.first.uri.host, 'api.ani.zip');
      expect(requests.first.uri.queryParameters['themoviedb_id'], '129');
      expect(requests.last.data['variables']['id'], 199);
      expect(anime.id, 'tmdb:movie:129');
      expect(anime.tmdbId, 129);
      expect(anime.titleFr, 'Le Voyage de Chihiro');
      expect(anime.episodes.single.id, 'tmdb:movie:129:s1:e1');
      await expectLater(client.detail('tmdb:tv:129'), throwsFormatException);
    },
  );

  test(
    'refuse une clé inconnue, une fiche différente et les erreurs GraphQL',
    () async {
      var calls = 0;
      final client = _client((_) {
        calls++;
        return {
          'data': {'Media': _series},
        };
      });
      await expectLater(
        client.detail('anilist:1:s1:e1'),
        throwsFormatException,
      );
      expect(calls, 0);
      await expectLater(client.detail('anilist:2'), throwsFormatException);
      final failure = _client(
        (_) => {
          'errors': [
            {'message': 'Invalid query'},
          ],
        },
      );
      await expectLater(failure.home(), throwsFormatException);
    },
  );
}
