import 'dart:async';

import 'package:dio/dio.dart';

import '../../core/result.dart';
import '../../domain/entities/anime.dart';
import '../../domain/entities/episode.dart';
import '../../domain/entities/simulcast_entry.dart';
import '../../domain/repositories/catalog_repository.dart';
import '../local/daos/catalog_cache_dao.dart';
import '../local/local_torrent_engine.dart';
import '../remote/api_client.dart';
import '../remote/dto/catalog_dto.dart';
import '../remote/failures.dart';
import '../remote/legacy_backdrop.dart';
import '../remote/media_url.dart';
import '../../features/player/skip_segments.dart';

class CatalogRepositoryImpl implements CatalogRepository {
  CatalogRepositoryImpl({required this._api, required this._cache});

  final ApiClient _api;
  Dio get _dio => _api.dio;
  final CatalogCacheDao _cache;
  final _cardRequests = <String, Future<Result<void, AppFailure>>>{};
  final _details = <String, Future<Result<Anime, AppFailure>>>{};
  int _revision = 0;
  final _editedAt = <String, int>{};

  @override
  Future<Result<void, AppFailure>> cacheMissingCards(List<String> ids) async {
    final pending = <Future<Result<void, AppFailure>>>{};
    final fresh = <String>[];
    for (final id in ids.toSet()) {
      final request = _cardRequests[id];
      if (request == null) {
        fresh.add(id);
      } else {
        pending.add(request);
      }
    }
    if (fresh.isNotEmpty) {
      final request = _fetchMissingCards(fresh).whenComplete(() {
        for (final id in fresh) {
          _cardRequests.remove(id);
        }
      });
      for (final id in fresh) {
        _cardRequests[id] = request;
      }
      pending.add(request);
    }
    for (final result in await Future.wait(pending)) {
      if (result.isErr) return result;
    }
    return const Result.ok(null);
  }

  Future<Result<void, AppFailure>> _fetchMissingCards(List<String> ids) async {
    final cached = await _cache.cachedCardIds(ids);
    final missing = ids.where((id) => !cached.contains(id)).toList();
    if (missing.isEmpty) return const Result.ok(null);
    try {
      final response = await _dio.get<List<dynamic>>(
        '/api/anime/cards',
        queryParameters: {'ids': missing},
        options: Options(listFormat: ListFormat.multi),
      );
      final cards = [
        for (final item in response.data!)
          _toCard(AnimeCardDto.fromJson(item as Map<String, dynamic>)),
      ];
      await _cache.transaction(() async {
        // Une fiche complète peut avoir été ouverte pendant la requête.
        final arrived = await _cache.cachedCardIds(missing);
        await _cache.upsertCards([
          for (final card in cards)
            if (!arrived.contains(card.id)) card,
        ]);
      });
      return const Result.ok(null);
    } on DioException catch (e) {
      return Result.err(_toFailure(e));
    }
  }

  @override
  Future<Result<Anime, AppFailure>> getAnime(
    String animeId,
  ) => _details.putIfAbsent(animeId, () {
    late final Future<Result<Anime, AppFailure>> request;
    request = _fetchAnime(animeId)
        .then((result) {
          // Une correction a pu lancer une relecture plus récente entre-temps.
          final anime = result.valueOrNull;
          if (anime != null && identical(_details[animeId], request)) {
            unawaited(_persist(_cache.upsertAnime(anime)));
          }
          return result;
        })
        .whenComplete(() {
          if (identical(_details[animeId], request)) _details.remove(animeId);
        });
    return request;
  });

  Future<Result<Anime, AppFailure>> _fetchAnime(String animeId) async {
    try {
      final response = await _dio.get<Map<String, dynamic>>(
        '/api/anime/$animeId',
        queryParameters: {'compact': true},
      );
      final data = response.data!;
      var dto = AnimeDetailDto.fromJson(data);
      var uhd = data['banner_uhd'] as bool?;
      if (uhd == null &&
          dto.bannerImageUrl?.contains('image.tmdb.org/') == true) {
        final best = await legacyBackdrop(_dio, animeId);
        if (best != null) {
          dto = dto.copyWith(bannerImageUrl: best.url);
          uhd = best.uhd;
        }
      }
      return Result.ok(decodeDetail(dto, bannerUhd: uhd));
    } on DioException catch (e) {
      return Result.err(_toFailure(e));
    }
  }

