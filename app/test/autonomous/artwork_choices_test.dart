import 'package:anima/data/sources/metadata.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

const cdn = 'https://image.tmdb.org/t/p/original';
const tvdb = 'https://artworks.thetvdb.com/banners/v4/series';

String image(
  String name,
  String lang,
  int w,
  int h, {
  String kind = 'poster',
  String tags = '',
}) =>
    '<li data-image-kind="$kind" data-image-url="$cdn/$name.png" data-language="$lang" data-image-width="$w" data-image-height="$h" $tags></li>';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late MetadataClient client;
  final requests = <Uri>[];
  var genre = 'Animation', imdb = 'tt1234567';
  var failLogos = false;
  var movie = false;
  setUp(() {
    genre = 'Animation';
    imdb = 'tt1234567';
    requests.clear();
    failLogos = false;
    movie = false;
    final dio = Dio();
    addTearDown(dio.close);
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (r, h) {
          final uri = r.uri;
          requests.add(uri);
          final path = uri.path;
          final lang = uri.queryParameters['image_language'];
          if (failLogos && path.endsWith('logos')) {
            h.reject(DioException(requestOptions: r));
            return;
          }
          final data = switch (uri.host) {
            'api.ani.zip' => {
              'mappings': {
                'anilist_id': 1,
                'type': movie ? 'MOVIE' : 'TV',
                'themoviedb_id': 77,
                'thetvdb_id': 42,
                if (!movie) 'imdb_id': 'tt1234567',
              },
              if (movie) 'titles': {'fr': 'Voyage'},
              'episodes': {
                '1': {
                  'tvdbShowId': 42,
                  'seasonNumber': 2,
                  'episodeNumber': 3,
                  'airdate': '2021-01-01',
                },
              },
              'images': [
                for (final owner in [42, 43])
                  {
                    'coverType': 'Fanart',
                    'url': '$tvdb/$owner/backgrounds/bg.jpg',
                    'language': 'fr',
                    'width': 1920,
                    'height': 1080,
                  },
              ],
            },
            'raw.githubusercontent.com' => '[]',
            'www.themoviedb.org' =>
              '''<html lang="fr"><link rel="canonical" href="https://www.themoviedb.org$path">
          <script type="application/ld+json">{"@type":"${movie ? 'Movie' : 'TVSeries'}","genre":["$genre"],"sameAs":["https://www.imdb.com/title/$imdb"],"name":"Voyage","datePublished":"2021-01-01"}</script>
          ${switch (path) {
                '/tv/77/season/2/images/posters' when lang == 'xx' => image('neutral', 'xx-XX', 2000, 3000),
                '/tv/77/season/2/images/posters' => '''<a id="image_language_xx"></a>
            ${image('en', 'en', 3000, 4500)}${image('fr', 'fr-FR', 1000, 1500)}${image('fr', 'fr', 1000, 1500)}
            ${image('bad-season', 'fr', 4000, 6000, tags: 'data-season="1"')}
            ${image('wrong', 'fr', 4000, 6000, tags: 'data-media-id="78"')}
            ${image('movie', 'fr', 4000, 6000, tags: 'data-media-type="movie"')}''',
                '/tv/77/images/logos' => '${image('fr', 'fr', 1000, 1500, kind: 'logo')}${image('small', 'fr', 400, 100, kind: 'logo')}${image('big', 'fr', 800, 400, kind: 'title_logo')}',
                '/tv/77/images/backdrops' => image('bg', 'xx', 3840, 2160, kind: 'backdrop'),
                '/movie/77/images/backdrops' => image('bad', 'fr', 3840, 2160, kind: 'backdrop'),
                '/tv/77/season/2/episode/3/images/backdrops' => '${image('still', 'xx', 1280, 720, kind: 'backdrop')}${image('wrong-ep', 'xx', 1280, 720, kind: 'backdrop', tags: 'data-episode-number="2"')}',
                _ => '',
              }}''',
            _ => throw StateError('Fichier original demandé : $uri'),
          };
          h.resolve(Response(requestOptions: r, data: data));
        },
      ),
    );
    client = MetadataClient(dio);
  });

  test('variantes par langue et définition native, dédoublonnées et sans téléchargement', () async {
    final choices = await client.artworkChoices('anilist:1', movie: false);
    final posters = choices.where((i) => i.kind == 'poster');
    expect(posters.map((i) => i.path), [
      '$cdn/neutral.png',
      '$cdn/fr.png',
      '$cdn/en.png',
    ]);
    expect(
      posters.first.thumbUrl,
      'https://image.tmdb.org/t/p/w342/neutral.png',
    );
    expect(posters.first.fullUrl, posters.first.path);
    expect((posters.first.width, posters.first.height), (2000, 3000));
    expect(choices.where((i) => i.kind == 'logo').map((i) => i.path), [
      '$cdn/big.png',
      '$cdn/small.png',
    ]);
    expect(choices.where((i) => i.kind == 'backdrop').map((i) => i.path), [
      '$cdn/bg.png',
      '$tvdb/42/backgrounds/bg.jpg',
    ]);
    final count = requests.length;
    await client.artworkChoices('anilist:1', movie: false);
    expect(requests, hasLength(count));
  });

  test(
    'une panne isolée est relançable et conserve les autres galeries',
    () async {
      failLogos = true;
      final first = await client.artworkChoices('anilist:1', movie: false);
      expect(first.where((i) => i.kind == 'poster'), hasLength(3));
      expect(first.where((i) => i.kind == 'logo'), isEmpty);
      failLogos = false;
      final next = await client.artworkChoices('anilist:1', movie: false);
      expect(next.where((i) => i.kind == 'logo'), hasLength(2));
      expect(
        requests.where((u) => u.path.endsWith('/backdrops')),
        hasLength(1),
      );
    },
  );

  test('captures de la bonne fiche et du bon épisode uniquement', () async {
    final result = await client.artworkChoices(
      'anilist:1',
      episodeId: 'anilist:1:s1:e1',
    );
    expect(
      result.where((i) => i.kind == 'still').single.path,
      '$cdn/still.png',
    );
    expect(result.where((i) => i.kind == 'backdrop'), hasLength(2));
    expect(
      requests.any(
        (u) => u.path.endsWith('/posters') || u.path.endsWith('/logos'),
      ),
      isFalse,
    );
    expect(
      await client.artworkChoices('anilist:1', episodeId: 'anilist:2:s1:e1'),
      isEmpty,
    );
  });

  test(
    'un film de même nom et même année sans identifiant corroboré est ignoré',
    () async {
      movie = true;
      expect(await client.artworkChoices('anilist:1', movie: true), isEmpty);
      expect(requests.where((u) => u.path.contains('/images/')), isEmpty);
    },
  );

  for (final reason in ['live-action', 'homonyme']) {
    test('$reason : aucune proposition, même via le repli TVDB', () async {
      if (reason == 'live-action') genre = 'Drama';
      if (reason == 'homonyme') imdb = 'tt9999999';
      expect(await client.artworkChoices('anilist:1', movie: false), isEmpty);
      expect(requests.where((u) => u.path.contains('/images/')), isEmpty);
    });
  }
}
