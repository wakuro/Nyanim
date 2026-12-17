import 'dart:convert';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:html/dom.dart' show Document, Element;
import 'package:html/parser.dart' as html;
import 'package:pool/pool.dart';

import '../../core/platform/viewport.dart';
import '../../domain/entities/anime.dart';
import '../../domain/entities/episode.dart';
import '../../domain/entities/simulcast_entry.dart';
import '../../domain/repositories/catalog_repository.dart';
import '../../domain/series.dart';

part 'artwork.dart';
part 'artwork_choices.dart';
part 'logo_quality.dart';
part 'season_index.dart';
part 'tmdb_identity.dart';

typedef _Json = Map<String, dynamic>;
typedef _HomeResult = ({List<HomeSection> sections, bool complete});
typedef _CategoryResult = ({List<AnimeCard> items, bool hasNext});
typedef EpisodeReference = ({int tmdb, String type, int season, int episode});

/// Le Dio de contenu est fourni sans session ni jeton de compte.
class MetadataClient {
  MetadataClient(this._dio, {ui.PlatformDispatcher? dispatcher})
    : _dispatcher = dispatcher ?? ui.PlatformDispatcher.instance;

  final Dio _dio;
  final ui.PlatformDispatcher _dispatcher;
  final _mappings = _Recent<String, _Json>(16);
  // Seules les réponses publiques sont partagées. Les listes restent propres
  // à chaque appelant pour le filtrage par profil et par source.
  final _schedules = _Recent<(int, int), List<SimulcastEntry>>(
    1,
    ttl: const Duration(minutes: 2),
  );
  final _homes = _Recent<(int, int, int), _HomeResult>(
    1,
    ttl: const Duration(seconds: 45),
    cacheable: (r) => r.complete,
  );
  final _categories = _Recent<(String, int), _CategoryResult>(
    24,
    ttl: const Duration(minutes: 2),
  );
  final _searches = _Recent<String, List<AnimeCard>>(
    32,
    ttl: const Duration(minutes: 2),
  );
  // Une réouverture doit pouvoir actualiser la dernière diffusion.
  final _details = _Recent<String, Anime>(0);
  final _links = <String, List<AnimeCard>>{};
  final _siblings = _Recent<String, List<AnimeCard>>(
    32,
    ttl: const Duration(hours: 1),
  );
  Future<List<AnimeCard>> seriesMembers(List<String> ids) =>
      _siblings.read(ids.join(','), () async {
        final numbers = ids
            .map((id) => int.parse(id.substring('anilist:'.length)))
            .toList();
        final data = await _query(
          r'''
      query Seasons($ids: [Int]!) {
        Page(perPage: 50) {
          media(id_in: $ids, type: ANIME, isAdult: false, format_in: [TV, TV_SHORT, ONA]) {
            ...Card
            relations { edges { relationType node { ...Card } } }
          }
        }
      }
    ''',
          {'ids': numbers},
        );
        final cards = <String, AnimeCard>{};
        for (final row in _rows(data['Page'], 'media')) {
          final card = _card(row);
          if (card == null ||
              !ids.contains(card.id) ||
              !_seasonFormat(row['format'])) {
            continue;
          }
          cards[card.id] = card;
          // Les suites récentes n'ont pas toujours de numéro TVDB. Conserver
          // le lien officiel sans leur attribuer un numéro arbitraire.
          for (final other in _relations(row, card)) {
            cards.putIfAbsent(other.id, () => other);
          }
        }
        return cards.values.toList();
      });
  List<AnimeCard> related(String id) => _links[id] ?? const [];

  // Les bornes ne servent qu'au découpage de la grille. Les identifiants
  // de suivi et les coordonnées utilisées pour la lecture restent distincts.
  Future<Map<int, int>> seasonStarts(String id, int count) async {
    final key = RegExp(r'^anilist:([1-9]\d*)$').firstMatch(id);
    if (key == null) return {};
    final body = await _mapping(key[1]!);
    final map = body['mappings'];
    final rows = body['episodes'];
    if (map['type'] != 'TV' ||
        _positive(map['thetvdb_id']) == null ||
        rows is! _Json) {
      return {};
    }
    final starts = <int, int>{};
    for (var n = 1; n <= count; n++) {
      final row = rows['$n'];
      if (row is! _Json ||
          row['tvdbShowId'] != map['thetvdb_id'] ||
          row['episodeNumber'] != 1 ||
          row['absoluteEpisodeNumber'] != n) {
        continue;
      }
      final season = _positive(row['seasonNumber']);
      if (season == null || season != starts.length + 1) return {};
      starts[season] = n;
    }
    return starts[1] == 1 && starts.length > 1 ? starts : {};
  }

  final _seasons = _Recent<(int, int), Map<int, EpisodeText>>(8);
  final _artwork = _Recent<String, PublicArtwork>(
    64,
    cacheable: (art) => art.verified,
  );
  final _pages = Pool(3);
  final _galleries = _Recent<(String, int?, String?), _Gallery>(48);