  // Le disque peut devenir indisponible, notamment si la session se ferme.
  // Les réponses déjà reçues restent utilisables sans attendre SQLite.
  Future<void> _persist(Future<void> write) async {
    try {
      await write;
    } on Exception {
      // L'index et les flux de lecture signalent leurs propres erreurs.
    } on StateError {
      // Base fermée lors du changement de compte.
    }
  }

  @override
  Future<Result<TasteSelection, AppFailure>> getTaste() async {
    try {
      final response = await _dio.get<Map<String, dynamic>>('/api/me/taste');
      return Result.ok(_toTaste(TasteSelectionDto.fromJson(response.data!)));
    } on DioException catch (e) {
      return Result.err(_toFailure(e));
    }
  }

  @override
  Future<Result<TasteSelection, AppFailure>> setTaste({
    required List<String> lovedIds,
    required List<String> dislikedIds,
  }) async {
    try {
      final response = await _dio.put<Map<String, dynamic>>(
        '/api/me/taste',
        data: {'loved': lovedIds, 'disliked': dislikedIds},
      );
      return Result.ok(_toTaste(TasteSelectionDto.fromJson(response.data!)));
    } on DioException catch (e) {
      return Result.err(_toFailure(e));
    }
  }

  TasteSelection _toTaste(TasteSelectionDto dto) => TasteSelection(
    loved: dto.loved.map(_toCard).toList(),
    disliked: dto.disliked.map(_toCard).toList(),
  );

  @override
  Future<Result<List<SimulcastEntry>, AppFailure>> getSimulcast() async {
    try {
      final response = await _dio.get<Map<String, dynamic>>(
        '/api/simulcast',
        queryParameters: {'compact': true},
      );
      final raw = response.data?['schedule'] as List<dynamic>? ?? const [];
      final entries = [
        for (final item in raw)
          _toSimulcast(
            SimulcastEntryDto.fromJson(item as Map<String, dynamic>),
          ),
      ].whereType<SimulcastEntry>().toList();
      // Le planning nourrit le cache : les affiches qu'il montre sont celles
      // qu'on rouvrira ensuite.
      unawaited(
        _persist(_cache.upsertCards([for (final e in entries) e.anime])),
      );
      return Result.ok(entries);
    } on DioException catch (e) {
      return Result.err(_toFailure(e));
    }
  }

  /// Une entrée sans heure n'a pas sa place dans un planning : mieux vaut
  /// l'omettre que de la ranger arbitrairement sous aujourd'hui.
  SimulcastEntry? _toSimulcast(SimulcastEntryDto dto) {
    final airsAt = dto.airsAt;
    if (airsAt == null) return null;
    return SimulcastEntry(
      anime: _toCard(dto.anime),
      airsAt: airsAt.toLocal(),
      episodeNumber: dto.episodeNumber,
      timeIsEstimated: dto.timeIsEstimated,
    );
  }

  @override
  Future<Result<List<TasteSuggestion>, AppFailure>> searchTaste(
    String query,
  ) async {
    try {
      final response = await _dio.get<List<dynamic>>(
        '/api/me/taste/search',
        queryParameters: {'q': query},
      );
      return Result.ok([
        for (final raw in response.data ?? const [])
          _toSuggestion(
            TasteSuggestionDto.fromJson(raw as Map<String, dynamic>),
          ),
      ]);
    } on DioException catch (e) {
      return Result.err(_toFailure(e));
    }
  }

