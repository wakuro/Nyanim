import 'dart:ui' as ui;

import 'package:anima/core/di/providers.dart';
import 'package:anima/data/local/database.dart';
import 'package:anima/data/sources/local_catalog.dart';
import 'package:anima/data/sources/metadata.dart';
import 'package:anima/domain/entities/anime.dart';
import 'package:anima/domain/entities/episode.dart';
import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _id = 'anilist:1';
const _cdn = 'https://image.tmdb.org/t/p/original';
const _stale = 'https://artworks.thetvdb.com/banners/obsolete.png';
const _card = AnimeCard(
  id: _id,
  canonicalTitle: 'Exemple',
  kind: 'tv',
  status: 'finished',
  coverImageUrl: 'vignette',
  logoImageUrl: _stale,
  bannerUhd: false,
);
const _detail = Anime(
  id: _id,
  canonicalTitle: 'Exemple',
  kind: 'tv',
  status: 'finished',
  coverImageUrl: 'vignette',
  logoImageUrl: _stale,
  episodes: [Episode(id: '$_id:s1:e1', seasonNumber: 1, episodeNumber: 1)],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late LocalCatalog catalog;
  late AppDatabase db;
  var frenchWidth = 1000;
  var season = 2;
  var logo = false;
  var mismatched = false;
  var logoUnavailable = false;
  var backdropUnavailable = false;
  var missingNumber = false;
  var tvdbOnly = false;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    db = AppDatabase.inMemory();
    addTearDown(db.close);
    frenchWidth = 1000;
    season = 2;
    logo = false;
    mismatched = false;
    logoUnavailable = false;
    backdropUnavailable = false;
    missingNumber = false;
    tvdbOnly = false;
    final dio = Dio();
    addTearDown(dio.close);
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (r, h) async {
          if (r.path == '$_cdn/logo.png') {
            final recorder = ui.PictureRecorder();
            ui.Canvas(recorder)
                .drawRect(const ui.Rect.fromLTWH(1, 1, 8, 8), ui.Paint());
            final picture = recorder.endRecording();
            final image = await picture.toImage(10, 10);
            final bytes = await image.toByteData(
              format: ui.ImageByteFormat.png,
            );
            picture.dispose();
            image.dispose();
            h.resolve(
              Response(requestOptions: r, data: bytes!.buffer.asUint8List()),
            );
            return;
          }
          final path = r.uri.path;
          if ((logoUnavailable && path.endsWith('/logos')) ||
              (backdropUnavailable && path.endsWith('/backdrops'))) {
            h.reject(DioException(requestOptions: r));
            return;
          }
          final canonical = path.replaceAll('/season/2/', '/season/$season/');
          final body = r.uri.host == 'api.ani.zip'
              ? {
                  'mappings': {
                    'type': 'TV',
                    'anilist_id': mismatched ? 2 : 1,
                    'themoviedb_id': 77,
                    'imdb_id': 'tt1234567',
                  },
                  'episodes': {
                    '1': missingNumber
                        ? {
                            'title': {'fr': 'Ryomen Sukuna'},
                          }
                        : {
                            'seasonNumber': 2,
                            'episodeNumber': 1,
                            if (tvdbOnly) 'image': 'http://artworks.thetvdb.com/banners/episodes/1/123.jpg',
                          },
                    '2': {'seasonNumber': 2, 'episodeNumber': 2},
                  },
                }
              : r.uri.host == 'raw.githubusercontent.com'
              ? '[]'
              : '''<html lang="fr"><link rel="canonical" href="https://www.themoviedb.org$canonical">
      <script type="application/ld+json">{"@type":"TVSeries","genre":["Animation"],"sameAs":["https://www.imdb.com/title/tt1234567"]}</script>
      <meta property="og:title" content="Titre français">
      ${!tvdbOnly && path == '/tv/77/season/2' ? '<div class="card" data-url="/tv/77/season/2/episode/1"><h3><a>Ryomen Sukuna</a></h3><div class="overview"><p>Le combat commence.</p></div><img class="backdrop" src="https://media.themoviedb.org/t/p/w300/clip.jpg"></div>' : ''}
      ${logo && path.endsWith('/logos') ? '<li data-image-kind="title_logo" data-language="fr" data-image-url="$_cdn/logo.png"></li>' : ''}
      ${path == '/tv/77/season/2/images/posters' ? '''
        <li data-image-kind="poster" data-image-width="2000" data-image-height="3000" data-language="en-US" data-image-url="$_cdn/hd.jpg"></li>
        <li data-image-kind="poster" data-image-width="$frenchWidth" data-image-height="${frenchWidth * 3 ~/ 2}" data-language="fr-FR" data-image-url="$_cdn/fr.jpg"></li>
        <li data-image-kind="poster" data-image-width="3000" data-image-height="4500" data-language="fr" data-season-number="3" data-image-url="$_cdn/s3.jpg"></li>
      ''' : ''}''';
          h.resolve(Response(requestOptions: r, data: body));
        },
      ),
    );
    final app = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        metadataProvider.overrideWithValue(MetadataClient(dio)),
      ],
    );
    addTearDown(app.dispose);
    catalog = app.read(catalogRepositoryProvider) as LocalCatalog;
    await catalog.cache.upsertCards([_card]);
  });

  test('épisode visible : capture TVDB même si TMDB est vide', () async {
    tvdbOnly = true;
    await catalog.cache.upsertAnime(_detail);
    final enriched = await catalog.enrichEpisodes(_id, visibleEpisode: 1).last;
    expect(
      enriched.episodes.single.stillImageUrl,
      'https://artworks.thetvdb.com/banners/episodes/1/123.jpg',
    );
  });

  test(
    'corrige le titre anglais en cache et respecte ensuite le choix personnel',
    () async {
      await catalog.cache.upsertAnime(_detail);
      await db
          .update(db.cachedEpisodes)
          .write(
            const CachedEpisodesCompanion(
              title: Value('The Beginning'),
              titleFr: Value('The Beginning'),
              overviewFr: Value('The battle begins.'),
            ),
          );
      final enriched = await catalog.enrichEpisodes(_id).last;
      expect(enriched.episodes.single.titleFr, 'Ryomen Sukuna');
      expect(enriched.episodes.single.overviewFr, 'Le combat commence.');
      await catalog.setEpisodeOverride(
        '$_id:s1:e1',
        animeId: _id,
        title: 'My title',
        synopsis: 'My summary',
      );
      await catalog.cache.upsertAnime(await catalog.applyEdits(_detail));
      final manual = await catalog.enrichEpisodes(_id).last;
      expect(manual.episodes.single.titleFr, 'My title');
      expect(manual.episodes.single.overviewFr, 'My summary');
    },
  );

  test('un numéro manquant est corroboré par le titre français et le voisin de la même saison', () async {
    missingNumber = true;
    await catalog.cache.upsertAnime(_detail);
    final enriched = await catalog.enrichEpisodes(_id, visibleEpisode: 1).last;
    expect(enriched.episodes.single.frenchSummary, 'Le combat commence.');
    expect(await catalog.metadata.reference('$_id:s1:e1'), isNull);
  });
  test(
    'un résumé personnel court reste prioritaire pendant l’enrichissement',
    () async {
      await catalog.cache.upsertAnime(_detail);
      await catalog.setEpisodeOverride(
        '$_id:s1:e1',
        animeId: _id,
        synopsis: 'Défi relevé !',
      );
      await catalog.cache.upsertAnime(await catalog.applyEdits(_detail));
      final enriched = await catalog.enrichEpisodes(_id).last;
      expect(enriched.episodes.single.frenchSummary, 'Défi relevé !');
    },
  );
  test('un logo vérifié remplace l’ancien et résiste à la carte et à la fiche distantes', () async {
    logo = true;
    await catalog.enrichCard(_id);
    expect((await catalog.cache.getCard(_id))?.logoImageUrl, '$_cdn/logo.png');
    await catalog.cache.upsertCards([_card]);
    await catalog.cache.upsertAnime(_detail);
    expect((await catalog.cache.getAnime(_id))?.logoImageUrl, '$_cdn/logo.png');
  });
  test('une panne des fonds laisse les autres galeries accessibles', () async {
    backdropUnavailable = true;
    logo = true;
    await catalog.enrichCard(_id);
    final card = await catalog.cache.getCard(_id);
    expect(card?.logoImageUrl, '$_cdn/logo.png');
    expect(card?.coverImageUrl, '$_cdn/fr.jpg');
    expect(card?.titleFr, 'Titre français');
  });
  test(
    'remonte une ancienne capture à l’original, sauf choix manuel',
    () async {
      await catalog.cache.upsertAnime(_detail);
      const preview = 'https://image.tmdb.org/t/p/w300/clip.jpg';
      Future<void> putPreview() async {
        await db
            .update(db.cachedEpisodes)
            .write(
              const CachedEpisodesCompanion(stillImageUrl: Value(preview)),
            );
      }

      await putPreview();
      final upgraded = await catalog.enrichEpisodes(_id).last;
      expect(upgraded.episodes.single.stillImageUrl, '$_cdn/clip.jpg');
      await putPreview();
      await catalog.setEpisodeOverride(
        '$_id:s1:e1',
        animeId: _id,
        stillPath: preview,
      );
      final manual = await catalog.enrichEpisodes(_id).last;
      expect(manual.episodes.single.stillImageUrl, preview);
    },
  );
  test('une panne de galerie ne supprime pas le logo déjà vérifié ni ne bloque le prochain essai', () async {
    logoUnavailable = true;
    final expired = DateTime.utc(2025);
    await db
        .update(db.cachedAnimes)
        .write(
          CachedAnimesCompanion(
            logoImageUrl: const Value('$_cdn/checked.png'),
            artworkAt: Value(expired),
          ),
        );
    await catalog.enrichCard(_id);
    final saved = await db.select(db.cachedAnimes).getSingle();
    expect(saved.logoImageUrl, '$_cdn/checked.png');
    expect(saved.artworkAt?.toUtc(), expired);
    expect(saved.coverImageUrl, '$_cdn/fr.jpg');
    logoUnavailable = false;
    logo = true;
    await catalog.enrichCard(_id);
    expect((await catalog.cache.getCard(_id))?.logoImageUrl, '$_cdn/logo.png');
  });

  test(
    'une capture connue dans une autre taille CDN ne devient pas un logo',
    () async {
      logo = true;
      await catalog.cache.upsertAnime(_detail);
      await db
          .update(db.cachedEpisodes)
          .write(
            const CachedEpisodesCompanion(
              stillImageUrl: Value('https://image.tmdb.org/t/p/w780/logo.png'),
            ),
          );
      await catalog.enrichCard(_id);
      expect((await catalog.cache.getCard(_id))?.logoImageUrl, isNull);
    },
  );

  test('un ancien logo automatique non réexaminé ne paraît ni sur la carte ni sur la fiche', () async {
    await catalog.cache.upsertAnime(_detail);
    expect((await catalog.cache.getCard(_id))?.logoImageUrl, isNull);
    expect((await catalog.cache.getAnime(_id))?.logoImageUrl, isNull);
    await catalog.enrichCard(_id);
    expect((await db.select(db.cachedAnimes).getSingle()).logoImageUrl, isNull);
    await catalog.cache.upsertAnime(_detail);
    expect((await catalog.cache.getAnime(_id))?.logoImageUrl, isNull);
  });
  test('affiche française HD de la bonne saison avant l’anglaise plus grande, puis persistance', () async {
    await catalog.enrichCard(_id);
    expect((await catalog.cache.getCard(_id))?.coverImageUrl, '$_cdn/fr.jpg');
    await catalog.cache.upsertCards([_card]);
    expect((await catalog.cache.getCard(_id))?.coverImageUrl, '$_cdn/fr.jpg');
    await catalog.cache.upsertAnime(_detail);
    expect((await catalog.cache.getAnime(_id))?.coverImageUrl, '$_cdn/fr.jpg');
  });
  test('une miniature française perd face à l’original HD étranger', () async {
    frenchWidth = 140;
    await catalog.enrichCard(_id);
    expect((await catalog.cache.getCard(_id))?.coverImageUrl, '$_cdn/hd.jpg');
  });
  test('la page de la mauvaise saison est ignorée', () async {
    season = 3;
    await catalog.enrichCard(_id);
    expect((await catalog.cache.getCard(_id))?.coverImageUrl, 'vignette');
  });
  test(
    'les corrections passent avant l’enrichissement et le rafraîchissement',
    () async {
      await catalog.setAnimeOverride(
        _id,
        coverPath: 'perso',
        logoPath: 'mon-logo',
        bannerPath: 'mon-fond',
      );
      await catalog.enrichCard(_id);
      await catalog.cache.upsertCards([_card]);
      final card = await catalog.cache.getCard(_id);
      expect(card?.logoImageUrl, 'mon-logo');
      expect(card?.coverImageUrl, 'perso');
      expect(card?.bannerImageUrl, 'mon-fond');
    },
  );
  test('la correction manuelle est visible même quand la correspondance est refusée', () async {
    mismatched = true;
    await catalog.setAnimeOverride(_id, logoPath: 'mon-logo');
    await catalog.enrichCard(_id);
    expect((await catalog.cache.getCard(_id))?.logoImageUrl, 'mon-logo');
  });
}