  /// Galerie du sélecteur local. Aucune préférence de profil dans le cache.
  Future<List<AnimeArtwork>> artworkChoices(
    String id, {
    bool? movie,
    String? episodeId,
  }) async {
    try {
      return await _choices(id, movie, episodeId);
    } on Exception {
      return const [];
    } on TypeError {
      return const [];
    }
  }

  final _identities = _Recent<String, _Identity>(192);
  final _matches = _Recent<(int, String), _Match?>(
    128,
    cacheable: (m) => m != null,
  );
  final _identityPool = Pool(4);
  DateTime? _mappingRetryAt;
  late final _index = _SeasonIndex(_dio);

  Future<_Json> _mapping(String number) => _mappings.read(number, () async {
    if (_mappingRetryAt?.isAfter(DateTime.now()) == true) {
      throw const FormatException('Correspondances temporairement limitées');
    }
    final Response<Object?> response;
    try {
      response = await _dio.get<Object?>(
        'https://api.ani.zip/mappings',
        queryParameters: {'anilist_id': number},
      );
    } on DioException catch (error) {
      if (error.response?.statusCode == 429) {
        final value = error.response?.headers.value('retry-after');
        final seconds = int.tryParse(value ?? '') ?? 60;
        _mappingRetryAt = DateTime.now().add(
          Duration(seconds: seconds.clamp(1, 3600)),
        );
      }
      rethrow;
    }
    final body = response.data;
    if (body is! _Json ||
        body['mappings'] is! _Json ||
        body['mappings']['anilist_id'].toString() != number) {
      throw const FormatException('Correspondance ani.zip invalide');
    }
    return body;
  });

  /// La numérotation AniList est propre à chaque fiche, y compris les suites.
  /// Ne pas demander arbitrairement S01E01 à une autre source.
  Future<BroadcastNumbering?> numbering(String id) async {
    final match = RegExp(r'^anilist:([1-9]\d*):s1:e([1-9]\d*)$').firstMatch(id);
    if (match == null) return null;
    final body = await _mapping(match[1]!);
    final map = body['mappings'];
    final row = body['episodes']?[match[2]];
    if (map['type'] != 'TV' ||
        row is! _Json ||
        _positive(row['tvdbShowId']) == null ||
        row['tvdbShowId'] != map['thetvdb_id']) {
      return null;
    }
    final season = _positive(row['seasonNumber']);
    final episode = _positive(row['episodeNumber']);
    final absolute = _positive(row['absoluteEpisodeNumber']);
    if (season == null || episode == null) return null;
    return (
      season: season,
      episode: episode,
      absolute: absolute != null && absolute >= episode ? absolute : null,
    );
  }

  Future<EpisodeReference?> reference(String id) async {
    final match = RegExp(r'^anilist:([1-9]\d*):s1:e([1-9]\d*)$').firstMatch(id);
    if (match == null) return null;
    final _Json body;
    try {
      body = await _mapping(match[1]!);
    } on FormatException {
      return null;
    }
    final type = body['mappings']['type'];
    final n = int.parse(match[2]!);
    if (type == 'MOVIE' && n == 1) {
      final film = await _resolve(int.parse(match[1]!), 'movie', body);
      if (film != null) {
        return (tmdb: film.number, type: 'movie', season: 1, episode: 1);
      }
    }
    if (type != 'TV') return null;
    final row = body['episodes']?[match[2]];
    if (row is! _Json || !_sameShow(row, body['mappings'])) return null;
    final show = await _resolve(int.parse(match[1]!), 'tv', body);
    return show?.episode(n, row);
  }

  Future<bool> isAnimation(String id) async {
    final key = RegExp(r'^tmdb:(movie|tv):([1-9]\d*)$').firstMatch(id);
    if (key == null) return false;
    return await _identity(key[1]!, int.parse(key[2]!)) != null;
  }

  Future<String> _page(
    String path, {
    String? imageLanguage,
    String? query,
  }) async {
    Future<Response<String>> request(String target) => _dio.get<String>(
      'https://www.themoviedb.org$target',
      queryParameters: {
        'language': 'fr-FR',
        'image_language': ?imageLanguage,
        'query': ?query,
      },
      options: Options(
        responseType: ResponseType.plain,
        followRedirects: false,
        validateStatus: (code) => code == 200 || _redirects.contains(code),
      ),
    );
    var response = await request(path);
    if (_redirects.contains(response.statusCode)) {
      final location = response.headers.value('location');
      final target = location == null
          ? null
          : response.requestOptions.uri.resolve(location);
      if (query != null || !_samePage(target, path)) {
        throw const FormatException('Redirection TMDB inattendue');
      }
      response = await request(target!.path);
      if (response.statusCode != 200) {
        throw const FormatException('Redirection TMDB répétée');
      }
    }
    final text = response.data;
    if (text == null || text.length > 4000000) {
      throw const FormatException('Page TMDB invalide');
    }
    return text;
  }