  @override
  Future<Result<AnimeCard, AppFailure>> pickTaste(int tmdbId) async {
    try {
      final response = await _dio.post<Map<String, dynamic>>(
        '/api/me/taste/pick',
        data: {'tmdb_id': tmdbId},
      );
      final card = _toCard(AnimeCardDto.fromJson(response.data!));
      // L'œuvre vient d'entrer au catalogue : la mettre en cache évite que
      // sa fiche s'ouvre sur un écran vide juste après la saisie.
      await _cache.upsertCards([card]);
      return Result.ok(card);
    } on DioException catch (e) {
      return Result.err(_toFailure(e));
    }
  }

  TasteSuggestion _toSuggestion(TasteSuggestionDto dto) => TasteSuggestion(
    tmdbId: dto.tmdbId,
    title: dto.title,
    year: dto.year,
    coverImageUrl: _abs(dto.coverImageUrl),
    animeId: dto.animeId,
  );

  @override
  Future<Result<EpisodeStream, AppFailure>> prepareStream(
    String episodeId, {
    String? releaseId,
    int? fileIndex,
    double? position,
  }) async {
    try {
      final response = await _dio.get<Map<String, dynamic>>(
        '/api/episodes/$episodeId/stream',
        options: Options(receiveTimeout: const Duration(seconds: 65)),
        queryParameters: {
          if (releaseId != null) 'release_id': releaseId,
          if (fileIndex != null) 'file_index': fileIndex,
          if (position != null) 'position': position,
        },
      );
      final dto = EpisodeStreamDto.fromJson(response.data!);
      return Result.ok(
        EpisodeStream(
          url: dto.url,
          infoHash: dto.infoHash,
          fileName: dto.fileName,
          sizeBytes: dto.sizeBytes,
        ),
      );
    } on DioException catch (e) {
      if ((e.response?.statusCode, e.response?.data) case (
        409,
        {'files': List()},
      )) {
        return Result.err(
          LocalTorrentEngine.selectionRequired(e.response?.data),
        );
      }
      return Result.err(_toFailure(e));
    }
  }

  @override
  Future<Result<EpisodeSources, AppFailure>> getEpisodeSources(
    String episodeId, {
    Future<void>? untilCancelled,
  }) async {
    try {
      final response = await _api.get<Map<String, dynamic>>(
        '/api/episodes/$episodeId/sources',
        untilCancelled: untilCancelled,
      );
      final dto = EpisodeSourcesResponseDto.fromJson(response.data!);
      return Result.ok(
        EpisodeSources(
          episodeId: dto.episodeId,
          seasonNumber: dto.seasonNumber,
          episodeNumber: dto.episodeNumber,
          absoluteNumber: dto.absoluteNumber,
          defaultSource: dto.defaultSource == null
              ? null
              : sourceEntity(dto.defaultSource!),
          sourcesByResolution: dto.sourcesByResolution.map(
            (key, value) => MapEntry(key, value.map(sourceEntity).toList()),
          ),
          inlineAudioTracks: dto.inlineAudioTracks,
          languagesRequiringSwitch: dto.languagesRequiringSwitch,
          totalSources: dto.totalSources,
        ),
      );
    } on DioException catch (e) {
      return Result.err(_toFailure(e));
    }
  }

  @override
  Future<Result<List<SearchHit>, AppFailure>> searchEverywhere(
    String query,
  ) async {
    final trimmed = query.trim();
    if (trimmed.length < 2) return const Result.ok(<SearchHit>[]);
    final revision = _revision;
    try {
      final response = await _dio.get<List<dynamic>>(
        '/api/search',
        queryParameters: {'q': trimmed, 'limit': 24},
      );
      final hits = [
        for (final raw in response.data ?? const [])
          _toHit(SearchHitDto.fromJson(raw as Map<String, dynamic>)),
      ]..removeWhere((hit) => (_editedAt[hit.animeId] ?? 0) > revision);
      // Seules les œuvres déjà cataloguées nourrissent le cache : les autres
      // n'ont pas d'identifiant, et en inventer un pour le cache créerait
      // une entrée que plus rien ne saurait retrouver.
      final cards = [
        for (final hit in hits)
          if (hit.isCatalogued) hit.toCard(),
      ];
      if (cards.isNotEmpty) {
        unawaited(
          _persist(
            _cache.transaction(
              () => _cache.upsertCards(cards, fromSearch: true),
            ),
          ),
        );
      }
      return Result.ok(hits);
    } on DioException catch (e) {
      return Result.err(_toFailure(e));
    }
  }

