import 'package:anima/data/sources/metadata.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

typedef _Json = Map<String, dynamic>;

MetadataClient _client(Object Function(RequestOptions) respond) {
  final dio = Dio();
  addTearDown(dio.close);
  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (r, h) {
        final data = respond(r);
        if (data is DioException) {
          h.reject(data);
        } else {
          h.resolve(Response(requestOptions: r, data: data));
        }
      },
    ),
  );
  return MetadataClient(dio);
}

const _media = {
  'id': 1,
  'type': 'ANIME',
  'format': 'TV',
  'status': 'RELEASING',
  'title': {'romaji': 'Exemple'},
};

_Json _page(int n, int end, int now) => {
  'pageInfo': {'hasNextPage': n < end, 'lastPage': 100},
  'airingSchedules': [
    {
      'media': {..._media, 'id': n},
      'episode': n,
      'airingAt': now - n,
    },
    {
      'media': {..._media, 'type': 'MANGA'},
      'episode': 99,
      'airingAt': now,
    },
  ],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'planning partagé, deux pages par appel, arrêt et copies indépendantes',
    () async {
      final calls = <int>[];
      final client = _client((r) {
        final vars = r.data['variables'] as _Json;
        final n = vars['page'] as int;
        final now = vars['until'] as int;
        calls.add(n);
        return {
          'data': {
            'Page': _page(n, 3, now),
            if (vars['following'] case final int next)
              'following': _page(next, 3, now),
          },
        };
      });
      final results = await Future.wait([client.schedule(), client.schedule()]);
      results.first.clear();
      expect(results.last.map((e) => e.episodeNumber), [3, 2, 1]);
      expect(await client.schedule(), hasLength(3));
      expect(calls, [1, 3]);
    },
  );

  test('accueil partiel relançable et pages suivantes regroupées', () async {
    final calls = <int>[];
    final client = _client((r) {
      final vars = r.data['variables'] as _Json;
      final n = vars['page'] as int? ?? 1;
      final now = vars['now'] as int;
      calls.add(n);
      if (calls.length == 2) return DioException(requestOptions: r);
      return {
        'data': {
          for (final key in ['top_month', 'current_season', 'movies'])
            key: {'media': []},
          'latest_episodes': _page(n, 3, now),
          if (vars['following'] case final int next)
            'following': _page(next, 3, now),
        },
      };
    });
    expect((await client.home()).single.items, hasLength(1));
    expect((await client.home()).single.items, hasLength(3));
    expect((await client.home()).single.items, hasLength(3));
    expect(calls, [1, 2, 1, 2]);
  });

  test(
    'recherche bornée et relançable, fiches partagées seulement en vol',
    () async {
      var searches = 0;
      var details = 0;
      final client = _client((r) {
        if (r.data['variables']['id'] != null) {
          details++;
          return {
            'data': {'Media': _media},
          };
        }
        if (++searches == 1) {
          return {
            'errors': ['limite'],
          };
        }
        return {
          'data': {
            'Page': {
              'media': [_media],
            },
          },
        };
      });
      await expectLater(client.search('test'), throwsFormatException);
      (await client.search(' test ')).clear();
      expect(await client.search('test'), hasLength(1));
      expect(searches, 2);
      for (var n = 0; n < 40; n++) {
        await client.search('autre $n');
      }
      await client.search('test');
      expect(searches, 43);
      await Future.wait([
        client.detail('anilist:1'),
        client.detail('anilist:1'),
      ]);
      await client.detail('anilist:1');
      expect(details, 2);
    },
  );

  test('les catégories et les numéros de page restent distincts', () async {
    var calls = 0;
    final client = _client((r) {
      calls++;
      return {
        'data': {
          'Page': {
            'media': [_media],
          },
        },
      };
    });
    (await client.categoryPage('top_month', 1)).items.clear();
    expect((await client.categoryPage('top_month', 1)).items, hasLength(1));
    await client.categoryPage('top_month', 2);
    await client.categoryPage('current_season', 1);
    expect(calls, 3);
  });

  test('Jujutsu Kaisen S2, apostrophes ani.zip et TMDB, titre unique requis', () async {
    const root = '/tv/95479';
    final client = _client((r) {
      if (r.uri.host == 'api.ani.zip') {
        return {
          'mappings': {
            'anilist_id': 145064,
            'thetvdb_id': 377543,
            'type': 'TV',
            'imdb_id': 'tt12343534',
          },
          'episodes': {
            for (final n in [6, 11])
              '$n': {
                'tvdbShowId': 377543,
                'seasonNumber': 2,
                'episodeNumber': n,
                'absoluteEpisodeNumber': n + 24,
                'title': {
                  'fr': n == 6
                      ? 'C`est bien ce que tu crois'
                      : 'Invocation de l`âme',
                },
              },
          },
        };
      }
      if (r.uri.host == 'raw.githubusercontent.com') {
        return '[{"anilist_id":145064,"type":"TV","themoviedb_id":{"tv":95479},"tvdb_id":377543,"season":{"tmdb":2,"tvdb":2}}]';
      }
      final path = r.uri.path;
      if (path == '$root/season/2') {
        return DioException(
          requestOptions: r,
          response: Response(requestOptions: r, statusCode: 404),
        );
      }
      return '''<html lang="fr"><link rel="canonical" href="https://www.themoviedb.org$path">
      <script type="application/ld+json">{"@type":"TVSeries","genre":["Animation"],"sameAs":["https://www.imdb.com/title/tt12343534"]}</script>
      <a href="$root/season/1?language=fr-FR">Saison 1</a>
      <div class="card" data-url="$root/season/1/episode/30"><h3><a>C&#39;est bien ce que tu crois</a></h3></div>
      <div class="card" data-url="$root/season/1/episode/35"><h3><a>Invocation de l'âme</a></h3></div>
      <div class="card" data-url="$root/season/1/episode/36"><h3><a>Invocation de l’âme</a></h3></div>''';
    });
    expect(await client.reference('anilist:145064:s1:e6'), (
      tmdb: 95479,
      type: 'tv',
      season: 1,
      episode: 30,
    ));
    expect(await client.reference('anilist:145064:s1:e11'), isNull);
  });
}