  Future<PublicArtwork?> artwork(String id, {required bool movie}) async {
    final type = movie ? 'movie' : 'tv';
    final key = RegExp(r'^(anilist|tmdb:movie|tmdb:tv):([1-9]\d*)$')
        .firstMatch(id);
    if (key == null) return null;
    // Le cache est partagé entre fenêtres : couvrir la plus grande affiche
    // physique (galerie sur téléphone, fiche ailleurs), avec un minimum HD.
    final width = _dispatcher.views.fold(600, (target, view) {
      final density = view.devicePixelRatio;
      final size = view.physicalSize / density;
      final points = !size.isEmpty && isPhoneSize(size)
          ? galleryPosterWidth
          : 300.0;
      return math.max(target, (points * density).ceil().clamp(600, 1600));
    });
    try {
      return await _artwork.read(
        '$id:$type:$width',
        () => _pages.withResource(() async {
          _Json? body;
          _SeasonLink? link;
          var grouped = false;
          var number = int.parse(key[2]!);
          if (key[1] == 'anilist') {
            try {
              body = await _mapping(key[2]!);
            } on DioException {
              // Une indisponibilité d’ani.zip ne bloque pas une fiche indexée.
            }
            final map = body?['mappings'] as _Json?;
            if (map != null &&
                !(movie ? map['type'] == 'MOVIE' : _seriesType(map['type']))) {
              throw const FormatException('Type inattendu');
            }
            final result = await _resolve(number, type, body);
            link = result?.link;
            grouped = result?.grouped != null || (link?.offset ?? 0) > 0;
            number = result?.number ?? 0;
          } else if (key[1] != 'tmdb:$type' || !await isAnimation(id)) {
            throw const FormatException('Type inattendu');
          }
          return _collectArtwork(
            body,
            type,
            number,
            link,
            width,
            grouped: grouped,
          );
        }),
      );
    } on Exception {
      return null;
    }
  }

  Future<Map<int, EpisodeClip>> clips(
    String id, {
    bool resolveSeason = true,
    bool displayFallback = false,
  }) async {
    final key = RegExp(r'^anilist:([1-9]\d*)$').firstMatch(id);
    if (key == null) return const {};
    final idNumber = int.parse(key[1]!);
    final _Json data;
    try {
      data = await _mapping(key[1]!);
    } on DioException {
      return displayFallback ? _indexedClips(idNumber, null) : const {};
    } on FormatException {
      if (_mappingRetryAt?.isAfter(DateTime.now()) != true) rethrow;
      return displayFallback ? _indexedClips(idNumber, null) : const {};
    }
    final mapping = data['mappings'] as _Json;
    final rows = data['episodes'];
    if (!_seriesType(mapping['type'])) return const {};
    if (rows == null || rows is _Json && rows.isEmpty) {
      return displayFallback ? _indexedClips(idNumber, mapping) : const {};
    }
    if (rows is! _Json) return const {};
    final show = resolveSeason ? await _resolve(idNumber, 'tv', data) : null;
    final result = <int, EpisodeClip>{};
    for (final entry in rows.entries) {
      final n = int.tryParse(entry.key);
      final row = entry.value;
      if (n == null || n <= 0 || row is! _Json) continue;
      if (!_sameShow(row, mapping)) continue;
      final titles = row['title'];
      result[n] = (
        title: titles is _Json
            ? _text(titles['fr'])?.replaceAll('`', "'")
            : null,
        image: _tvdb(row['image']),
        reference: show?.episode(n, row),
      );
    }
    return result;
  }

  // Une ONA récente peut n'avoir encore aucune ligne TVDB. Pour la fiche
  // seulement, utiliser le découpage explicite de l'index, confirmé par IMDb.
  Future<Map<int, EpisodeClip>> _indexedClips(int id, _Json? mapping) async {
    final link = await _index.find(id, 'tv', mapping);
    final number = link?.season;
    final mal = _positive(mapping?['mal_id']);
    final imdb = _text(mapping?['imdb_id']);
    final tmdb = mapping?['themoviedb_id'];
    if (link == null ||
        !link.series ||
        number == null ||
        link.imdb == null ||
        link.offset < 0 ||
        (mal != null && link.mal != null && mal != link.mal) ||
        (imdb != null && imdb != link.imdb) ||
        (tmdb != null && '$tmdb' != '${link.tmdb}')) {
      return const {};
    }
    final identity = await _identity('tv', link.tmdb);
    if (identity?.imdb != link.imdb) return const {};
    final texts = await season(link.tmdb, number);
    return {
      for (final entry in texts.entries)
        if (entry.key > link.offset)
          entry.key - link.offset: (
            title: entry.value.title,
            image: entry.value.image,
            reference: (
              tmdb: link.tmdb,
              type: 'tv',
              season: number,
              episode: entry.key,
            ),
          ),
    };
  }

  final _seasonPages = Pool(2);
  Future<Map<int, EpisodeText>> season(int tmdb, int season) => _seasons.read(
    (tmdb, season),
    () => _seasonPages.withResource(() async {
      if (!await isAnimation('tmdb:tv:$tmdb')) {
        throw const FormatException('Série animée non vérifiée');
      }
      final path = '/tv/$tmdb/season/$season';
      final source = await _page(path);
      return _parseSeason(source, path);
    }),
  );