  SearchHit _toHit(SearchHitDto dto) => SearchHit(
    title: dto.title,
    animeId: dto.animeId,
    tmdbId: dto.tmdbId,
    mediaType: dto.mediaType,
    matchedTitle: dto.matchedTitle,
    titleRomaji: dto.titleRomaji,
    year: dto.year,
    coverImageUrl: _abs(dto.coverImageUrl),
    bannerImageUrl: _abs(dto.bannerImageUrl),
    logoImageUrl: _abs(dto.logoImageUrl),
    colorHex: dto.colorHex,
    kind: dto.kind,
    status: dto.status,
    averageScore: dto.averageScore,
  );

  @override
  Future<Result<AnimeCard, AppFailure>> importAnime(
    int tmdbId, {
    String mediaType = 'tv',
  }) async {
    try {
      final response = await _dio.post<Map<String, dynamic>>(
        '/api/anime/import',
        data: {'tmdb_id': tmdbId, 'media_type': mediaType},
      );
      final card = _toCard(
        AnimeCardDto.fromJson(response.data!),
        tmdbId: tmdbId,
        mediaType: mediaType,
      );
      // L'œuvre vient d'entrer au catalogue : la mettre en cache évite que
      // sa fiche s'ouvre sur un écran vide dans la seconde qui suit.
      await _cache.upsertCards([card]);
      return Result.ok(card);
    } on DioException catch (e) {
      return Result.err(_toFailure(e));
    }
  }

  @override
  Future<Result<List<AnimeCard>, AppFailure>> search(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const Result.ok(<AnimeCard>[]);
    final revision = _revision;
    try {
      final response = await _dio.get<List<dynamic>>(
        '/api/anime',
        queryParameters: {'q': trimmed, 'limit': 24},
      );
      final cards = [
        for (final raw in response.data ?? const [])
          _toCard(AnimeCardDto.fromJson(raw as Map<String, dynamic>)),
      ]..removeWhere((card) => (_editedAt[card.id] ?? 0) > revision);
      // Les résultats nourrissent le cache : rouvrir une fiche trouvée par
      // recherche ne repartira pas d'un écran vide.
      if (cards.isNotEmpty) {
        unawaited(
          _persist(_cache.transaction(() => _cache.upsertCards(cards))),
        );
      }
      return Result.ok(cards);
    } on DioException catch (e) {
      return Result.err(_toFailure(e));
    }
  }

  @override
  Future<Result<List<SkipSegment>, AppFailure>> getEpisodeSkips(
    String episodeId, {
    String? releaseId,
  }) async {
    try {
      final response = await _dio.get<Map<String, dynamic>>(
        '/api/episodes/$episodeId/skips',
      );
      final brut = (response.data?['segments'] as List<dynamic>?) ?? const [];
      return Result.ok([
        for (final e in brut.cast<Map<String, dynamic>>())
          SkipSegment(
            kind: e['kind'] as String,
            start: _secondes(e['start']),
            end: _secondes(e['end']),
          ),
      ]);
    } on DioException catch (e) {
      return Result.err(_toFailure(e));
    }
  }

  /// Les bornes arrivent en secondes décimales : une microseconde près
  /// suffit largement, et arrondir à la seconde ferait rater le raccord.
  static Duration _secondes(Object? v) =>
      Duration(microseconds: ((v as num?)?.toDouble() ?? 0) * 1e6 ~/ 1);

  @override
  Future<Result<AnimeArtworkSet, AppFailure>> getAnimeArtwork(
    String animeId,
  ) async {
    try {
      final response = await _dio.get<Map<String, dynamic>>(
        '/api/anime/$animeId/images',
      );
      return Result.ok(_toArtworkSet(AnimeImagesDto.fromJson(response.data!)));
    } on DioException catch (e) {
      return Result.err(_toFailure(e));
    }
  }

