import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../core/result.dart';
import '../../domain/entities/anime.dart';
import '../../domain/entities/episode.dart';
import '../../domain/repositories/catalog_repository.dart';
import '../local/catalog_edits.dart';
import '../local/daos/catalog_cache_dao.dart';
import '../local/database.dart' show CachedAnime, CachedEpisode;
import '../remote/dto/catalog_dto.dart';

typedef _Json = Map<String, dynamic>;

// Champs du sélecteur/éditeur → attributs de la ligne Drift remplacés par
// applyEdits. Les champs absents du cache (start_date) restent locaux.
const _animeFields = {
  'title': ['canonicalTitle', 'titleFr', 'titleRomaji', 'titleEnglish'],
  'synopsis': ['synopsis', 'synopsisFr'],
  'tagline': ['tagline'],
  'kind': ['kind'],
  'status': ['status'],
  'season_year': ['seasonYear'],
  'season_name': ['seasonName'],
  'end_date': ['lastAirDate'],
  'number_of_episodes': ['numberOfEpisodes'],
  'episode_run_time': ['episodeRunTimeCsv', 'durationMinutes'],
  'average_score': ['averageScore'],
  'genres': ['genresCsv'],
  'studios': ['studiosCsv'],
  'color_hex': ['colorHex'],
  'cover_image_url': ['coverImageUrl'],
  'banner_image_url': ['bannerImageUrl', 'uhdBannerUrl', 'bannerPixels'],
  'logo_image_url': ['logoImageUrl'],
};
const _episodeFields = {
  'title': ['title', 'titleFr'],
  'synopsis': ['synopsis', 'overview', 'overviewFr'],
  'air_date': ['airDate'],
  'duration_minutes': ['durationSeconds'],
  'still_image_url': ['stillImageUrl', 'thumbnailUrl'],
};

