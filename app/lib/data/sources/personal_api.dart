import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show BooleanExpressionOperators;

import '../../core/result.dart';
import '../../domain/entities/anime.dart';
import '../../domain/entities/episode.dart';
import '../../domain/entities/simulcast_entry.dart';
import '../../domain/repositories/catalog_repository.dart';
import '../local/daos/catalog_cache_dao.dart';
import '../local/database.dart';
import '../remote/api_client.dart';
import '../remote/dto/catalog_dto.dart';
import '../remote/dto/home_dto.dart';
import '../remote/media_url.dart';
import '../repositories/catalog_repository_impl.dart';
import 'metadata.dart';
import 'plugins.dart';

/// Les UUID ne sont uniques qu'au sein d'une instance. Le préfixe reste
/// stable si l'adresse privée change ou si un autre appareil la configure.
class PersonalApi {
  PersonalApi(this.plugin, ApiClient client, CatalogCacheDao cache)
    : dio = client.dio,
      db = cache.attachedDatabase,
      repository = CatalogRepositoryImpl(api: client, cache: cache);

  final SourcePlugin plugin;
  final Dio dio;
  final AppDatabase db;
  final CatalogRepositoryImpl repository;
  String get prefix => 'api:${plugin.id}:';
  final _aliases = <String, String>{};

  String _work(String raw, int? tmdb, String type) {
    final own = _id(raw);
    if (tmdb == null || tmdb <= 0 || !const ['movie', 'tv'].contains(type)) {
      return own;
    }
    final key = 'tmdb:$type:$tmdb';
    _aliases[key] = own;
    return key;
  }

  Future<String?> alias(String id) async {
    if (db.isClosing) return null;
    final match =
        await (db.select(db.sourceAliases)..where(
              (t) => t.instance.equals(plugin.id) & t.portable.equals(id),
            ))
            .getSingleOrNull();
    return match?.sourceId;
  }

  Future<void> _remember() async {
    if (_aliases.isEmpty || db.isClosing) return;
    await db.transaction(() async {
      final current = await (db.select(
        db.sourcePlugins,
      )..where((t) => t.id.equals(plugin.id))).getSingleOrNull();
      if (current?.localUrl != plugin.url) return;
      await db.batch(
        (b) => b.insertAllOnConflictUpdate(db.sourceAliases, [
          for (final e in _aliases.entries)
            SourceAliasesCompanion.insert(
              instance: plugin.id,
              portable: e.key,
              sourceId: e.value,
            ),
        ]),
      );
    });
  }

  static final _uuid = RegExp(
    r'^[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$',
  );
  String _id(String id) {
    if (!_uuid.hasMatch(id)) {
      throw const FormatException('Identifiant de source incorrect.');
    }
    return '$prefix$id';
  }

  String _raw(String id) {
    if (!id.startsWith(prefix) ||
        !_uuid.hasMatch(id.substring(prefix.length))) {
      throw const FormatException('Instance incompatible.');
    }
    return id.substring(prefix.length);
  }

  String? _image(String? path) =>
      sourceArtwork(plugin, absoluteMediaUrl(path, plugin.url!));
  AnimeCard _card(AnimeCardDto c) => AnimeCard(
    id: _work(c.id, c.tmdbId, isMovieKind(c.kind) ? 'movie' : 'tv'),
    tmdbId: c.tmdbId,
    mediaType: isMovieKind(c.kind) ? 'movie' : 'tv',
    canonicalTitle: c.canonicalTitle,
    titleRomaji: c.titleRomaji,
    titleFr: c.titleFr,
    kind: c.kind,
    status: c.status,
    seasonYear: c.seasonYear,
    averageScore: scoreOnTen(c.averageScore),
    synopsis: c.synopsis,
    coverImageUrl: _image(c.coverImageUrl),
    bannerImageUrl: _image(c.bannerImageUrl),
    logoImageUrl: _image(c.logoImageUrl),
    bannerUhd: c.bannerUhd,
    colorHex: c.colorHex,
    episodeCount: c.numberOfEpisodes,
    durationMinutes: c.durationMinutes,
    genres: c.genres.map((g) => g.nameFr).toList(),
  );

  Future<List<HomeSection>> home() async {
    final response = await dio.get<Map<String, dynamic>>('/api/home');
    final sections = [
      for (final section in HomeResponseDto.fromJson(response.data!).sections)
        if (section.key != 'latest_episodes')
          HomeSection(
            key: '${plugin.id}:${section.key}',
            title: section.title,
            items: section.items.map(_card).toList(),
          ),
    ];
    await _remember();
    return sections;
  }