  @override
  Future<Result<AnimeOverride, AppFailure>> getAnimeOverride(
    String animeId,
  ) async {
    try {
      final response = await _dio.get<Map<String, dynamic>>(
        '/api/anime/$animeId/override',
      );
      final dto = AnimeOverrideDto.fromJson(response.data!);
      return Result.ok(
        AnimeOverride(
          animeId: dto.animeId,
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
          coverImageUrl: _abs(dto.coverImageUrl),
          bannerImageUrl: _abs(dto.bannerImageUrl),
          logoImageUrl: _abs(dto.logoImageUrl),
        ),
      );
    } on DioException catch (e) {
      return Result.err(_toFailure(e));
    }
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
  }) async {
    String jour(DateTime d) => d.toIso8601String().split('T').first;

    try {
      await _dio.patch<Map<String, dynamic>>(
        '/api/anime/$animeId/override',
        // Les champs absents ne sont pas envoyés : côté serveur, une clé
        // absente veut dire « ne pas y toucher », et une clé à null voudrait
        // dire « vider ». Les confondre effacerait ce qu'on ne corrige pas.
        data: {
          if (title != null) 'title': title,
          if (synopsis != null) 'synopsis': synopsis,
          if (tagline != null) 'tagline': tagline,
          if (kind != null) 'kind': kind,
          if (status != null) 'status': status,
          if (seasonYear != null) 'season_year': seasonYear,
          if (seasonName != null) 'season_name': seasonName,
          if (startDate != null) 'start_date': jour(startDate),
          if (endDate != null) 'end_date': jour(endDate),
          if (numberOfEpisodes != null) 'number_of_episodes': numberOfEpisodes,
          if (episodeRunTime != null) 'episode_run_time': episodeRunTime,
          if (averageScore != null) 'average_score': averageScore,
          if (studios != null) 'studios': studios,
          if (genres != null) 'genres': genres,
          if (colorHex != null) 'color_hex': colorHex,
          if (coverPath != null) 'cover_path': coverPath,
          if (bannerPath != null) 'banner_path': bannerPath,
          if (logoPath != null) 'logo_path': logoPath,
          if (reset.isNotEmpty) 'reset': reset,
        },
      );
      _markEdited(animeId);
      return const Result.ok(null);
    } on DioException catch (e) {
      return Result.err(_toFailure(e));
    }
  }

  @override
  Future<Result<void, AppFailure>> clearAnimeOverride(String animeId) async {
    try {
      await _dio.delete<Map<String, dynamic>>('/api/anime/$animeId/override');
      _markEdited(animeId);
      return const Result.ok(null);
    } on DioException catch (e) {
      return Result.err(_toFailure(e));
    }
  }

  @override
  Future<Result<EpisodeArtworkSet, AppFailure>> getEpisodeArtwork(
    String episodeId,
  ) async {
    try {
      final response = await _dio.get<Map<String, dynamic>>(
        '/api/episodes/$episodeId/images',
      );
      final dto = EpisodeImagesDto.fromJson(response.data!);
      return Result.ok(
        EpisodeArtworkSet(
          episodeId: dto.episodeId,
          images: dto.images.map(_toArtwork).toList(),
          stillImageUrl: _abs(dto.stillImageUrl),
          defaultStillImageUrl: _abs(dto.defaultStillImageUrl),
        ),
      );
    } on DioException catch (e) {
      return Result.err(_toFailure(e));
    }
  }

  @override
  Future<Result<EpisodeOverride, AppFailure>> getEpisodeOverride(
    String episodeId,
  ) async {
    try {
      final response = await _dio.get<Map<String, dynamic>>(
        '/api/episodes/$episodeId/override',
      );
      final dto = EpisodeOverrideDto.fromJson(response.data!);
      return Result.ok(
        EpisodeOverride(
          episodeId: dto.episodeId,
          title: dto.title,
          synopsis: dto.synopsis,
          airDate: dto.airDate,
          durationMinutes: dto.durationMinutes,
          stillImageUrl: _abs(dto.stillImageUrl),
        ),
      );
    } on DioException catch (e) {
      return Result.err(_toFailure(e));
    }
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
  }) async {
    try {
      await _dio.patch<Map<String, dynamic>>(
        '/api/episodes/$episodeId/override',
        // Clés absentes plutôt que nulles, comme pour une œuvre : une clé à
        // null voudrait dire « vider » et effacerait ce qu'on ne corrige pas.
        data: {
          if (title != null) 'title': title,
          if (synopsis != null) 'synopsis': synopsis,
          if (airDate != null)
            'air_date': airDate.toIso8601String().split('T').first,
          if (durationMinutes != null) 'duration_minutes': durationMinutes,
          if (stillPath != null) 'still_path': stillPath,
          if (reset.isNotEmpty) 'reset': reset,
        },
      );
      _markEdited(animeId);
      return const Result.ok(null);
    } on DioException catch (e) {
      return Result.err(_toFailure(e));
    }
  }

  @override
  Future<Result<void, AppFailure>> clearEpisodeOverride(
    String episodeId, {
    required String animeId,
  }) async {
    try {
      await _dio.delete<Map<String, dynamic>>(
        '/api/episodes/$episodeId/override',
      );
      _markEdited(animeId);
      return const Result.ok(null);
    } on DioException catch (e) {
      return Result.err(_toFailure(e));
    }
  }

  @override
  Future<Result<int, AppFailure>> setAnimeWatched(
    String animeId, {
    required bool watched,
    int? seasonNumber,
  }) async {
    try {
      final response = await _dio.post<Map<String, dynamic>>(
        '/api/anime/$animeId/watched',
        data: {
          'watched': watched,
          if (seasonNumber != null) 'season_number': seasonNumber,
        },
      );
      return Result.ok(
        AnimeWatchedDto.fromJson(response.data!).episodesChanged,
      );
    } on DioException catch (e) {
      return Result.err(_toFailure(e));
    }
  }

  // Le contrôleur de session relit ensuite la fiche une seule fois. Ni une
  // recherche ni un GET lancés avant la correction ne doivent l'écraser.
  void _markEdited(String animeId) {
    _editedAt[animeId] = ++_revision;
    _details.remove(animeId);
  }

  AnimeArtworkSet _toArtworkSet(AnimeImagesDto dto) => AnimeArtworkSet(
    animeId: dto.animeId,
    images: dto.images.map(_toArtwork).toList(),
    coverImageUrl: _abs(dto.coverImageUrl),
    bannerImageUrl: _abs(dto.bannerImageUrl),
    logoImageUrl: _abs(dto.logoImageUrl),
    defaultCoverImageUrl: dto.defaultCoverImageUrl,
    defaultBannerImageUrl: dto.defaultBannerImageUrl,
    defaultLogoImageUrl: dto.defaultLogoImageUrl,
  );

  AnimeArtwork _toArtwork(AnimeImageDto i) => AnimeArtwork(
    kind: i.kind,
    path: i.path,
    thumbUrl: i.thumbUrl,
    fullUrl: i.fullUrl,
    lang: i.lang,
    width: i.width,
    height: i.height,
    voteAverage: i.voteAverage,
    voteCount: i.voteCount,
    selected: i.selected,
  );

  /// Les illustrations rapatriées sur le NAS arrivent en chemin relatif :
  /// le serveur ignore le nom de domaine par lequel on l'atteint. C'est ici
  /// qu'on le recompose, une fois, plutôt qu'à chaque endroit qui affiche.
  String? _abs(String? url) => absoluteMediaUrl(url, _dio.options.baseUrl);

  AnimeCard _toCard(AnimeCardDto dto, {int? tmdbId, String? mediaType}) =>
      AnimeCard(
        id: dto.id,
        tmdbId: tmdbId,
        mediaType: mediaType,
        canonicalTitle: dto.canonicalTitle,
        titleRomaji: dto.titleRomaji,
        titleFr: dto.titleFr,
        coverImageUrl: _abs(dto.coverImageUrl),
        bannerImageUrl: _abs(dto.bannerImageUrl),
        logoImageUrl: _abs(dto.logoImageUrl),
        colorHex: dto.colorHex,
        kind: dto.kind,
        status: dto.status,
        seasonYear: dto.seasonYear,
        averageScore: dto.averageScore,
      );

  Anime decodeDetail(AnimeDetailDto dto, {bool? bannerUhd}) => Anime(
    id: dto.id,
    bannerUhd: bannerUhd,
    canonicalTitle: dto.canonicalTitle,
    titleRomaji: dto.titleRomaji,
    titleEnglish: dto.titleEnglish,
    titleNative: dto.titleNative,
    titleFr: dto.titleFr,
    synopsis: dto.synopsis,
    coverImageUrl: _abs(dto.coverImageUrl),
    bannerImageUrl: _abs(dto.bannerImageUrl),
    logoImageUrl: _abs(dto.logoImageUrl),
    colorHex: dto.colorHex,
    kind: dto.kind,
    status: dto.status,
    seasonYear: dto.seasonYear,
    seasonName: dto.seasonName,
    averageScore: dto.averageScore,
    externalPopularity: dto.externalPopularity,
    voteCount: dto.voteCount,
    tagline: dto.tagline,
    homepage: dto.homepage,
    inProduction: dto.inProduction,
    originalLanguage: dto.originalLanguage,
    originCountry: dto.originCountry,
    languages: dto.languages,
    numberOfEpisodes: dto.numberOfEpisodes,
    numberOfSeasons: dto.numberOfSeasons,
    episodeRunTime: dto.episodeRunTime,
    tmdbType: dto.tmdbType,
    mediaType: dto.mediaType,
    lastAirDate: dto.lastAirDate,
    nextAiringAt: dto.nextAiringAt,
    networks: dto.networks,
    createdBy: dto.createdBy,
    tmdbId: dto.tmdbId,
    studios: dto.studios,
    genres: dto.genres.map((g) => g.nameFr).toList(),
    seasons: dto.seasons
        .map(
          (s) => AnimeSeasonInfo(
            seasonNumber: s.seasonNumber,
            title: s.title,
            episodeCount: s.episodeCount,
          ),
        )
        .toList(),
    episodes: dto.episodes
        .map(
          (e) => Episode(
            id: e.id,
            seasonNumber: e.seasonNumber,
            episodeNumber: e.episodeNumber,
            title: e.title,
            titleFr: e.titleFr,
            // Relatives dès qu'une vignette a été choisie à la main : elle
            // est alors servie par le NAS, comme les affiches retenues.
            thumbnailUrl: _abs(e.thumbnailUrl),
            durationSeconds: e.durationSeconds,
            sourceCount: e.sourceCount,
            progressSeconds: e.progressSeconds,
            isCompleted: e.isCompleted,
            airDate: e.airDate,
            synopsis: e.synopsis,
            overview: e.overview,
            overviewFr: e.overviewFr,
            stillImageUrl: _abs(e.stillImageUrl),
            tmdbVoteAverage: e.tmdbVoteAverage,
            tmdbVoteCount: e.tmdbVoteCount,
          ),
        )
        .toList(),
  );

  static EpisodeSource sourceEntity(SourceDto dto) => EpisodeSource(
    id: dto.id,
    infoHash: dto.infoHash,
    magnetUri: dto.magnetUri,
    resolution: dto.resolution,
    videoCodec: dto.videoCodec,
    audioCodec: dto.audioCodec,
    languageKind: dto.languageKind,
    audioLangs: dto.audioLangs,
    subLangs: dto.subLangs,
    sourcePlatform: dto.sourcePlatform,
    sizeBytes: dto.sizeBytes,
    seeders: dto.seeders,
    leechers: dto.leechers,
    flags: dto.flags,
    releaseGroup: dto.releaseGroup,
    isDefault: dto.isDefault,
    swarmHealth: dto.swarmHealth,
    supportsInlineLanguageSwitch: dto.supportsInlineLanguageSwitch,
  );

  AppFailure _toFailure(DioException e) {
    return failureFromDio(e);
  }
}
