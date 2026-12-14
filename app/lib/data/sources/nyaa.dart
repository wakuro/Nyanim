import 'package:dio/dio.dart';
import 'package:xml/xml.dart';

import '../../domain/entities/anime.dart';
import '../../domain/entities/episode.dart';
import '../../domain/entities/user.dart';
import '../../domain/title_search.dart';
import '../../domain/version_policy.dart';

part 'nyaa_release.dart';

/// Le Dio est celui de la source publique, sans session Nyanim.
class NyaaClient {
  NyaaClient(Dio dio) : _dio = dio;

  final Dio _dio;

  // Flux bruts uniquement : les préférences et la correspondance avec
  // l'épisode sont réévaluées à chaque ouverture, y compris après préchargement.
  final _pending = <(String?, String?), Future<List<_Release>>>{};
  final _recent =
      <(String?, String?), ({DateTime until, List<_Release> items})>{};

  Future<List<_Release>> _rss({String? uploader, String? query}) {
    final key = (uploader, query);
    final cached = _recent[key];
    if (cached != null && cached.until.isAfter(DateTime.now())) {
      return Future.value(cached.items);
    }
    return _pending.putIfAbsent(key, () async {
      try {
        final items = await _fetch(uploader, query);
        if (items.isNotEmpty) {
          _recent.remove(key);
          _recent[key] = (
            until: DateTime.now().add(const Duration(minutes: 2)),
            items: items,
          );
          if (_recent.length > 24) _recent.remove(_recent.keys.first);
        }
        return items;
      } finally {
        _pending.remove(key);
      }
    });
  }

  Future<List<_Release>> _fetch(String? uploader, String? query) async {
    final response = await _dio.get<String>(
      'https://nyaa.si/',
      queryParameters: {
        'page': 'rss',
        'c': '1_0',
        if (uploader != null && uploader.isNotEmpty) 'u': uploader,
        if (query != null) 'q': query,
      },
      options: Options(
        responseType: ResponseType.plain,
        followRedirects: false,
      ),
    );
    final xml = response.data ?? '';
    if (xml.length > 8 * 1024 * 1024 || xml.contains('<!DOCTYPE')) {
      throw const FormatException('Flux Nyaa invalide');
    }
    final channel = XmlDocument.parse(xml).rootElement.getElement('channel');
    if (channel == null) throw const FormatException('Flux RSS Nyaa absent');
    return [
      for (final item in channel.findElements('item'))
        if (_Release.parse(item, uploader) case final release?) release,
    ];
  }

  Future<List<String>> latest() async {
    final titles = <String, String>{};
    final seen = <String>{};
    for (final release in await _rss(uploader: preferredGroup)) {
      if (release.language == 'unknown') continue;
      if (!seen.add(release.hash)) continue;
      titles.putIfAbsent(_key(release.title), () => release.title);
    }
    return titles.values.toList();
  }

  /// Un libellé RSS sert seulement de terme de recherche pour le catalogue.
  /// Les mots isolés ne suffisent jamais à valider une correspondance.
  Future<List<String>> discover(String query) async {
    final words = TitleSearch.words(query);
    if (words.isEmpty || query.length > 150) return const [];
    final search = TitleSearch(query);
    final term = _key(query);
    final titles = <String, String>{};
    final terms = words.length > 1 ? words.take(4).join('|') : words.first;
    for (final group in [preferredGroup, null]) {
      try {
        for (final release in await _rss(uploader: group, query: terms)) {
          if (!release.aliases.contains(term) &&
              !search.closeTitle(release.title)) {
            continue;
          }
          if (release.title.length > 150) continue;
          titles.putIfAbsent(_key(release.title), () => release.title);
        }
      } on Exception {
        continue;
      }
      if (titles.isNotEmpty) break;
    }
    return titles.values.take(2).toList();
  }

