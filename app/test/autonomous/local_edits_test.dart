import 'package:anima/data/local/daos/catalog_cache_dao.dart';
import 'package:anima/data/local/database.dart';
import 'package:anima/data/sources/local_edits.dart';
import 'package:anima/domain/entities/anime.dart';
import 'package:anima/domain/entities/episode.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Catalog extends Fake with LocalEdits {
  _Catalog(this.profileKey, this.cache);

  @override
  final String profileKey;
  @override
  final CatalogCacheDao cache;
}

const _id = 'anilist:1';
const _episode = 'opaque:episode';
const _anime = Anime(
  id: _id,
  canonicalTitle: 'Original',
  titleFr: 'Français',
  titleRomaji: 'Romaji',
  titleEnglish: 'English',
  titleNative: '日本語',
  kind: 'tv',
  status: 'finished',
  synopsis: 'Résumé',
  coverImageUrl: 'https://img/cover',
  bannerImageUrl: 'https://img/banner',
  bannerUhd: true,
  logoImageUrl: 'https://img/logo',
  externalPopularity: 45,
  voteCount: 123,
  homepage: 'https://site/',
  inProduction: false,
  originalLanguage: 'ja',
  originCountry: ['JP'],
  languages: ['ja', 'fr'],
  numberOfSeasons: 2,
  episodeRunTime: [24, 48],
  tmdbType: 'Scripted',
  mediaType: 'tv',
  networks: ['NHK'],
  createdBy: ['Auteur'],
  tmdbId: 321,
  studios: ['Studio'],
  genres: ['Action'],
  seasons: [AnimeSeasonInfo(seasonNumber: 2, title: 'Suite')],
  episodes: [
    Episode(
      id: _episode,
      seasonNumber: 2,
      episodeNumber: 5,
      title: 'Original',
      titleFr: 'Début',
      overviewFr: 'Ancien résumé',
      thumbnailUrl: 'https://img/thumb',
      stillImageUrl: 'https://img/still',
      durationSeconds: 1440,
      sourceCount: 4,
      progressSeconds: 90,
      isCompleted: true,
      tmdbVoteAverage: 7.6,
      tmdbVoteCount: 89,
    ),
    Episode(id: 'other', seasonNumber: 2, episodeNumber: 6),
  ],
);