  Future<List<SimulcastEntry>> schedule() async {
    final response = await dio.get<Map<String, dynamic>>(
      '/api/simulcast',
      queryParameters: {'compact': true},
    );
    final rows = (response.data!['schedule'] as List)
        .cast<Map<String, dynamic>>()
        .map(SimulcastEntryDto.fromJson);
    final entries = [
      for (final item in rows)
        if (item.airsAt != null)
          SimulcastEntry(
            anime: _card(item.anime),
            airsAt: item.airsAt!.toLocal(),
            episodeNumber: item.episodeNumber,
            timeIsEstimated: item.timeIsEstimated,
          ),
    ];
    await _remember();
    return entries;
  }

  Future<List<SearchHit>> search(
    String query, {
    CancelToken? cancelToken,
  }) async {
    final response = await dio.get<List<dynamic>>(
      '/api/search',
      cancelToken: cancelToken,
      queryParameters: {'q': query, 'limit': 24},
    );
    final hits = response.data!.cast<Map<String, dynamic>>().map(
      SearchHitDto.fromJson,
    );
    final results = [
      for (final hit in hits)
        if (hit.animeId != null ||
            ((hit.tmdbId ?? 0) > 0 &&
                const ['tv', 'movie'].contains(hit.mediaType)))
          SearchHit(
            title: hit.title,
            animeId: hit.animeId == null
                ? null
                : _work(hit.animeId!, hit.tmdbId, hit.mediaType),
            tmdbId: hit.tmdbId,
            mediaType: hit.mediaType,
            matchedTitle: hit.matchedTitle,
            titleRomaji: hit.titleRomaji,
            year: hit.year,
            coverImageUrl: _image(hit.coverImageUrl),
            bannerImageUrl: _image(hit.bannerImageUrl),
            logoImageUrl: _image(hit.logoImageUrl),
            colorHex: hit.colorHex,
            kind: hit.animeId == null ? hit.mediaType : hit.kind,
            status: hit.status,
            averageScore: hit.averageScore,
          ),
    ];
    await _remember();
    return results;
  }

  Future<AnimeCard> importCard(int tmdbId, String mediaType) async {
    final response = await dio.post<Map<String, dynamic>>(
      '/api/anime/import',
      data: {'tmdb_id': tmdbId, 'media_type': mediaType},
    );
    final dto = AnimeCardDto.fromJson(response.data!);
    if (dto.tmdbId != null && dto.tmdbId != tmdbId) {
      throw const FormatException('Fiche inattendue.');
    }
    final card = _card(dto.copyWith(tmdbId: tmdbId));
    if (card.isMovie != (mediaType == 'movie')) {
      throw const FormatException('Type inattendu.');
    }
    await _remember();
    return card;
  }

  Future<Anime> detail(String id, {CancelToken? cancelToken}) async {
    final portable = id.startsWith('tmdb:');
    var own = portable ? await alias(id) : id;
    if (own == null) {
      final key = RegExp(r'^tmdb:(movie|tv):([1-9]\d*)$').firstMatch(id);
      if (key == null) throw const FormatException('Clé incorrecte.');
      final result = await dio.get<Map<String, dynamic>>(
        '/api/anime/by-tmdb/${key[1]}/${key[2]}',
        cancelToken: cancelToken,
      );
      own = _id(result.data!['id'] as String);
    }
    final response = await dio.get<Map<String, dynamic>>(
      '/api/anime/${_raw(own)}',
      cancelToken: cancelToken,
      queryParameters: {'compact': true},
    );
    final data = response.data!;
    final dto = AnimeDetailDto.fromJson(data);
    if (_id(dto.id) != own ||
        (portable && 'tmdb:${dto.mediaType}:${dto.tmdbId}' != id)) {
      throw const FormatException('Fiche inattendue.');
    }
    if (portable) _aliases[id] = own;
    String episodeKey(EpisodeDto e) {
      final source = _id(e.id);
      if (!portable || e.seasonNumber < 0 || e.episodeNumber < 0) return source;
      final key = '$id:s${e.seasonNumber}:e${e.episodeNumber}';
      if (_aliases.containsKey(key)) {
        throw const FormatException('Épisode ambigu.');
      }
      _aliases[key] = source;
      return key;
    }

    final episodes = [
      for (final e in dto.episodes)
        e.copyWith(
          id: episodeKey(e),
          progressSeconds: null,
          isCompleted: false,
          thumbnailUrl: _image(e.thumbnailUrl),
          stillImageUrl: _image(e.stillImageUrl),
        ),
    ];
    await _remember();
    return repository.decodeDetail(
      dto.copyWith(
        id: id,
        episodes: episodes,
        coverImageUrl: _image(dto.coverImageUrl),
        bannerImageUrl: _image(dto.bannerImageUrl),
        logoImageUrl: _image(dto.logoImageUrl),
      ),
      bannerUhd: data['banner_uhd'] as bool?,
    );
  }

