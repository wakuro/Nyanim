import 'package:anima/data/sources/metadata.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

const mapping = {
  'mappings': {'anilist_id': 1, 'type': 'TV', 'themoviedb_id': '77'},
  'images': [
    {
      'coverType': 'Fanart',
      'url': 'https://artworks.thetvdb.com/banners/background.jpg',
    },
  ],
  'episodes': {
    '1': {
      'seasonNumber': 2,
      'episodeNumber': 3,
      'image': 'https://artworks.thetvdb.com/banners/a.jpg',
      'title': {'fr': 'Le début'},
    },
  },
};
const page = '''<html lang="fr"><head>
<link rel="canonical" href="https://www.themoviedb.org/tv/77/images/backdrops">
<meta property="og:title" content="L&#39;aventure">
<meta property="og:description" content="Un voyage &amp; des amis."></head><body>
<li data-image-kind="backdrop" data-image-width="1920" data-image-height="1080" data-image-url="https://image.tmdb.org/t/p/original/hd.jpg"></li>
<li data-image-kind="backdrop" data-image-width="3840" data-image-height="2160" data-image-url="https://image.tmdb.org/t/p/original/uhd.jpg" data-language="xx-XX"></li>
<li data-image-kind="backdrop" data-image-width="7680" data-image-height="4320" data-image-url="https://other.invalid/t/p/original/bad.jpg"></li>
</body></html>''';
const season = '''<html lang="fr"><head><link rel="canonical" href="https://www.themoviedb.org/tv/77/season/2"></head>
<div class="card" data-url="/tv/77/season/2/episode/3?language=fr-FR"><h3><a>Le départ</a></h3><div class="overview"><p>Il s&#39;en va.</p></div></div></html>''';

void main() {
  final requests = <Uri>[];
  late MetadataClient client;
  var body = page;
  var episodesPage = season;
  String? redirect;
  var source = mapping;
  setUp(() {
    requests.clear();
    redirect = null;
    source = mapping;
    body = page;
    episodesPage = season;
    final dio = Dio();
    addTearDown(dio.close);
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (r, h) {
          requests.add(r.uri);
          if (r.uri.host == 'raw.githubusercontent.com') {
            h.resolve(
              Response(
                requestOptions: r,
                data: '[{"anilist_id":1,"themoviedb_id":{"tv":77},"tvdb_id":44,"season":{"tmdb":1,"tvdb":2},"episode_offset":{"tmdb":28}}]',
              ),
            );
            return;
          }
          if (redirect != null && r.uri.path == '/tv/77/images/backdrops') {
            h.resolve(
              Response<String>(
                requestOptions: r,
                statusCode: 301,
                headers: Headers.fromMap({
                  'location': [redirect!],
                }),
              ),
            );
            return;
          }
          h.resolve(
            Response(
              requestOptions: r,
              statusCode: 200,
              data: r.uri.host == 'api.ani.zip'
                  ? source
                  : r.uri.path.contains('/season/')
                  ? episodesPage
                  : body,
            ),
          );
        },
      ),
    );
    client = MetadataClient(dio);
  });
  test(
    'TMDB peut ajouter un slug au même identifiant et au même type',
    () async {
      redirect = '/tv/77-le-voyage/images/backdrops?language=fr-FR';
      body = page.replaceAll('/tv/77/', '/tv/77-le-voyage/');
      final art = await client.artwork('tmdb:tv:77', movie: false);
      expect(art?.synopsis, 'Un voyage & des amis.');
      expect(requests.last.queryParameters, {'language': 'fr-FR'});
    },
  );
  for (final url in [
    'https://other.invalid/tv/77-a/images/backdrops',
    '/tv/777/images/backdrops',
    '/movie/77/images/backdrops',
  ]) {
    test('redirection refusée : $url', () async {
      redirect = url;
      expect((await client.artwork('tmdb:tv:77', movie: false))?.title, isNull);
      expect(requests, hasLength(1));
    });
  }
  test('suite sans identifiant TMDB : saison et décalage explicites, une seule requête d’index', () async {
    source = {
      ...mapping,
      'mappings': {'anilist_id': 1, 'type': 'TV', 'thetvdb_id': 44},
      'episodes': {
        '1': {'seasonNumber': 2, 'episodeNumber': 1},
      },
    };
    final art = await client.artwork('anilist:1', movie: false);
    expect(art?.synopsis, 'Un voyage & des amis.');
    expect((await client.clips('anilist:1'))[1]?.reference, (
      type: 'tv',
      tmdb: 77,
      season: 1,
      episode: 29,
    ));
    expect(await client.reference('anilist:1:s1:e1'), (
      type: 'tv',
      tmdb: 77,
      season: 1,
      episode: 29,
    ));
    expect(
      requests.where((u) => u.host == 'raw.githubusercontent.com'),
      hasLength(1),
    );
  });
  test(
    'une page française peut contenir des résumés de secours non traduits',
    () async {
      episodesPage = season
          .replaceFirst(
            'Il s&#39;en va.',
            'The journey begins in a distant village.',
          )
          .replaceFirst(
            '</html>',
            '''
    <div class="card" data-url="/tv/77/season/2/episode/4"><div lang="en" class="overview"><p>Welcome!</p></div></div>
    <div class="card" data-url="/tv/77/season/2/episode/5"><div class="overview"><p>Le voyage commence.</p></div></div></html>''',
          );
      final result = await client.season(77, 2);
      expect(result[3]?.synopsis, isNull);
      expect(result[4]?.synopsis, isNull);
      expect(result[5]?.synopsis, 'Le voyage commence.');
    },
  );
  test('un seul mapping pour le fond, les vignettes et la lecture, saison réelle pour le synopsis', () async {
    final artwork = client.artwork('anilist:1', movie: false);
    final clips = client.clips('anilist:1');
    expect((await client.reference('anilist:1:s1:e1'))?.season, 2);
    final info = await artwork;
    expect(info?.title, "L'aventure");
    expect(info?.synopsis, 'Un voyage & des amis.');
    expect(info?.banner, endsWith('/original/uhd.jpg'));
    expect(info?.uhd, isTrue);
    final clip = (await clips)[1]!;
    expect(clip.image, endsWith('/a.jpg'));
    expect(clip.title, 'Le début');
    final episodes = await client.season(77, 2);
    expect(episodes[3]?.synopsis, "Il s'en va.");
    expect(requests.where((u) => u.host == 'api.ani.zip'), hasLength(1));
    expect(
      requests
          .where((u) => u.host == 'www.themoviedb.org')
          .every((u) => u.queryParameters['language'] == 'fr-FR'),
      isTrue,
    );
  });
  test(
    'pas de confusion série/film ni de page de redirection ; repli TVDB',
    () async {
      expect(await client.artwork('anilist:1', movie: true), isNull);
      body = page.replaceAll('/tv/77/', '/movie/77/');
      final fallback = await client.artwork('anilist:1', movie: false);
      expect(fallback?.banner, endsWith('background.jpg'));
      expect(fallback?.uhd, isFalse);
      expect(fallback?.synopsis, isNull);
    },
  );
  test('un fond HD reste utilisable sans l’annoncer en UHD, une page anglaise ne fournit pas de texte FR', () async {
    body = page
        .replaceFirst('lang="fr"', 'lang="en"')
        .replaceFirst('3840', '640');
    final movie = await client.artwork('tmdb:tv:77', movie: false);
    expect(movie?.banner, endsWith('/hd.jpg'));
    expect(movie?.uhd, isFalse);
    expect(movie?.synopsis, isNull);
    expect(movie?.title, isNull);
  });
}