  Future<_Json> _query(String query, _Json variables) async {
    final response = await _dio.post<Object?>(
      'https://graphql.anilist.co',
      data: {'query': '$query\n$_cardFragment', 'variables': variables},
    );
    final body = response.data;
    if (body is! _Json || body['errors'] != null || body['data'] is! _Json) {
      throw const FormatException('Réponse AniList invalide');
    }
    return body['data'] as _Json;
  }

  Future<({List<AnimeCard> items, bool hasNext})> categoryPage(
    String key,
    int page,
  ) async {
    if (page < 1) throw ArgumentError.value(page);
    final now = DateTime.now();
    final filter = switch (key) {
      'top_month' => 'format_not: MUSIC, sort: TRENDING_DESC',
      'current_season' =>
        'seasonYear: ${now.year}, season: ${_quarter(now)}, format_in: [TV, TV_SHORT, ONA], sort: POPULARITY_DESC',
      'movies' => 'format: MOVIE, status: FINISHED, sort: POPULARITY_DESC',
      _ => throw ArgumentError.value(key),
    };
    final cached = await _categories.read((filter, page), () async {
      final data = await _query(_category.replaceFirst('FILTER', filter), {
        'page': page,
        'size': key == 'top_month' ? 10 : 20,
      });
      final result = data['Page'];
      final rows = _rows(result, 'media');
      return (
        items: _cards(rows),
        hasNext: rows.isNotEmpty && result['pageInfo']?['hasNextPage'] == true,
      );
    });
    return (items: cached.items.toList(), hasNext: cached.hasNext);
  }

  String _quarter(DateTime now) =>
      const ['WINTER', 'SPRING', 'SUMMER', 'FALL'][(now.month - 1) ~/ 3];

  Future<List<HomeSection>> home() async {
    final now = DateTime.now();
    final result = await _homes.read((
      now.year,
      now.month,
      now.day,
    ), () => _loadHome(now));
    return [
      for (final section in result.sections)
        HomeSection(
          key: section.key,
          title: section.title,
          items: section.items.toList(),
          episodeNumbers: Map.of(section.episodeNumbers),
          airedAt: Map.of(section.airedAt),
        ),
    ];
  }

  Future<_HomeResult> _loadHome(DateTime now) async {
    final season = _quarter(now);
    final since = _seconds(now.subtract(const Duration(days: 7)));
    final data = await _query(_home, {
      'year': now.year,
      'season': season,
      'since': since,
      'now': _seconds(now),
    });
    // Ne pas limiter les séries suivies aux vingt premières affiches du rail.
    final latest = <String, ({AnimeCard card, int episode, int at})>{};
    final calendar = data['latest_episodes'];
    final entries = _rows(calendar, 'airingSchedules');
    var complete = true;
    if (calendar['pageInfo']?['hasNextPage'] == true) {
      try {
        await for (final more in _airingPages(
          _airings,
          'latest_episodes',
          {'since': since, 'now': _seconds(now)},
          start: 2,
          end: 10,
        )) {
          entries.addAll(more);
        }
      } on Exception {
        // Afficher les données reçues et permettre un nouvel essai immédiat.
        complete = false;
      }
    }
    for (final row in entries) {
      final media = row['media'];
      final episode = _positive(row['episode']);
      final at = _positive(row['airingAt']);
      if (media is! _Json ||
          episode == null ||
          at == null ||
          at <= since ||
          at > _seconds(now) ||
          !const {'TV', 'TV_SHORT', 'ONA'}.contains(media['format'])) {
        continue;
      }
      final card = _card(media);
      if (card == null ||
          (card.episodeCount != null && episode > card.episodeCount!)) {
        continue;
      }
      // Une série longue reste éligible. Un final récent reste visible même
      // après le passage au statut FINISHED, mais pas une ancienne rediffusion.
      final thisSeason =
          media['seasonYear'] == now.year && media['season'] == season;
      final end = media['endDate'];
      final ended = switch (end) {
        {'year': final int y, 'month': final int m, 'day': final int d} =>
          DateTime.utc(y, m, d),
        _ => null,
      };
      final recentFinal = ended == null
          ? thisSeason
          : ended.difference(_time(at)!.toUtc()).inHours.abs() <= 36;
      if (card.status != 'releasing' &&
          !(recentFinal &&
              card.status == 'finished' &&
              (card.episodeCount == null || episode == card.episodeCount))) {
        continue;
      }
      final next = _positive(media['nextAiringEpisode']?['episode']);
      if (next != null && episode != next - 1) continue;
      final previous = latest[card.id];
      if (previous == null ||
          episode > previous.episode ||
          (episode == previous.episode && at > previous.at)) {
        latest[card.id] = (card: card, episode: episode, at: at);
      }
    }
    final aired = latest.values.toList()..sort((a, b) => b.at.compareTo(a.at));
    final sections = [
      HomeSection(
        key: 'top_month',
        title: 'Top 10 des tendances',
        items: _cards(_rows(data['top_month'], 'media')),
      ),
      HomeSection(
        key: 'latest_episodes',
        title: 'Derniers épisodes sortis',
        items: [for (final item in aired) item.card],
        episodeNumbers: {for (final item in aired) item.card.id: item.episode},
        airedAt: {
          for (final item in aired) item.card.id: _time(item.at)!.toUtc(),
        },
      ),
      HomeSection(
        key: 'current_season',
        title: 'Animés de la saison',
        items: _cards(_rows(data['current_season'], 'media')),
      ),
      HomeSection(
        key: 'movies',
        title: 'Films populaires',
        items: _cards(_rows(data['movies'], 'media')),
      ),
    ].where((s) => s.items.isNotEmpty).toList();
    return (sections: sections, complete: complete);
  }