void main() {
  late CatalogCacheDao cache;
  late _Catalog repo;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    final db = AppDatabase.inMemory();
    addTearDown(db.close);
    cache = db.catalogCacheDao;
    repo = _Catalog('guest', cache);
  });

  test('restaurer un synopsis corrigé avant la migration v11 efface sa copie française', () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      'edits:guest:anime:$_id',
      '{"synopsis":"Perso","_original":{"synopsis":"Original"}}',
    );
    final fr = CatalogCacheDao(cache.attachedDatabase, french: () => true);
    await fr.upsertAnime(
      await repo.applyEdits(_anime),
      edit: (await repo.getAnimeOverride(_id)).valueOrNull,
    );
    expect((await fr.getCard(_id))?.synopsis, 'Perso');
    await repo.clearAnimeOverride(_id);
    expect((await fr.getCard(_id))?.synopsis, 'Original');
  });

  test('rouvrir une série en cours ne transforme pas le nombre diffusé en total de saison', () async {
    const ongoing = Anime(
      id: _id,
      canonicalTitle: 'Série',
      kind: 'tv',
      status: 'releasing',
      seasons: [AnimeSeasonInfo(seasonNumber: 1)],
      episodes: [Episode(id: 'e1', seasonNumber: 1, episodeNumber: 1)],
    );
    final merged = await repo.applyEdits(ongoing, previous: ongoing);
    expect(merged.numberOfEpisodes, isNull);
    expect(merged.seasons.single.episodeCount, isNull);
  });

  test(
    'fiche : fusion partielle, dates et champs non corrigés conservés',
    () async {
      final start = DateTime.utc(2024, 1, 2);
      final end = DateTime.utc(2024, 7, 3);
      await repo.setAnimeOverride(
        _id,
        title: 'Titre',
        synopsis: 'Nouveau',
        tagline: 'Accroche',
        kind: 'ova',
        status: 'releasing',
        seasonYear: 2024,
        seasonName: 'winter',
        startDate: start,
        endDate: end,
        numberOfEpisodes: 8,
        episodeRunTime: 30,
        averageScore: 8.5,
        studios: ['A', 'B'],
        genres: [],
        colorHex: '#abcdef',
      );
      final reopened = _Catalog('guest', cache);
      await reopened.setAnimeOverride(_id, synopsis: 'Révisé');
      final saved = (await reopened.getAnimeOverride(_id)).valueOrNull!;
      expect(saved.animeId, _id);
      expect(saved.startDate, start);
      expect(saved.endDate, end);
      expect(saved.title, 'Titre');
      final a = await reopened.applyEdits(_anime);
      expect([
        a.canonicalTitle,
        a.titleFr,
        a.titleRomaji,
        a.titleEnglish,
      ], everyElement('Titre'));
      expect(a.titleNative, _anime.titleNative);
      expect(a.synopsis, 'Révisé');
      expect(a.tagline, 'Accroche');
      expect(a.kind, 'ova');
      expect(a.status, 'releasing');
      expect(a.seasonYear, 2024);
      expect(a.seasonName, 'winter');
      expect(a.lastAirDate, end);
      expect(a.numberOfEpisodes, 8);
      expect(a.episodeRunTime, [30]);
      expect(a.averageScore, 8.5);
      expect(a.studios, ['A', 'B']);
      expect(a.genres, isEmpty);
      expect(a.colorHex, '#abcdef');
      expect(a.bannerUhd, isTrue);
      expect(a.externalPopularity, 45);
      expect(a.voteCount, 123);
      expect(a.homepage, _anime.homepage);
      expect(a.inProduction, isFalse);
      expect(a.originalLanguage, 'ja');
      expect(a.originCountry, ['JP']);
      expect(a.languages, ['ja', 'fr']);
      expect(a.numberOfSeasons, 2);
      expect(a.tmdbType, 'Scripted');
      expect(a.mediaType, 'tv');
      expect(a.networks, ['NHK']);
      expect(a.createdBy, ['Auteur']);
      expect(a.tmdbId, 321);
      expect(a.seasons.single.title, 'Suite');
      await repo.setAnimeOverride(
        _id,
        reset: ['title', 'episode_run_time', 'genres'],
      );
      final reset = await repo.applyEdits(_anime);
      expect(reset.canonicalTitle, 'Original');
      expect(reset.episodeRunTime, [24, 48]);
      expect(reset.genres, ['Action']);
      expect(reset.synopsis, 'Révisé');
    },
  );

  test('épisode : la correction cible toutes les variantes affichées et garde la progression', () async {
    final date = DateTime(2026, 2, 1);
    await repo.setEpisodeOverride(
      _episode,
      animeId: _id,
      title: 'Suite',
      airDate: date,
    );
    await repo.setEpisodeOverride(
      _episode,
      animeId: _id,
      synopsis: 'Synopsis',
      durationMinutes: 45,
    );
    final reopened = _Catalog('guest', cache);
    final edit = (await reopened.getEpisodeOverride(_episode)).valueOrNull!;
    expect(edit.episodeId, _episode);
    expect(edit.durationMinutes, 45);
    expect(edit.airDate, date);
    final a = await reopened.applyEdits(_anime);
    final e = a.episodes.first;
    expect(e.title, 'Suite');
    expect(e.titleFr, 'Suite');
    expect([e.synopsis, e.overview, e.overviewFr], everyElement('Synopsis'));
    expect(e.durationSeconds, 2700);
    expect(e.airDate, date);
    expect(e.seasonNumber, 2);
    expect(e.episodeNumber, 5);
    expect(e.sourceCount, 4);
    expect(e.progressSeconds, 90);
    expect(e.isCompleted, isTrue);
    expect(e.tmdbVoteAverage, 7.6);
    expect(e.tmdbVoteCount, 89);
    expect(a.episodes.last.title, isNull);
    await repo.setEpisodeOverride(
      _episode,
      animeId: _id,
      reset: ['duration_minutes', 'air_date'],
    );
    final reset = (await repo.applyEdits(_anime)).episodes.first;
    expect(reset.durationSeconds, 1440);
    expect(reset.airDate, isNull);
    expect(reset.titleFr, 'Suite');
  });

  test('effacer une correction ne touche ni les autres profils ni les autres objets', () async {
    final account = _Catalog('account', cache);
    await repo.setAnimeOverride(_id, title: 'Invité');
    await repo.setEpisodeOverride(
      _episode,
      animeId: _id,
      title: 'Épisode invité',
    );
    expect((await account.getAnimeOverride(_id)).valueOrNull!.title, isNull);
    expect(
      (await account.getEpisodeOverride(_episode)).valueOrNull!.title,
      isNull,
    );
    await account.setAnimeOverride(_id, title: 'Compte');
    await account.setEpisodeOverride(
      _episode,
      animeId: _id,
      title: 'Épisode compte',
    );
    expect((await repo.clearAnimeOverride(_id)).isOk, isTrue);
    expect((await repo.applyEdits(_anime)).canonicalTitle, 'Original');
    expect(
      (await repo.getEpisodeOverride(_episode)).valueOrNull!.title,
      'Épisode invité',
    );
    expect(
      (await repo.clearEpisodeOverride(_episode, animeId: _id)).isOk,
      isTrue,
    );
    expect((await repo.applyEdits(_anime)).episodes.first.titleFr, 'Début');
    final other = await account.applyEdits(_anime);
    expect(other.canonicalTitle, 'Compte');
    expect(other.episodes.first.title, 'Épisode compte');
  });

  test('images de fiche : choisir une vignette comme bannière et restaurer le catalogue', () async {
    await cache.upsertAnime(_anime);
    // Le sélecteur n'expose que les logos publics déjà réexaminés.
    await cache
        .update(cache.cachedAnimes)
        .write(CachedAnimesCompanion(artworkAt: Value(DateTime.now())));
    final initial = (await repo.getAnimeArtwork(_id)).valueOrNull!;
    expect(initial.hasOverride, isFalse);
    final poster = initial.of('poster').single;
    final logo = initial.of('logo').single;
    expect(poster.selected, isTrue);
    expect(logo.fullUrl, _anime.logoImageUrl);
    final banner = initial
        .of('backdrop')
        .firstWhere((i) => i.fullUrl == 'https://img/still');
    await repo.setAnimeOverride(
      _id,
      coverPath: poster.path,
      bannerPath: banner.path,
      logoPath: logo.path,
    );
    final edit = (await repo.getAnimeOverride(_id)).valueOrNull!;
    expect(edit.coverImageUrl, poster.fullUrl);
    expect(edit.logoImageUrl, logo.fullUrl);
    final a = await repo.applyEdits(_anime);
    expect(a.bannerImageUrl, banner.fullUrl);
    expect(a.bannerUhd, isFalse);
    await cache.upsertAnime(a);
    final selected = (await _Catalog('guest', cache).getAnimeArtwork(_id))
        .valueOrNull!;
    expect(selected.hasOverride, isTrue);
    expect(selected.defaultBannerImageUrl, _anime.bannerImageUrl);
    expect(
      selected.of('backdrop').singleWhere((i) => i.selected).path,
      banner.path,
    );
    await repo.setAnimeOverride(_id, reset: ['banner_image_url']);
    await repo.setAnimeOverride(_id, reset: ['logo_image_url']);
    expect(
      (await cache.getCard(_id))?.logoImageUrl,
      isNull,
      reason: 'L’ancien logo sauvegardé doit être réexaminé',
    );
    expect(
      (await repo.applyEdits(_anime)).bannerImageUrl,
      _anime.bannerImageUrl,
    );
  });

  test(
    'épisode : proposer ses deux images et la bannière, une seule sélection',
    () async {
      await cache.upsertAnime(_anime);
      final initial = (await repo.getEpisodeArtwork(_episode)).valueOrNull!;
      expect(
        initial.images.where((i) => i.kind == 'still').map((i) => i.fullUrl),
        unorderedEquals(['https://img/still', 'https://img/thumb']),
      );
      final banner = initial.images.singleWhere((i) => i.kind == 'backdrop');
      expect(banner.fullUrl, _anime.bannerImageUrl);
      await repo.setEpisodeOverride(
        _episode,
        animeId: _id,
        stillPath: banner.path,
      );
      final a = await repo.applyEdits(_anime);
      expect(a.episodes.first.stillImageUrl, banner.fullUrl);
      expect(a.episodes.first.thumbnailUrl, banner.fullUrl);
      await cache.upsertAnime(a);
      final selected = (await repo.getEpisodeArtwork(_episode)).valueOrNull!;
      expect(selected.defaultStillImageUrl, 'https://img/still');
      expect(selected.images.singleWhere((i) => i.selected).kind, 'backdrop');
      await repo.setEpisodeOverride(
        _episode,
        animeId: _id,
        reset: ['still_image_url'],
      );
      final e = (await repo.applyEdits(_anime)).episodes.first;
      expect(e.stillImageUrl, 'https://img/still');
      expect(e.thumbnailUrl, 'https://img/thumb');
    },
  );

  test(
    'une carte seule suffit et un cache vide donne une liste vide',
    () async {
      await cache.upsertCards(const [
        AnimeCard(
          id: _id,
          canonicalTitle: 'Test',
          kind: 'tv',
          status: 'finished',
          coverImageUrl: 'https://img/card',
        ),
      ]);
      expect(
        (await repo.getAnimeArtwork(_id)).valueOrNull!.images.single.fullUrl,
        'https://img/card',
      );
      expect(
        (await repo.getEpisodeArtwork('unknown')).valueOrNull!.images,
        isEmpty,
      );
    },
  );

  test('hors ligne : reset puis effacement rétablissent le cache après réouverture', () async {
    await cache.upsertAnime(_anime);
    await repo.setAnimeOverride(
      _id,
      title: 'Modifié',
      synopsis: 'Autre',
      bannerPath: 'https://img/still',
      episodeRunTime: 50,
    );
    await repo.setEpisodeOverride(
      _episode,
      animeId: _id,
      title: 'Modifié',
      stillPath: 'https://img/banner',
      durationMinutes: 45,
    );
    await cache.upsertAnime(await repo.applyEdits(_anime));
    final reopened = _Catalog('guest', cache);
    await reopened.setAnimeOverride(_id, reset: ['banner_image_url', 'title']);
    await reopened.setEpisodeOverride(
      _episode,
      animeId: _id,
      reset: ['still_image_url'],
    );
    final partial = await reopened.applyEdits((await cache.getAnime(_id))!);
    expect(partial.canonicalTitle, 'Original');
    expect(partial.titleFr, 'Français');
    expect(partial.synopsis, 'Autre');
    expect(partial.bannerImageUrl, _anime.bannerImageUrl);
    expect(partial.episodes.first.titleFr, 'Modifié');
    expect(partial.episodes.first.stillImageUrl, 'https://img/still');
    expect(partial.episodes.first.thumbnailUrl, 'https://img/thumb');
    await cache.upsertAnime(partial);
    await reopened.clearAnimeOverride(_id);
    await reopened.clearEpisodeOverride(_episode, animeId: _id);
    final original = await reopened.applyEdits((await cache.getAnime(_id))!);
    expect(original.synopsis, 'Résumé');
    expect(original.episodeRunTime, [24, 48]);
    expect(original.episodes.first.titleFr, 'Début');
    expect(original.episodes.first.durationSeconds, 1440);
    expect((await SharedPreferences.getInstance()).getKeys(), isEmpty);
  });

  test(
    'un document illisible peut être effacé sans bloquer la fiche',
    () async {
      await repo.setAnimeOverride(_id, title: 'Test');
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(prefs.getKeys().single, 'invalide');
      expect((await repo.getAnimeOverride(_id)).isErr, isTrue);
      expect((await repo.applyEdits(_anime)).canonicalTitle, 'Original');
      expect((await repo.clearAnimeOverride(_id)).isOk, isTrue);
      expect((await repo.getAnimeOverride(_id)).valueOrNull!.title, isNull);
    },
  );
}