  Future<EpisodeSources> sources(
    Anime anime,
    Episode episode,
    Preferences preferences, {
    BroadcastNumbering? numbering,
  }) async {
    final movie = isMovieKind(anime.kind) || anime.mediaType == 'movie';
    final aliases = [
      anime.canonicalTitle,
      anime.titleEnglish,
      anime.titleRomaji,
      anime.titleFr,
      anime.titleNative,
    ].nonNulls.toSet();
    // AniList publie aussi des fiches indépendantes pour les suites. Seul
    // un numéro explicite et non contradictoire permet de changer de saison.
    final broadcast = movie ? null : numbering;
    final episodeNumber = broadcast?.episode ?? episode.episodeNumber;
    var seasonNumber = broadcast?.season ?? episode.seasonNumber;
    if (!movie && episode.seasonNumber == 1 && anime.numberOfSeasons == 1) {
      final hints = aliases
          .map(_season.firstMatch)
          .nonNulls
          .where((m) => m.start > 0 && m.end == m.input.length)
          .toList();
      final numbers = hints.map((m) => int.parse(m[1] ?? m[2]!)).toSet();
      if (numbers.length == 1 &&
          numbers.single >= 1 &&
          (broadcast == null || numbers.single == broadcast.season)) {
        seasonNumber = numbers.single;
        aliases.addAll(hints.map((m) => m.input.substring(0, m.start).trim()));
      }
      if (broadcast != null && seasonNumber > 1) {
        final roots = aliases
            .map((s) => s.split(RegExp(r'[:：]|\s[-–—]\s')).first.trim())
            .where((s) => s.length >= 4)
            .toList();
        aliases.addAll(roots);
      }
    }
    final absolute = broadcast != null
        ? broadcast.absolute ?? (seasonNumber == 1 ? episodeNumber : null)
        : movie || seasonNumber != episode.seasonNumber
        ? null
        : _absolute(anime, episode);
    final keys = aliases.map(_key).where((s) => s.isNotEmpty).toSet();
    final titles = aliases
        .map((s) => s.replaceAll(RegExp(r'["|\s]+'), ' ').trim())
        .where((s) => s.isNotEmpty)
        .toSet()
        .map((s) => '"$s"')
        .join('|');
    final found = <String, _Release>{};
    if (keys.isNotEmpty) {
      String padded(int n) => n.toString().padLeft(2, '0');
      final season = 'S${padded(seasonNumber)}';
      final number = padded(episodeNumber);
      // Les flux sont bornés : cibler l'épisode même pour une longue série.
      final markers = {
        '${season}E$number',
        if (absolute != null) 'EP${padded(absolute)}',
      };
      // Nyaa interprète un titre unique entre guillemets suivi d'un OU
      // également entre guillemets comme une seule disjonction.
      String query(Set<String> terms) {
        if (movie) return titles;
        if (!titles.contains('|')) {
          return '$titles ${terms.map((s) => s.trim()).join('|')}';
        }
        return '$titles ${terms.map((s) => '"$s"').join('|')}';
      }

      final feeds = [
        _rss(
          uploader: preferredGroup,
          query: query({...markers, '$season ', '${season}E01-'}),
        ),
        _rss(
          query: query({
            ...markers,
            number,
            if (absolute != null) padded(absolute),
            'batch',
            'complete',
          }),
        ),
      ];
      // Chaque recherche peut réussir seule. Ne pas transformer une panne
      // générale en un épisode sans source.
      Exception? failure;
      var succeeded = false;
      Future<void> collect(Future<List<_Release>> feed) async {
        try {
          final releases = await feed;
          succeeded = true;
          for (final release in releases) {
            if (!release.matches(
              keys,
              seasonNumber,
              episodeNumber,
              absolute,
              movie,
              anime.seasonYear,
            )) {
              continue;
            }
            final previous = found[release.hash];
            if (previous == null || release.fromUploader) {
              found[release.hash] = release;
            }
          }
        } on Exception catch (error) {
          failure = error;
        }
      }

      await Future.wait(feeds.map(collect));
      if (!succeeded) throw failure!;
      if (failure == null &&
          !preferences.dataSaver &&
          !found.values.any((r) => r.language != 'unknown')) {
        // Les titres longs et les lots sans numéro passent parfois à côté
        // des recherches par épisode. On conserve les mêmes contrôles locaux.
        final short = aliases.where((s) => s.trim().length >= 3).toList()
          ..sort((a, b) => a.length.compareTo(b.length));
        if (short.isNotEmpty) {
          final words = TitleSearch.words(short.first);
          if (words.isNotEmpty) {
            await collect(
              _rss(uploader: preferredGroup, query: words.take(5).join(' ')),
            );
          }
        }
      }
    }

    final releases = found.values.toList()
      ..sort((a, b) => a.hash.compareTo(b.hash));
    return selectVersions(
      episodeId: episode.id,
      season: seasonNumber,
      episode: episodeNumber,
      absolute: absolute,
      sources: releases.map((r) => r.source()),
      preferences: preferences,
    );
  }
}

// Ne pas extrapoler une numérotation absolue depuis une fiche incomplète.
int? _absolute(Anime anime, Episode episode) {
  if (episode.seasonNumber < 1) return null;
  var number = episode.episodeNumber;
  for (var i = 1; i < episode.seasonNumber; i++) {
    final count = anime.seasons
        .where((s) => s.seasonNumber == i)
        .firstOrNull
        ?.episodeCount;
    if (count == null || count <= 0) return null;
    number += count;
  }
  return number;
}