  Future<List<AnimeCard>> search(String query) async {
    final search = query.trim();
    if (search.isEmpty) return const [];
    final cards = await _searches.read(search, () async {
      final data = await _query(_search, {'search': search});
      final rows = _rows(data['Page'], 'media');
      final groups = _searchGroups(rows);
      return _cards(rows, groups: groups);
    });
    return cards.toList();
  }

  Future<Anime> detail(String id) => _details.read(id, () => _loadDetail(id));

  Future<Anime> _loadDetail(String id) async {
    final key = RegExp(r'^(anilist|tmdb:movie|tmdb:tv):([1-9]\d*)$')
        .firstMatch(id);
    final number = int.tryParse(key?.group(2) ?? '');
    if (number == null || number > 0x7fffffff) {
      throw const FormatException('Identifiant de fiche invalide');
    }
    final legacy = key!.group(1) != 'anilist';
    final movie = key.group(1) == 'tmdb:movie';
    var anilistId = number;
    String? titleFr;
    _Json? coordinates;
    if (legacy) {
      // Les espaces TV et cinéma de TMDB se recouvrent. On conserve la clé
      // de suivi et on refuse toute association fondée sur le seul titre.
      final response = await _dio.get<Object?>(
        'https://api.ani.zip/mappings',
        queryParameters: {'themoviedb_id': number},
      );
      final body = response.data;
      if (body is! _Json) {
        throw const FormatException('Réponse ani.zip invalide');
      }
      final mapping = body['mappings'];
      if (mapping is! _Json ||
          mapping['themoviedb_id'].toString() != '$number' ||
          mapping['type'] != (movie ? 'MOVIE' : 'TV') ||
          _positive(mapping['anilist_id']) == null) {
        throw const FormatException('Correspondance TMDB indisponible');
      }
      anilistId = mapping['anilist_id'] as int;
      final type = movie ? 'movie' : 'tv';
      final identity = await _identity(type, number);
      if (identity == null || !identity.matches(body, movie: movie)) {
        throw const FormatException('Fiche TMDB incompatible');
      }
      titleFr = _text(body['titles']?['fr']);
      if (!movie) coordinates = body['episodes'] as _Json? ?? const {};
    }
    final data = await _query(_detail, {
      'id': anilistId,
      'now': _seconds(DateTime.now()),
    });
    final media = data['Media'];
    final card = media is _Json ? _card(media) : null;
    if (card == null ||
        media['id'] != anilistId ||
        (legacy && card.isMovie != movie)) {
      throw const FormatException('Fiche AniList introuvable');
    }
    final recent = data['Page'] == null
        ? const <_Json>[]
        : _rows(data['Page'], 'airingSchedules');
    final next = media['nextAiringEpisode'] as _Json?;
    final episodes = _episodes(
      id,
      card,
      media,
      recent,
      _positive(next?['episode']),
      coordinates,
    );
    final seasons = <int, int>{};
    for (final e in episodes) {
      seasons.update(e.seasonNumber, (n) => n + 1, ifAbsent: () => 1);
    }
    final count =
        card.episodeCount ??
        (card.status == 'finished' && episodes.isNotEmpty
            ? episodes.length
            : null);
    _links.remove(id);
    _links[id] = _relations(media, card).take(8).toList();
    if (_links.length > 32) _links.remove(_links.keys.first);
    return Anime(
      id: id,
      tmdbId: legacy ? number : null,
      canonicalTitle: titleFr ?? card.canonicalTitle,
      titleFr: titleFr,
      titleRomaji: card.titleRomaji,
      titleEnglish: card.titleEnglish,
      titleNative: card.titleNative,
      kind: card.kind,
      mediaType: card.mediaType,
      status: card.status,
      synopsis: card.synopsis,
      genres: card.genres,
      coverImageUrl: card.coverImageUrl,
      bannerImageUrl: card.bannerImageUrl,
      colorHex: card.colorHex,
      averageScore: card.averageScore,
      seasonYear: card.seasonYear,
      seasonName: _text(media['season'])?.toLowerCase(),
      externalPopularity: _positive(media['popularity']),
      createdBy: {
        for (final edge in media['staff']?['edges'] ?? const [])
          if (edge?['role'] == 'Director')
            if (_text(edge?['node']?['name']?['full']) case final name?) name,
      }.toList(),
      studios: [
        for (final studio in media['studios']?['nodes'] ?? const [])
          if (_text(studio?['name']) case final name?) name,
      ],
      nextAiringAt: _time(next?['airingAt']),
      episodeRunTime: [?card.durationMinutes],
      numberOfEpisodes: count,
      numberOfSeasons: coordinates == null ? 1 : seasons.length,
      seasons: coordinates == null
          ? [AnimeSeasonInfo(seasonNumber: 1, episodeCount: count)]
          : [
              for (final s in seasons.entries)
                AnimeSeasonInfo(seasonNumber: s.key, episodeCount: s.value),
            ],
      episodes: episodes,
    );
  }