  /// Le titre est un terme de recherche, pas une preuve d'identité.
  Future<String?> matchEpisode(
    String title,
    EpisodeReference ref, {
    Future<void>? untilCancelled,
  }) async {
    final token = CancelToken();
    untilCancelled?.then((_) => token.cancel('Recherche annulée'));
    final key = 'tmdb:${ref.type}:${ref.tmdb}:s${ref.season}:e${ref.episode}';
    final verified = await alias(key);
    if (verified != null && verified.startsWith(prefix)) return verified;
    final hits = await search(title, cancelToken: token);
    final matches = hits.where(
      (h) => h.isCatalogued && h.tmdbId == ref.tmdb && h.mediaType == ref.type,
    );
    if (matches.length != 1) return null;
    final anime = await detail(matches.single.animeId!, cancelToken: token);
    if (anime.tmdbId != ref.tmdb || anime.mediaType != ref.type) return null;
    final episodes = anime.episodes.where(
      (e) => e.seasonNumber == ref.season && e.episodeNumber == ref.episode,
    );
    return episodes.length == 1 ? _aliases[episodes.single.id] : null;
  }

  Future<EpisodeSources> sources(
    String id,
    Future<void>? untilCancelled,
  ) async {
    final result = await repository.getEpisodeSources(
      _raw(id),
      untilCancelled: untilCancelled,
    );
    final batch = result.valueOrNull;
    if (batch == null) throw result.errorOrNull!;
    if (_id(batch.episodeId) != id) {
      throw const FormatException('Épisode inattendu.');
    }
    EpisodeSource wrap(EpisodeSource e) => EpisodeSource(
      id: _id(e.id),
      infoHash: e.infoHash,
      magnetUri: e.magnetUri,
      resolution: e.resolution,
      videoCodec: e.videoCodec,
      audioCodec: e.audioCodec,
      languageKind: e.languageKind,
      sourcePlatform: e.sourcePlatform,
      sizeBytes: e.sizeBytes,
      seeders: e.seeders,
      leechers: e.leechers,
      audioLangs: e.audioLangs,
      subLangs: e.subLangs,
      flags: e.flags,
      releaseGroup: e.releaseGroup,
      isDefault: e.isDefault,
      swarmHealth: e.swarmHealth,
      supportsInlineLanguageSwitch: e.supportsInlineLanguageSwitch,
    );
    return EpisodeSources(
      episodeId: id,
      seasonNumber: batch.seasonNumber,
      episodeNumber: batch.episodeNumber,
      absoluteNumber: batch.absoluteNumber,
      defaultSource: batch.defaultSource == null
          ? null
          : wrap(batch.defaultSource!),
      sourcesByResolution: batch.sourcesByResolution.map(
        (k, v) => MapEntry(k, v.map(wrap).toList()),
      ),
      inlineAudioTracks: batch.inlineAudioTracks,
      languagesRequiringSwitch: batch.languagesRequiringSwitch,
      totalSources: batch.totalSources,
    );
  }

  Future<Result<EpisodeStream, AppFailure>> stream(
    String episode,
    String? release,
    int? file,
    double? position,
  ) async {
    final result = await repository.prepareStream(
      _raw(episode),
      releaseId: release == null ? null : _raw(release),
      fileIndex: file,
      position: position,
    );
    return result.map((s) {
      final url = Uri.parse(plugin.url!).resolve(s.url);
      if (!['http', 'https'].contains(url.scheme) ||
          url.host.isEmpty ||
          url.userInfo.isNotEmpty) {
        throw const FormatException('Flux invalide.');
      }
      return EpisodeStream(
        url: url.toString(),
        infoHash: s.infoHash,
        fileName: s.fileName,
        sizeBytes: s.sizeBytes,
      );
    });
  }
}
