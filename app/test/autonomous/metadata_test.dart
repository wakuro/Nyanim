import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:anima/data/sources/metadata.dart';
import 'package:anima/domain/title_search.dart';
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
  return MetadataClient(
    dio,
    dispatcher: TestWidgetsFlutterBinding.instance.platformDispatcher,
  );
}

const _cdn = 'https://image.tmdb.org/t/p/original';
const _tvPage =
    '''<link rel="canonical" href="https://www.themoviedb.org/tv/77">
<script type="application/ld+json">{"@type":"TVSeries","genre":["Animation"],"sameAs":["https://www.imdb.com/title/tt1234567"]}</script>''';
const _movieData =
    '''<script type="application/ld+json">{"@type":"Movie","genre":["Animation"],"sameAs":["https://www.imdb.com/title/tt0245429"]}</script>''';

Future<Uint8List> _png(
  int width,
  int height, {
  bool opaque = false,
  bool empty = false,
}) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  if (opaque) canvas.drawColor(const ui.Color(0xff001122), ui.BlendMode.src);
  if (!empty) {
    canvas.drawRect(
      ui.Rect.fromLTWH(1, 1, width * .7, height * .7),
      ui.Paint()..color = const ui.Color(0xffffffff),
    );
  }
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  picture.dispose();
  return bytes!.buffer.asUint8List();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Teekyuu regroupe les suites sans absorber la série dérivée', () async {
    const ids = [15125, 18121, 20444, 20833, 21136, 21301, 21513, 21896, 98566];
    final client = _client(
      (_) => {
        'data': {
          'Page': {
            'media': [
              for (final (i, id) in ids.indexed)
                {
                  ..._series,
                  'id': id,
                  'format': 'TV_SHORT',
                  'title': {'romaji': i == 0 ? 'Teekyuu' : 'Teekyuu ${i + 1}'},
                  'relations': {
                    'edges': [
                      if (i > 0)
                        {
                          'relationType': 'PREQUEL',
                          'node': {'id': ids[i - 1]},
                        },
                      if (i == 0)
                        {
                          'relationType': 'SPIN_OFF',
                          'node': {'id': 21079},
                        },
                    ],
                  },
                },
              {
                ..._series,
                'id': 21079,
                'title': {'romaji': 'Teekyuu Spin-off'},
              },
            ],
          },
        },
      },
    );
    final items = await client.search('Teekyuu');
    expect(items, hasLength(10));
    final cards = {for (final card in items) card.id: card};
    final hits = TitleSearch('Teekyuu').results(cards, [], SearchKind.all);
    expect(hits.map((h) => h.animeId), ['anilist:15125', 'anilist:21079']);
    expect(
      TitleSearch('Teekyuu 6').results(cards, [], SearchKind.all).first.animeId,
      'anilist:21301',
    );
  });

  test(
    'la dernière saison identifiée apporte ses nouvelles suites TV et ONA',
    () async {
      Map<String, dynamic> link(int id, String relation, String format) => {
        'relationType': relation,
        'node': {..._series, 'type': 'ANIME', 'format': format, 'id': id},
      };
      final client = _client(
        (_) => {
          'data': {
            'Page': {
              'media': [
                {
                  ..._series,
                  'id': 190327,
                  'format': 'ONA',
                  'relations': {
                    'edges': [
                      link(210482, 'SEQUEL', 'ONA'),
                      link(210482, 'SEQUEL', 'ONA'),
                      link(5, 'SIDE_STORY', 'TV'),
                      link(6, 'SEQUEL', 'MOVIE'),
                      link(7, 'SEQUEL', 'OVA'),
                      link(8, 'ALTERNATIVE', 'TV'),
                    ],
                  },
                },
                {
                  ..._series,
                  'id': 33,
                  'relations': {
                    'edges': [link(34, 'SEQUEL', 'TV')],
                  },
                },
              ],
            },
          },
        },
      );
      final members = await client.seriesMembers(['anilist:190327']);
      expect(members.map((c) => c.id), ['anilist:190327', 'anilist:210482']);
    },
  );

  group('Fool Night', () {
    const id = 'anilist:213457';
    const path = '/tv/326247';
    const summary =
        'Dans un futur sans soleil, les humains deviennent des plantes.';
    const link =
        '{"anilist_id":213457,"type":"ONA","mal_id":64459,"themoviedb_id":{"tv":326247},"imdb_id":["tt43613803"],"season":{"tmdb":1,"tvdb":1}}';
    MetadataClient fool({String index = link}) => _client((r) {
      if (r.uri.host == 'api.ani.zip') {
        return {
          'mappings': {'anilist_id': 213457, 'mal_id': 64459, 'type': 'ONA'},
          'episodes': <String, dynamic>{},
        };
      }
      if (r.uri.host == 'raw.githubusercontent.com') return '[$index]';
      final route = r.uri.path;
      expect(route, isNot(contains('/season/2')));
      return '''<html lang="fr"><link rel="canonical" href="https://www.themoviedb.org$route">
        <script type="application/ld+json">{"@type":"TVSeries","genre":["Animation"],"sameAs":["https://www.imdb.com/title/tt43613803"]}</script>
        <meta property="og:title" content="Fool Night">
        <meta property="og:description" content="$summary">
        ${route == '$path/season/1' ? '''
          <div class="card" data-url="$route/episode/1?language=fr-FR"><h3><a>Lycoris rouge</a></h3><div class="overview"><p>Voilà cent ans que le monde est privé de soleil.</p></div>
          <img class="backdrop w-full" src="https://media.themoviedb.org/t/p/w227_and_h127_face/one.jpg"></div>
          <div class="card" data-url="$route/episode/12"><h3><a>Passiflore</a></h3></div>
          <div class="card" data-url="$path/season/2/episode/1"><h3><a>Autre saison</a></h3></div>''' : ''}''';
    });

    test(
      'ONA sans épisodes ani.zip, saison attestée par index et IMDb',
      () async {
        final client = fool();
        final art = await client.artwork(id, movie: false);
        expect(art?.title, 'Fool Night');
        expect(art?.synopsis, summary);
        expect(await client.clips(id), isEmpty);
        final clips = await client.clips(id, displayFallback: true);
        expect(clips.keys, [1, 12]);
        expect(clips[1]?.reference, (
          tmdb: 326247,
          type: 'tv',
          season: 1,
          episode: 1,
        ));
        expect(clips[1]?.image, '$_cdn/one.jpg');
        expect(clips[12]?.title, 'Passiflore');
        expect(
          (await client.season(326247, 1))[1]?.synopsis,
          contains('soleil'),
        );
      },
    );

    test(
      'ne déduit pas la saison et écarte les identités incompatibles',
      () async {
        for (final bad in [
          link.replaceFirst('213457', '126559'),
          link.replaceFirst('64459', '135264'),
          link.replaceFirst('ONA', 'MANGA'),
          link.replaceFirst('tt43613803', 'tt1234567'),
          link.replaceFirst('"tmdb":1', '"tmdb":0'),
        ]) {
          expect(
            await fool(index: bad).clips(id, displayFallback: true),
            isEmpty,
          );
        }
      },
    );

    test(
      'un décalage explicite exclut les épisodes de la partie précédente',
      () async {
        final index = link.replaceFirst(
          '"season"',
          '"episode_offset":{"tmdb":11},"season"',
        );
        final clips = await fool(index: index).clips(id, displayFallback: true);
        expect(clips.keys, [1]);
        expect(clips[1]?.reference?.episode, 12);
        expect(clips[1]?.title, 'Passiflore');
      },
    );

    test('une fiche manga ne devient pas une série homonyme', () async {
      final client = _client(
        (_) => {
          'data': {
            'Page': {
              'media': [
                for (final type in ['MANGA', 'ANIME'])
                  {
                    'id': type == 'MANGA' ? 126559 : 213457,
                    'type': type,
                    'title': {'romaji': 'Fool Night'},
                  },
              ],
            },
          },
        },
      );
      expect((await client.search('Fool Night')).single.id, id);
    });
  });

  test('images mobiles : CDN HTTPS et capture même sans traduction', () async {
    final client = _client(
      (r) => r.uri.path == '/tv/77'
          ? _tvPage
          : '''
      <html lang="en"><link rel="canonical" href="https://www.themoviedb.org/tv/77/season/2">
      <div class="card" data-url="/tv/77/season/2/episode/1"><h3><a>The beginning</a></h3><img class="backdrop" data-src="http://image.tmdb.org/t/p/w300/first.jpg"></div>
      <div class="card" data-url="/tv/77/season/2/episode/2"><img class="backdrop" srcset="https://media.themoviedb.org/t/p/w454_and_h254_face/second.jpg 2x"></div>
      <div class="card" data-url="/tv/77/season/2/episode/3"><img class="backdrop" src="https://image.tmdb.org.invalid/t/p/w300/fake.jpg"></div>
      <div class="card" data-url="/tv/77/season/1/episode/2"><img class="backdrop" src="https://media.themoviedb.org/t/p/w300/wrong.jpg"></div>''',
    );
    final season = await client.season(77, 2);
    expect(season[1]?.image, '$_cdn/first.jpg');
    expect(season[1]?.title, isNull);
    expect(season[2]?.image, '$_cdn/second.jpg');
    expect(season[3]?.image, isNull);
  });

  test('la fiche garde le titre et le synopsis français quand la galerie est en anglais', () async {
    final client = _client((r) {
      if (r.uri.host == 'api.ani.zip') {
        return {
          'mappings': {
            'type': 'TV',
            'anilist_id': 1,
            'themoviedb_id': 77,
            'imdb_id': 'tt1234567',
          },
          'titles': {'fr': 'Le voyage', 'en': 'The Journey'},
        };
      }
      if (r.uri.host == 'raw.githubusercontent.com') return '[]';
      if (r.uri.path == '/tv/77') {
        return '''<html lang="fr">$_tvPage
          <meta property="og:title" content="Le voyage">
          <meta property="og:description" content="Une famille part à la découverte du monde.">''';
      }
      return '''<html lang="fr"><link rel="canonical" href="https://www.themoviedb.org${r.uri.path}">
        <meta property="og:title" content="The Journey">
        <meta property="og:description" content="The family goes on a journey.">''';
    });
    final art = await client.artwork('anilist:1', movie: false);
    expect(art?.title, 'Le voyage');
    expect(art?.synopsis, 'Une famille part à la découverte du monde.');
  });

  test(
    'AniList conserve une vignette HTTPS sans écraser par un doublon vide',
    () async {
      const image = 'img1.ak.crunchyroll.com/i/spire1-tmb/first.jpg';
      final client = _client(
        (_) => {
          'data': {
            'Media': {
              ..._series,
              'streamingEpisodes': [
                {'title': 'Episode 1 - First', 'thumbnail': 'http://$image'},
                {'title': 'Episode 1 - First'},
                {
                  'title': 'Episode 2 - Second',
                  'thumbnail': 'http://unknown.invalid/image.jpg',
                },
              ],
            },
          },
        },
      );
      final episodes = (await client.detail('anilist:1')).episodes;
      expect(episodes.first.thumbnailUrl, 'https://$image');
      expect(episodes[1].thumbnailUrl, isNull);
    },
  );

  test(
    'bornes des saisons avec épisode absent et propriétaire TVDB vérifié',
    () async {
      final starts = [
        1,
        21,
        42,
        64,
        92,
        110,
        132,
        152,
        168,
        190,
        206,
        213,
        230,
        266,
        317,
        343,
      ];
      Map<String, Object> response({bool wrongOwner = false}) => {
        'mappings': {'anilist_id': 269, 'type': 'TV', 'thetvdb_id': 74796},
        'episodes': {
          for (final (index, n) in starts.indexed)
            '$n': {
              'tvdbShowId': wrongOwner && n == 110 ? 999 : 74796,
              'seasonNumber': index + 1,
              'episodeNumber': 1,
              'absoluteEpisodeNumber': n,
            },
        },
      };
      final good = _client((_) => response());
      expect(await good.seasonStarts('anilist:269', 366), {
        for (final (index, n) in starts.indexed) index + 1: n,
      });
      expect(await good.numbering('anilist:269:s1:e101'), isNull);
      final other = _client((_) => response(wrongOwner: true));
      expect(await other.seasonStarts('anilist:269', 366), isEmpty);
    },
  );

  test(
    'la fiche conserve les crédits et uniquement les relations animées',
    () async {
      final client = _client(
        (_) => {
          'data': {
            'Media': {
              ..._movie,
              'staff': {
                'edges': [
                  {
                    'role': 'Director',
                    'node': {
                      'name': {'full': 'Hayao Miyazaki'},
                    },
                  },
                  {
                    'role': 'Animation Director',
                    'node': {
                      'name': {'full': 'Autre'},
                    },
                  },
                ],
              },
              'relations': {
                'edges': [
                  {
                    'relationType': 'PREQUEL',
                    'node': {..._series, 'type': 'ANIME'},
                  },
                  {
                    'relationType': 'ADAPTATION',
                    'node': {..._series, 'id': 5, 'type': 'MANGA'},
                  },
                ],
              },
            },
          },
        },
      );
      final film = await client.detail('anilist:199');
      expect(film.createdBy, ['Hayao Miyazaki']);
      expect(client.related(film.id).single.id, 'anilist:1');
    },
  );
  group('Identité TMDB', () {
    const film = 'No Game No Life Zero';
    const id = 'anilist:21875';
    const episode = '$id:s1:e1';
    const icon =
        'https://artworks.thetvdb.com/banners/series/278155/icons/old.jpg';
    final paths = <String>[];
    var genre = 'Animation', imdb = 'tt5914996', year = '2017';
    late MetadataClient client;
    setUp(() async {
      paths.clear();
      genre = 'Animation';
      imdb = 'tt5914996';
      year = '2017';
      final logo = await _png(400, 150);
      client = _client((r) {
        final path = r.uri.path;
        paths.add(path);
        if (r.uri.host == 'api.ani.zip') {
          return {
            'mappings': {
              'anilist_id': 21875,
              'type': 'MOVIE',
              'themoviedb_id': '60808',
              'imdb_id': 'tt5914996',
              'thetvdb_id': 278155,
            },
            'titles': {'en': film},
            'episodes': {
              '1': {'airdate': '2017-07-15'},
            },
            'images': [
              {'coverType': 'Clearlogo', 'url': icon},
            ],
          };
        }
        if (r.uri.host == 'raw.githubusercontent.com') {
          return '[{"anilist_id":21875,"themoviedb_id":{"tv":60808}}]';
        }
        if (r.uri.host != 'www.themoviedb.org') return logo;
        if (path == '/search/movie') {
          expect(r.uri.queryParameters['query'], film);
          return '<a href="/movie/1-wrong"></a><a href="/movie/445030?language=fr-FR"></a>';
        }
        final wrong = path.startsWith('/movie/60808');
        return '''<html lang="fr"><link rel="canonical" href="https://www.themoviedb.org$path">
          <script type="application/ld+json">{"@type":"Movie","name":"${wrong ? 'Flame' : film}","genre":["${wrong ? 'Drame' : genre}"],"datePublished":"$year-07-15","sameAs":["https://www.imdb.com/title/${path == '/movie/1' ? 'tt1234567' : imdb}"]}</script>
          <meta property="og:title" content="${wrong ? 'Flame' : film}">
          ${path.endsWith('logos') ? '<li data-image-kind="title_logo" data-language="en-US" data-image-url="$_cdn/zero.png"></li>' : ''}''';
      });
    });
    test(
      'le film, ses visuels et la lecture utilisent la même fiche vérifiée',
      () async {
        final art = client.artwork(id, movie: true);
        expect((await client.reference(episode))?.tmdb, 445030);
        expect((await art)?.title, film);
        expect((await art)?.logo, '$_cdn/zero.png');
        expect(paths.where((p) => p == '/movie/445030'), hasLength(1));
        expect(
          paths.where((p) => p.contains('/images/')),
          everyElement(startsWith('/movie/445030/')),
        );
        expect(paths, isNot(contains(Uri.parse(icon).path)));
      },
    );
    for (final reason in ['genre', 'IMDb', 'année']) {
      test(
        'un homonyme avec un autre $reason ne fournit ni logo ni lecture',
        () async {
          if (reason == 'genre') genre = 'Drame';
          if (reason == 'IMDb') imdb = 'tt1234567';
          if (reason == 'année') year = '1975';
          expect((await client.artwork(id, movie: true))?.logo, isNull);
          expect(await client.reference(episode), isNull);
          expect(paths.where((p) => p.contains('/images/')), isEmpty);
        },
      );
    }
    test('une clé historique ne transforme pas Flame en animé', () async {
      await expectLater(
        client.detail('tmdb:movie:60808'),
        throwsFormatException,
      );
      expect(paths, contains('/movie/60808'));
      expect(paths, isNot(contains('')));
    });
  });
  test(
    'la capture originale correspond au bon épisode et à la bonne saison',
    () async {
      final client = _client(
        (r) => r.uri.path == '/tv/77'
            ? _tvPage
            : '''<html lang="fr"><link rel="canonical" href="https://www.themoviedb.org/tv/77/season/2">
      <div class="card" data-url="/tv/77/season/2/episode/3"><img class="backdrop" src="https://media.themoviedb.org/t/p/w300/ok.jpg"></div>
      <div class="card" data-url="/tv/77/season/1/episode/3"><img class="backdrop" src="https://media.themoviedb.org/t/p/w300/no.jpg"></div>''',
      );
      expect((await client.season(77, 2))[3]?.image, '$_cdn/ok.jpg');
    },
  );
  group('Logos décodés', () {
    test(
      'ani.zip : ni capture, ni mauvaise série, ni mauvais type TVDB',
      () async {
        const base = 'https://artworks.thetvdb.com/banners/v4';
        const clip = '$base/series/12/episodes/clip.png';
        const valid = '$base/series/12/clearlogo/ok.png';
        final requests = <String>[];
        final png = await _png(96, 96, opaque: true);
        final client = _client((r) {
          if (r.uri.host == 'api.ani.zip') {
            return {
              'mappings': {
                'anilist_id': 1,
                'type': 'TV',
                'thetvdb_id': 12,
                'themoviedb_id': 77,
              },
              'episodes': {
                '1': {'image': clip, 'seasonNumber': 2, 'episodeNumber': 1},
              },
              'images': [
                for (final url in [
                  clip,
                  '$base/series/13/clearlogo/other.png',
                  'https://artworks.thetvdb.com/banners/series/12/icons/image.jpg',
                  '$base/movies/12/clearlogo/film.png',
                  valid,
                ])
                  {'coverType': 'Clearlogo', 'url': url},
              ],
            };
          }
          if (r.uri.host == 'www.themoviedb.org') return '<html></html>';
          if (r.uri.host == 'raw.githubusercontent.com') return '[]';
          requests.add(r.path);
          return png;
        });
        expect((await client.artwork('anilist:1', movie: false))?.logo, valid);
        expect(requests, [valid]);
      },
    );
    const frenchLogo = '$_cdn/fr.png';
    const poster = '$_cdn/poster.png';
    const backdrop = '$_cdn/fond.png';
    final files = <String, Uint8List>{};
    final fetched = <String>[];
    late MetadataClient client;
    setUp(() {
      files.clear();
      fetched.clear();
      client = _client((r) {
        if (r.uri.host == 'image.tmdb.org') {
          fetched.add(r.path);
          return files[r.path] ?? Uint8List(0);
        }
        final path = r.uri.path;
        return '''<html lang="fr"><link rel="canonical" href="https://www.themoviedb.org$path">
          $_movieData
          <meta property="og:title" content="Voyage">
          ${switch (path.split('/').last) {
          'backdrops' => '<li data-image-kind="backdrop" data-image-width="1920" data-image-height="1080" data-image-url="$backdrop"></li>',
          'posters' => '<li data-image-kind="poster" data-image-width="1000" data-image-height="1500" data-image-url="$poster"></li>',
          'logos' => files.keys.map((url) => '<li data-image-kind="title_logo" data-language="${url.endsWith('en.png')
              ? 'en-US'
              : url.endsWith('ja.png')
              ? 'ja-JP'
              : 'fr-FR'}" data-image-url="$url" data-image-width="1000" data-image-height="500"></li>').join(),
          _ => '',
        }}''';
      });
    });

    test('le logo latin passe avant un logo japonais plus grand', () async {
      files['$_cdn/ja.png'] = await _png(1200, 500);
      files['$_cdn/en.png'] = await _png(400, 180);
      expect(
        (await client.artwork('tmdb:movie:77', movie: true))?.logo,
        '$_cdn/en.png',
      );
    });
    test('classe les fichiers réels et exclut le fond et l’affiche, même déclarés logos', () async {
      final good = await _png(600, 220);
      files.addAll({
        backdrop: good,
        poster: good,
        '$_cdn/broken.png': Uint8List.fromList([1, 2, 3]),
        '$_cdn/opaque.png': await _png(600, 220, opaque: true),
        '$_cdn/en.png': await _png(1200, 440),
        frenchLogo: good,
      });
      final result = (await client.artwork('tmdb:movie:77', movie: true))!;
      expect(result.logo, frenchLogo);
      expect(fetched, isNot(contains(backdrop)));
      expect(fetched, isNot(contains(poster)));
    });
    test(
      'un petit logo français opaque vertical ou carré reste admissible',
      () async {
        for (final height in [16, 36]) {
          files[frenchLogo] = await _png(16, height, opaque: true);
          final result = await client.artwork(
            'tmdb:movie:$height',
            movie: true,
          );
          expect(result?.logo, frenchLogo);
        }
      },
    );
    test(
      'à transparence et langue égales, la taille décodée départage les logos',
      () async {
        files['$_cdn/tiny.png'] = await _png(18, 9);
        files[frenchLogo] = await _png(1200, 600);
        expect(
          (await client.artwork('tmdb:movie:77', movie: true))?.logo,
          frenchLogo,
        );
      },
    );
    test('l’affiche française doit couvrir la taille physique de la fiche', () async {
      final view =
          TestWidgetsFlutterBinding.instance.platformDispatcher.views.first;
      addTearDown(view.resetDevicePixelRatio);
      addTearDown(view.resetPhysicalSize);
      view.physicalSize = const ui.Size(3072, 2304);
      final client = _client(
        (r) =>
            '''<html lang="fr"><link rel="canonical" href="https://www.themoviedb.org${r.uri.path}">
        $_movieData
        <li data-image-kind="poster" data-image-width="2000" data-image-height="3000" data-language="en-US" data-image-url="$_cdn/en.jpg"></li>
        <li data-image-kind="poster" data-image-width="750" data-image-height="1125" data-language="fr-FR" data-image-url="$_cdn/fr.jpg"></li>''',
      );
      view.devicePixelRatio = 2;
      expect(
        (await client.artwork('tmdb:movie:77', movie: true))?.poster,
        '$_cdn/fr.jpg',
      );
      view.devicePixelRatio = 3;
      expect(
        (await client.artwork('tmdb:movie:77', movie: true))?.poster,
        '$_cdn/en.jpg',
      );
      // Sur téléphone la galerie ne dépasse pas 248 points, même à 3×.
      view.physicalSize = const ui.Size(1170, 2532);
      expect(
        (await client.artwork('tmdb:movie:77', movie: true))?.poster,
        '$_cdn/fr.jpg',
      );
      view.physicalSize = const ui.Size(2532, 1170);
      expect(
        (await client.artwork('tmdb:movie:77', movie: true))?.poster,
        '$_cdn/fr.jpg',
      );
      view.devicePixelRatio = 4;
      expect(
        (await client.artwork('tmdb:movie:77', movie: true))?.poster,
        '$_cdn/en.jpg',
      );
    });
    test('les pixels vides, uniformes et les fichiers illisibles laissent le titre français', () async {
      files.addAll({
        '$_cdn/empty.png': await _png(300, 200, empty: true),
        '$_cdn/solid.png': await _png(300, 200, empty: true, opaque: true),
        '$_cdn/broken.png': Uint8List.fromList([1, 2, 3]),
      });
      final result = (await client.artwork('tmdb:movie:77', movie: true))!;
      expect(fetched, unorderedEquals(files.keys));
      expect(result.logo, isNull);
      expect(result.title, 'Voyage');
    });
  });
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
      (r) => r.uri.path == '/tv/77'
          ? _tvPage
          : r.method == 'GET'
          ? {
              'mappings': {
                'anilist_id': 1,
                'themoviedb_id': 77,
                'type': 'TV',
                'imdb_id': 'tt1234567',
              },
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
      (r) => r.uri.path == '/tv/77'
          ? _tvPage
          : r.uri.host == 'raw.githubusercontent.com'
          ? '[]'
          : {
              'mappings': {
                'anilist_id': 1,
                'themoviedb_id': '77',
                'type': 'TV',
                'imdb_id': 'tt1234567',
              },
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

  test('TMDB : vérifie la correspondance, conserve la clé de suivi historique', () async {
    final requests = <RequestOptions>[];
    final client = _client((r) {
      requests.add(r);
      if (r.uri.path == '/movie/129') {
        return '<link rel="canonical" href="https://www.themoviedb.org/movie/129">$_movieData';
      }
      if (r.method == 'GET') {
        return {
          'mappings': {
            'themoviedb_id': '129',
            'imdb_id': 'tt0245429',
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
  });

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