  // AniList renvoie parfois lastPage=100 quelle que soit la fenêtre. Deux
  // pages par requête, lues dans l'ordre, avec arrêt sur hasNextPage.
  Stream<List<_Json>> _airingPages(
    String query,
    String field,
    _Json variables, {
    int start = 1,
    int? end,
  }) async* {
    var page = start;
    while (end == null || page <= end) {
      final data = await _query(query, {
        ...variables,
        'page': page,
        'following': page + 1,
      });
      for (final key in [
        field,
        if (data.containsKey('following')) 'following',
      ]) {
        final result = data[key];
        final rows = _rows(result, 'airingSchedules');
        if (rows.isEmpty) return;
        yield rows;
        if (page == end || result['pageInfo']?['hasNextPage'] != true) return;
        page++;
      }
    }
  }

  Future<List<SimulcastEntry>> schedule() async {
    // Même fenêtre que SimulcastScreen, y compris au changement d'heure.
    final now = DateTime.now();
    final from = _seconds(DateTime(now.year, now.month, now.day - 2)) - 1;
    final until = _seconds(DateTime(now.year, now.month, now.day + 5));
    final entries = await _schedules.read((
      from,
      until,
    ), () => _loadSchedule(from, until));
    return entries.toList();
  }

  Future<List<SimulcastEntry>> _loadSchedule(int from, int until) async {
    final entries = <SimulcastEntry>[];
    final seen = <(String, int)>{};
    await for (final rows in _airingPages(_schedule, 'Page', {
      'from': from,
      'until': until,
    })) {
      for (final row in rows) {
        final media = row['media'];
        final card = media is _Json ? _card(media) : null;
        final episode = _positive(row['episode']);
        final at = _time(row['airingAt']);
        if (card == null ||
            at == null ||
            episode == null ||
            !seen.add((card.id, episode))) {
          continue;
        }
        entries.add(
          SimulcastEntry(
            anime: card,
            episodeNumber: episode,
            airsAt: at,
            timeIsEstimated: true,
          ),
        );
      }
    }
    return entries..sort((a, b) => a.airsAt.compareTo(b.airsAt));
  }
}

int _seconds(DateTime time) => time.millisecondsSinceEpoch ~/ 1000;
DateTime? _time(dynamic seconds) =>
    seconds is int ? DateTime.fromMillisecondsSinceEpoch(seconds * 1000) : null;
int? _positive(dynamic n) => n is int && n > 0 ? n : null;
bool _seriesType(dynamic value) => value == 'TV' || value == 'ONA';
bool _seasonFormat(dynamic value) => _seriesType(value) || value == 'TV_SHORT';
String? _text(dynamic s) =>
    s is String && s.trim().isNotEmpty ? s.trim() : null;

List<_Json> _rows(dynamic page, String field) {
  if (page is! _Json || page[field] is! List) {
    throw const FormatException('Page AniList invalide');
  }
  return (page[field] as List).whereType<_Json>().toList();
}

Iterable<AnimeCard> _relations(_Json media, AnimeCard card) sync* {
  final edges = media['relations']?['edges'];
  if (edges is! List) return;
  for (final edge in edges.whereType<_Json>()) {
    final node = edge['node'];
    final relation = edge['relationType'];
    if (node is! _Json ||
        node['type'] != 'ANIME' ||
        node['id'] == media['id']) {
      continue;
    }
    if (relation != 'PREQUEL' &&
        relation != 'SEQUEL' &&
        !(card.isMovie &&
            const ['SIDE_STORY', 'PARENT', 'ALTERNATIVE'].contains(relation))) {
      continue;
    }
    if (!card.isMovie && !_seasonFormat(node['format'])) continue;
    final other = _card(node);
    if (other != null && other.status != 'not_yet_released') yield other;
  }
}