/// Les corrections du profil restent distinctes des métadonnées du catalogue.
mixin LocalEdits implements CatalogRepository {
  String get profileKey;
  CatalogCacheDao get cache;

  String _animeKey(String id) => animeEditKey(profileKey, id);
  String _episodeKey(String id) =>
      'edits:${Uri.encodeComponent(profileKey)}:episode:$id';

  Future<Result<T, AppFailure>> _access<T>(
    FutureOr<T> Function(SharedPreferences) action,
  ) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return Result.ok(await action(prefs));
    } catch (_) {
      return Result.err(
        AppFailure.unknown('Corrections locales indisponibles.'),
      );
    }
  }

  _Json _read(SharedPreferences prefs, String key) {
    final raw = prefs.getString(key);
    return raw == null ? {} : jsonDecode(raw) as _Json;
  }

  Future<void> _write(SharedPreferences prefs, String key, _Json data) async {
    final saved = data.isEmpty
        ? await prefs.remove(key)
        : await prefs.setString(key, jsonEncode(data));
    if (!saved) throw StateError('Écriture refusée');
  }

  Future<Result<void, AppFailure>> _patch(
    String id, {
    bool episode = false,
    _Json? changes,
    List<String> reset = const [],
  }) => _access((prefs) async {
    final key = episode ? _episodeKey(id) : _animeKey(id);
    final fields = episode ? _episodeFields : _animeFields;
    final db = cache.attachedDatabase;
    await db.transaction(() async {
      final row = episode
          ? (await _cachedEpisode(id))?.toJson()
          : (await cache.managers.cachedAnimes
                    .filter((a) => a.id(id))
                    .getSingleOrNull())
                ?.toJson();
      late final _Json data;
      try {
        data = _read(prefs, key);
      } catch (_) {
        if (changes != null) rethrow;
        return _write(prefs, key, {});
      }
      // Le catalogue remet la fiche corrigée en cache. Ne garder que les
      // valeurs remplacées, pour pouvoir les restaurer même hors ligne.
      final original = data.remove('_original') as _Json? ?? {};
      final restore = <String, dynamic>{};
      for (final field in changes == null ? data.keys.toList() : reset) {
        data.remove(field);
        if (!episode &&
            field == 'logo_image_url' &&
            (id.startsWith('anilist:') || id.startsWith('tmdb:'))) {
          restore['artworkAt'] = null;
        }
        // Les sauvegardes v10 ne connaissaient pas encore la copie française.
        if (!episode &&
            field == 'synopsis' &&
            original.containsKey('synopsis') &&
            !original.containsKey('synopsisFr')) {
          restore['synopsisFr'] = null;
          restore['artworkAt'] = null;
        }
        for (final column in fields[field] ?? const <String>[]) {
          if (original.containsKey(column)) {
            restore[column] = original.remove(column);
          }
        }
      }
      if (row != null && restore.isNotEmpty) {
        row.addAll(restore);
        if (episode) {
          await db
              .update(db.cachedEpisodes)
              .replace(CachedEpisode.fromJson(row));
        } else {
          await db.update(db.cachedAnimes).replace(CachedAnime.fromJson(row));
        }
      }
      changes?.forEach((field, value) {
        if (value == null || reset.contains(field)) return;
        data[field] = value;
        if (row == null) return;
        for (final column in fields[field] ?? const <String>[]) {
          original.putIfAbsent(column, () => row[column]);
        }
      });
      if (original.isNotEmpty && data.isNotEmpty) data['_original'] = original;
      await _write(prefs, key, data);
    });
  });

  String? _original(_Json data, String column, String? fallback) {
    final original = data['_original'] as _Json?;
    if (original != null && original.containsKey(column)) {
      return original[column] as String?;
    }
    return fallback;
  }

  @override
  Future<Result<AnimeOverride, AppFailure>> getAnimeOverride(String animeId) =>
      _access((prefs) => _animeEdit(animeId, _read(prefs, _animeKey(animeId))));

  AnimeOverride _animeEdit(String id, _Json data) {
    final dto = AnimeOverrideDto.fromJson({...data, 'anime_id': id});
    return AnimeOverride(
      animeId: id,
      title: dto.title,
      synopsis: dto.synopsis,
      tagline: dto.tagline,
      kind: dto.kind,
      status: dto.status,
      seasonYear: dto.seasonYear,
      seasonName: dto.seasonName,
      startDate: dto.startDate,
      endDate: dto.endDate,
      numberOfEpisodes: dto.numberOfEpisodes,
      episodeRunTime: dto.episodeRunTime,
      averageScore: dto.averageScore,
      studios: dto.studios,
      genres: dto.genres,
      colorHex: dto.colorHex,
      coverImageUrl: dto.coverImageUrl,
      bannerImageUrl: dto.bannerImageUrl,
      logoImageUrl: dto.logoImageUrl,
    );
  }

  @override
  Future<Result<void, AppFailure>> setAnimeOverride(
    String animeId, {
    String? title,
    String? synopsis,
    String? tagline,
    String? kind,
    String? status,
    int? seasonYear,
    String? seasonName,
    DateTime? startDate,
    DateTime? endDate,
    int? numberOfEpisodes,
    int? episodeRunTime,
    double? averageScore,
    List<String>? studios,
    List<String>? genres,
    String? colorHex,
    String? coverPath,
    String? bannerPath,
    String? logoPath,
    List<String> reset = const [],
  }) => _patch(
    animeId,
    changes: {
      'title': title,
      'synopsis': synopsis,
      'tagline': tagline,
      'kind': kind,
      'status': status,
      'season_year': seasonYear,
      'season_name': seasonName,
      'start_date': startDate?.toIso8601String(),
      'end_date': endDate?.toIso8601String(),
      'number_of_episodes': numberOfEpisodes,
      'episode_run_time': episodeRunTime,
      'average_score': averageScore,
      'studios': studios,
      'genres': genres,
      'color_hex': colorHex,
      'cover_image_url': coverPath,
      'banner_image_url': bannerPath,
      'logo_image_url': logoPath,
    },
    reset: reset,
  );

  @override
  Future<Result<void, AppFailure>> clearAnimeOverride(String animeId) =>
      _patch(animeId);

  @override
  Future<Result<EpisodeOverride, AppFailure>> getEpisodeOverride(
    String episodeId,
  ) => _access(
    (prefs) => _episodeEdit(episodeId, _read(prefs, _episodeKey(episodeId))),
  );

  EpisodeOverride _episodeEdit(String id, _Json data) {
    final dto = EpisodeOverrideDto.fromJson({...data, 'episode_id': id});
    return EpisodeOverride(
      episodeId: id,
      title: dto.title,
      synopsis: dto.synopsis,
      airDate: dto.airDate,
      durationMinutes: dto.durationMinutes,
      stillImageUrl: dto.stillImageUrl,
    );
  }

  @override
  Future<Result<void, AppFailure>> setEpisodeOverride(
    String episodeId, {
    required String animeId,
    String? title,
    String? synopsis,
    DateTime? airDate,
    int? durationMinutes,
    String? stillPath,
    List<String> reset = const [],
  }) => _patch(
    episodeId,
    episode: true,
    changes: {
      'title': title,
      'synopsis': synopsis,
      'air_date': airDate?.toIso8601String(),
      'duration_minutes': durationMinutes,
      'still_image_url': stillPath,
    },
    reset: reset,
  );

  @override
  Future<Result<void, AppFailure>> clearEpisodeOverride(
    String episodeId, {
    required String animeId,
  }) => _patch(episodeId, episode: true);

  /// La clé fournie par le sélecteur est directement l'URL déjà connue.
  List<AnimeArtwork> _images(
    String kind,
    String? selected,
    Iterable<String?> urls,
  ) => [
    for (final url in urls.whereType<String>().toSet())
      if (url.trim().isNotEmpty)
        AnimeArtwork(
          kind: kind,
          path: url,
          thumbUrl: url,
          fullUrl: url,
          selected: url == selected,
        ),
  ];

  @override
  Future<Result<AnimeArtworkSet, AppFailure>> getAnimeArtwork(String animeId) =>
      _access((prefs) async {
        final card = await cache.getCard(animeId);
        final episodes = await cache.managers.cachedEpisodes
            .filter((e) => e.animeId(animeId))
            .get();
        final data = _read(prefs, _animeKey(animeId));
        final edit = _animeEdit(animeId, data);
        final cover = edit.coverImageUrl ?? card?.coverImageUrl;
        final banner = edit.bannerImageUrl ?? card?.bannerImageUrl;
        final logo = edit.logoImageUrl ?? card?.logoImageUrl;
        final defaultCover = _original(
          data,
          'coverImageUrl',
          card?.coverImageUrl,
        );
        final defaultBanner = _original(
          data,
          'bannerImageUrl',
          card?.bannerImageUrl,
        );
        final defaultLogo = _original(data, 'logoImageUrl', card?.logoImageUrl);
        return AnimeArtworkSet(
          animeId: animeId,
          coverImageUrl: cover,
          bannerImageUrl: banner,
          logoImageUrl: logo,
          defaultCoverImageUrl: defaultCover,
          defaultBannerImageUrl: defaultBanner,
          defaultLogoImageUrl: defaultLogo,
          images: [
            ..._images('poster', cover, [defaultCover, cover]),
            ..._images('backdrop', banner, [
              defaultBanner,
              banner,
              for (final e in episodes) ...[e.stillImageUrl, e.thumbnailUrl],
            ]),
            ..._images('logo', logo, [defaultLogo, logo]),
          ],
        );
      });

  // Les identifiants des extensions ne codent pas forcément celui de l'œuvre.
  Future<CachedEpisode?> _cachedEpisode(String id) =>
      cache.managers.cachedEpisodes.filter((e) => e.id(id)).getSingleOrNull();

  @override
  Future<Result<EpisodeArtworkSet, AppFailure>> getEpisodeArtwork(
    String episodeId,
  ) => _access((prefs) async {
    final e = await _cachedEpisode(episodeId);
    final data = _read(prefs, _episodeKey(episodeId));
    final edit = _episodeEdit(episodeId, data);
    final thumbnail = _original(data, 'thumbnailUrl', e?.thumbnailUrl);
    final original =
        _original(data, 'stillImageUrl', e?.stillImageUrl) ?? thumbnail;
    final current = edit.stillImageUrl ?? original;
    final banners = <String?>{};
    if (e != null) {
      final anime = _read(prefs, _animeKey(e.animeId));
      banners.addAll([
        anime['banner_image_url'] as String?,
        _original(anime, 'bannerImageUrl', null),
        (await cache.getCard(e.animeId))?.bannerImageUrl,
      ]);
    }
    return EpisodeArtworkSet(
      episodeId: episodeId,
      stillImageUrl: current,
      defaultStillImageUrl: original,
      images: [
        ..._images(
          'still',
          current,
          [original, thumbnail, current].where((url) => !banners.contains(url)),
        ),
        ..._images('backdrop', current, banners),
      ],
    );
  });

  /// À appliquer à la fiche source avant de la mettre en cache. Une correction
  /// illisible ne doit pas masquer les autres épisodes ni bloquer la lecture.
  Future<Anime> applyEdits(Anime anime, {Anime? previous}) async {
    final prefs = await SharedPreferences.getInstance();
    final edit = (await getAnimeOverride(anime.id)).valueOrNull;
    final episodes = <Episode>[];
    final combined = {
      for (final e in [...?previous?.episodes, ...anime.episodes]) e.id: e,
    };
    for (final episode in combined.values) {
      if (!prefs.containsKey(_episodeKey(episode.id))) {
        episodes.add(episode);
        continue;
      }
      final correction = (await getEpisodeOverride(episode.id)).valueOrNull;
      episodes.add(
        correction == null ? episode : _applyEpisode(episode, correction),
      );
    }
    final seasons = {
      for (final s in [...?previous?.seasons, ...anime.seasons])
        s.seasonNumber: s,
    };
    if (previous != null) {
      episodes.sort(
        (a, b) => a.seasonNumber == b.seasonNumber
            ? a.episodeNumber.compareTo(b.episodeNumber)
            : a.seasonNumber.compareTo(b.seasonNumber),
      );
      for (final n in episodes.map((e) => e.seasonNumber).toSet()) {
        seasons[n] = AnimeSeasonInfo(
          seasonNumber: n,
          title: seasons[n]?.title,
          episodeCount: anime.status == 'finished'
              ? episodes.where((e) => e.seasonNumber == n).length
              : seasons[n]?.episodeCount,
        );
      }
    }
    return Anime(
      id: anime.id,
      canonicalTitle: edit?.title ?? anime.canonicalTitle,
      titleFr: edit?.title ?? anime.titleFr,
      titleRomaji: edit?.title ?? anime.titleRomaji,
      titleEnglish: edit?.title ?? anime.titleEnglish,
      titleNative: anime.titleNative,
      kind: edit?.kind ?? anime.kind,
      status: edit?.status ?? anime.status,
      synopsis: edit?.synopsis ?? anime.synopsis,
      coverImageUrl: edit?.coverImageUrl ?? anime.coverImageUrl,
      bannerImageUrl: edit?.bannerImageUrl ?? anime.bannerImageUrl,
      bannerUhd:
          edit?.bannerImageUrl != null &&
              edit?.bannerImageUrl != anime.bannerImageUrl
          ? false
          : anime.bannerUhd,
      logoImageUrl: edit?.logoImageUrl ?? anime.logoImageUrl,
      colorHex: edit?.colorHex ?? anime.colorHex,
      seasonYear: edit?.seasonYear ?? anime.seasonYear,
      seasonName: edit?.seasonName ?? anime.seasonName,
      averageScore: scoreOnTen(edit?.averageScore) ?? anime.averageScore,
      externalPopularity: anime.externalPopularity,
      voteCount: anime.voteCount,
      tagline: edit?.tagline ?? anime.tagline,
      homepage: anime.homepage,
      inProduction: anime.inProduction,
      originalLanguage: anime.originalLanguage,
      originCountry: anime.originCountry,
      languages: anime.languages,
      numberOfEpisodes:
          edit?.numberOfEpisodes ??
          (previous != null &&
                  anime.status == 'finished' &&
                  episodes.length > (anime.numberOfEpisodes ?? 0)
              ? episodes.length
              : anime.numberOfEpisodes),
      numberOfSeasons: previous == null
          ? anime.numberOfSeasons
          : seasons.length,
      episodeRunTime: edit?.episodeRunTime == null
          ? anime.episodeRunTime
          : [edit!.episodeRunTime!],
      tmdbType: anime.tmdbType,
      mediaType: anime.mediaType,
      lastAirDate: edit?.endDate ?? anime.lastAirDate,
      nextAiringAt: anime.nextAiringAt,
      networks: anime.networks,
      createdBy: anime.createdBy,
      tmdbId: anime.tmdbId,
      studios: edit?.studios ?? anime.studios,
      genres: edit?.genres ?? anime.genres,
      seasons: seasons.values.toList(),
      episodes: episodes,
    );
  }

  Episode _applyEpisode(Episode e, EpisodeOverride edit) => Episode(
    id: e.id,
    seasonNumber: e.seasonNumber,
    episodeNumber: e.episodeNumber,
    title: edit.title ?? e.title,
    titleFr: edit.title ?? e.titleFr,
    synopsis: edit.synopsis ?? e.synopsis,
    overview: edit.synopsis ?? e.overview,
    overviewFr: edit.synopsis ?? e.overviewFr,
    airDate: edit.airDate ?? e.airDate,
    durationSeconds: edit.durationMinutes == null
        ? e.durationSeconds
        : edit.durationMinutes! * 60,
    thumbnailUrl: edit.stillImageUrl ?? e.thumbnailUrl,
    stillImageUrl: edit.stillImageUrl ?? e.stillImageUrl,
    tmdbVoteAverage: e.tmdbVoteAverage,
    tmdbVoteCount: e.tmdbVoteCount,
    sourceCount: e.sourceCount,
    progressSeconds: e.progressSeconds,
    isCompleted: e.isCompleted,
  );
}