// Les relations sont incluses dans la recherche. Seules les séries présentes
// dans la réponse peuvent former une chaîne, jamais un film ou un hors-série.
Map<int, String> _searchGroups(List<_Json> rows) {
  final series = {
    for (final row in rows)
      if (_seasonFormat(row['format']) &&
          row['isAdult'] != true &&
          row['status'] != 'NOT_YET_RELEASED' &&
          (row['type'] ?? 'ANIME') == 'ANIME')
        if (_positive(row['id']) case final id?) id: row,
  };
  final links = <int, Set<int>>{};
  for (final entry in series.entries) {
    final edges = entry.value['relations']?['edges'];
    if (edges is! List) continue;
    for (final edge in edges.whereType<_Json>()) {
      final relation = edge['relationType'];
      if (relation != 'SEQUEL' && relation != 'PREQUEL') continue;
      final other = _positive(edge['node']?['id']);
      if (other == null || !series.containsKey(other)) continue;
      (links[entry.key] ??= {}).add(other);
      (links[other] ??= {}).add(entry.key);
    }
  }
  final groups = <int, String>{};
  final seen = <int>{};
  for (final start in links.keys) {
    if (seen.contains(start)) continue;
    final component = <int>[];
    final queue = [start];
    while (queue.isNotEmpty) {
      final id = queue.removeLast();
      if (!seen.add(id)) continue;
      component.add(id);
      queue.addAll(links[id]!);
    }
    final anchors = {
      for (final id in component)
        if (seriesPart('anilist:$id') case final part?) part.ids.first,
    };
    if (anchors.length > 1) continue;
    final key = anchors.firstOrNull ?? 'anilist:$start';
    for (final id in component) {
      groups[id] = key;
    }
  }
  return groups;
}

List<AnimeCard> _cards(
  Iterable<_Json> media, {
  Map<int, String> groups = const {},
}) {
  final seen = <String>{};
  return media
      .map((row) => _card(row, searchGroup: groups[row['id']]))
      .whereType<AnimeCard>()
      .where((card) => seen.add(card.id))
      .toList();
}

AnimeCard? _card(_Json media, {String? searchGroup}) {
  final id = _positive(media['id']);
  if (id == null ||
      (media['type'] != null && media['type'] != 'ANIME') ||
      media['isAdult'] == true ||
      media['format'] == 'MUSIC') {
    return null;
  }
  final title = media['title'];
  final romaji = _text(title?['romaji']);
  final english = _text(title?['english']);
  final native = _text(title?['native']);
  final canonical = romaji ?? english ?? native;
  if (canonical == null) return null;
  final kind = switch (media['format']) {
    'MOVIE' => 'movie',
    'OVA' => 'ova',
    'ONA' => 'ona',
    'SPECIAL' => 'special',
    _ => 'tv',
  };
  final cover = media['coverImage'];
  final score = _positive(media['averageScore']);
  return AnimeCard(
    id: 'anilist:$id',
    searchGroup: searchGroup,
    canonicalTitle: canonical,
    titleRomaji: romaji,
    titleEnglish: english,
    titleNative: native,
    kind: kind,
    mediaType: kind == 'movie' ? 'movie' : 'tv',
    status: _text(media['status'])?.toLowerCase() ?? 'unknown',
    seasonYear:
        _positive(media['seasonYear']) ??
        _positive(media['startDate']?['year']),
    averageScore: score == null ? null : score / 10,
    coverImageUrl: _text(cover?['extraLarge']) ?? _text(cover?['large']),
    colorHex: _text(cover?['color']),
    bannerImageUrl: _text(media['bannerImage']),
    durationMinutes: _positive(media['duration']),
    episodeCount: kind == 'movie' ? 1 : _positive(media['episodes']),
    genres:
        (media['genres'] as List?)?.whereType<String>().toList() ?? const [],
    synopsis: _synopsis(_text(media['description'])),
  );
}

String? _synopsis(String? value) => _text(
  value
      ?.replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'<[^>]+>'), '')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .replaceAll('&quot;', '"')
      .replaceAll('&#039;', "'")
      .replaceAll('&#39;', "'")
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&amp;', '&'),
);

final _episodeTitle = RegExp(
  r'^Episode (\d+)\s*[-–:]\s*(.+)$',
  caseSensitive: false,
);

String? _thumbnail(dynamic raw) {
  final uri = Uri.tryParse(_text(raw) ?? '');
  if (uri == null || uri.host.isEmpty || uri.userInfo.isNotEmpty) return null;
  if (uri.scheme == 'https') return uri.toString();
  if (uri.scheme == 'http' &&
      RegExp(r'^img\d+\.ak\.crunchyroll\.com$').hasMatch(uri.authority)) {
    return uri.replace(scheme: 'https').toString();
  }
  return null;
}

List<Episode> _episodes(
  String id,
  AnimeCard card,
  _Json media,
  List<_Json> recent,
  int? next,
  _Json? coordinates,
) {
  if (card.status == 'not_yet_released') return const [];
  // Les extraits de streaming sont partiels, parfois inversés ou en double.
  // Le calendrier aussi est paginé : seul son dernier numéro est nécessaire
  // pour générer toute la série, pas un aller-retour par tranche de 50.
  final clips = <int, ({String title, String? thumbnail})>{};
  for (final clip in media['streamingEpisodes'] ?? const []) {
    final match = _episodeTitle.firstMatch(_text(clip?['title']) ?? '');
    final n = int.tryParse(match?.group(1) ?? '');
    if (n != null && n > 0) {
      clips[n] = (
        title: match!.group(2)!,
        thumbnail: _thumbnail(clip['thumbnail']) ?? clips[n]?.thumbnail,
      );
    }
  }
  final dates = {
    for (final item in recent)
      if (_positive(item['episode']) case final number?)
        number: _time(item['airingAt']),
  };
  final total = card.episodeCount;
  final last = dates.keys.firstOrNull ?? (next == null ? null : next - 1);
  final aired = last ?? clips.keys.fold<int>(0, math.max);
  final count = card.status == 'finished'
      ? total ?? aired
      : math.min(aired, total ?? aired);
  final duration = card.durationMinutes;
  final episodes = <String, Episode>{};
  for (var i = 1; i <= count; i++) {
    final row = coordinates?['$i'];
    final season = coordinates == null ? 1 : row?['seasonNumber'];
    final number = coordinates == null ? i : row?['episodeNumber'];
    if (season is! int || number is! int || season < 0 || number < 0) continue;
    final key = '$id:s$season:e$number';
    episodes[key] = Episode(
      id: key,
      seasonNumber: season,
      episodeNumber: number,
      title: clips[i]?.title,
      thumbnailUrl: clips[i]?.thumbnail,
      airDate: dates[i],
      durationSeconds: duration == null ? null : duration * 60,
    );
  }
  return episodes.values.toList();
}

const _cardFragment = r'''
fragment Card on Media {
  id type isAdult title { romaji english native } format status(version: 2)
  seasonYear startDate { year } averageScore duration episodes genres
  coverImage { extraLarge large color } bannerImage description(asHtml: false)
}
''';

const _category = r'''
query Category($page: Int!, $size: Int!) {
  Page(page:$page, perPage:$size) {
    pageInfo { hasNextPage }
    media(type: ANIME, isAdult: false, FILTER) { ...Card }
  }
}
''';

const _airings = r'''
query Airings($page: Int!, $following: Int!, $since: Int!, $now: Int!) {
  latest_episodes: Page(page:$page, perPage:50) { ...RecentPage }
  following: Page(page:$following, perPage:50) { ...RecentPage }
}
fragment RecentPage on Page {
    pageInfo { hasNextPage }
    airingSchedules(airingAt_greater: $since, airingAt_lesser: $now, sort: TIME_DESC) {
      episode airingAt media { ...Card season endDate { year month day } nextAiringEpisode { episode } }
    }
}
''';

const _home = r'''
query Home($year: Int!, $season: MediaSeason!, $now: Int!, $since: Int!) {
  top_month: Page(perPage: 10) {
    media(type: ANIME, isAdult: false, format_not: MUSIC, sort: TRENDING_DESC) { ...Card }
  }
  current_season: Page(perPage: 20) {
    media(type: ANIME, isAdult: false, seasonYear: $year, season: $season,
          format_in: [TV, TV_SHORT, ONA], sort: POPULARITY_DESC) { ...Card }
  }
  latest_episodes: Page(perPage: 50) {
    pageInfo { hasNextPage }
    airingSchedules(airingAt_greater: $since, airingAt_lesser: $now, sort: TIME_DESC) {
      episode airingAt media { ...Card season endDate { year month day } nextAiringEpisode { episode } }
    }
  }
  movies: Page(perPage: 20) {
    media(type: ANIME, isAdult: false, format: MOVIE, status: FINISHED, sort: POPULARITY_DESC) { ...Card }
  }
}
''';

const _search = r'''
query Search($search: String!) {
  Page(perPage: 30) {
    media(type: ANIME, isAdult: false, format_not: MUSIC, search: $search, sort: SEARCH_MATCH) {
      ...Card
      relations { edges { relationType node { id } } }
    }
  }
}
''';

const _detail = r'''
query Detail($id: Int!, $now: Int!) {
  Media(id: $id, type: ANIME, isAdult: false) {
    ...Card season popularity studios(isMain: true) { nodes { name } }
    staff(perPage: 16, sort: RELEVANCE) { edges { role node { name { full } } } }
    relations { edges { relationType node { ...Card } } }
    nextAiringEpisode { episode airingAt } streamingEpisodes { title thumbnail }
  }
  Page(perPage: 50) {
    airingSchedules(mediaId: $id, airingAt_lesser: $now, sort: TIME_DESC) { episode airingAt }
  }
}
''';

const _schedule = r'''
query Schedule($page: Int!, $following: Int!, $from: Int!, $until: Int!) {
  Page(page: $page, perPage: 50) { ...SchedulePage }
  following: Page(page: $following, perPage: 50) { ...SchedulePage }
}
fragment SchedulePage on Page {
    pageInfo { hasNextPage }
    airingSchedules(airingAt_greater: $from, airingAt_lesser: $until, sort: TIME) {
      episode airingAt media { ...Card }
    }
}
''';
