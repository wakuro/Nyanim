import 'dart:async';
import 'dart:io' show HttpDate, HttpException;

import 'package:dio/dio.dart';
import 'package:html/parser.dart' as html;
import 'package:pool/pool.dart';
import 'package:xml/xml.dart';

import '../../domain/entities/anime.dart';
import '../../domain/entities/episode.dart';
import '../../domain/entities/user.dart';
import '../../domain/repositories/catalog_repository.dart';
import '../../domain/title_search.dart';
import '../../domain/version_policy.dart';

part 'nyaa_availability.dart';
part 'nyaa_release.dart';
part 'nyaa_tracks.dart';

// Les flux, pages et fiches partagent trois places. Une demande interactive
// peut promouvoir une requête déjà en attente sans la lancer deux fois.
class _SearchQueue {
  final _urgent = <Object, Completer<void>>{};
  final _background = <Object, Completer<void>>{};
  var _active = 0;

  void promote(Object key) {
    final waiting = _background.remove(key);
    if (waiting != null) _urgent[key] = waiting;
  }

  Future<T> run<T>(
    Object key,
    bool interactive,
    Future<T> Function() fetch,
  ) async {
    if (_active < 3) {
      _active++;
    } else {
      final ready = Completer<void>();
      (interactive ? _urgent : _background)[key] = ready;
      await ready.future;
    }
    try {
      return await fetch();
    } finally {
      final queue = _urgent.isEmpty ? _background : _urgent;
      if (queue.isEmpty) {
        _active--;
      } else {
        queue.remove(queue.keys.first)!.complete();
      }
    }
  }
}

/// Le Dio est celui de la source publique, sans session Nyanim.
class NyaaClient {
  NyaaClient(Dio dio, {this.seasonStarts}) : _dio = dio;

  final Future<Map<int, int>> Function(String, int)? seasonStarts;

  final Dio _dio;
  final _searches = _SearchQueue();
  final _numberings = Pool(4);
  late final _tracks = _Tracks(_dio, _searches);
  // Références identifiées sans ambiguïté pendant la lecture du calendrier.
  final _publishedSources = <(String, int), List<_Release>>{};
  DateTime? _publishedUntil;

  // Flux bruts uniquement : les préférences et la correspondance avec
  // l'épisode sont réévaluées à chaque ouverture, y compris après préchargement.
  final _pending = <(String?, String?, int?), Future<List<_Release>>>{};
  final _recent =
      <(String?, String?, int?), ({DateTime until, List<_Release> items})>{};

  Future<List<_Release>> _feed({
    String? uploader,
    String? query,
    int? page,
    bool interactive = true,
  }) {
    final key = (uploader, query?.toLowerCase(), page);
    final cached = _recent.remove(key);
    if (cached != null && cached.until.isAfter(DateTime.now())) {
      // Garder l'intégrale partagée pendant les recherches de versions
      // propres à chaque épisode, sans prolonger sa durée de validité.
      _recent[key] = cached;
      return Future.value(cached.items);
    }
    if (interactive) _searches.promote(key);
    return _pending.putIfAbsent(key, () async {
      try {
        final items = await _searches.run(
          key,
          interactive,
          () => _fetch(uploader, query, page),
        );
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

  Future<List<_Release>> _fetch(
    String? uploader,
    String? query,
    int? page,
  ) async {
    final response = await _dio.get<String>(
      'https://nyaa.si/',
      queryParameters: {
        if (page == null) 'page': 'rss',
        'c': '1_0',
        if (uploader != null && uploader.isNotEmpty) 'u': uploader,
        if (query != null) 'q': query,
        if (page != null) 'p': page,
      },
      options: Options(
        responseType: ResponseType.plain,
        followRedirects: false,
      ),
    );
    final xml = response.data ?? '';
    if (xml.length > 8 * 1024 * 1024) {
      throw const FormatException('Réponse Nyaa trop longue');
    }
    if (page != null) return _htmlReleases(xml);
    if (xml.contains('<!DOCTYPE')) {
      throw const FormatException('Flux Nyaa invalide');
    }
    final channel = XmlDocument.parse(xml).rootElement.getElement('channel');
    if (channel == null) throw const FormatException('Flux RSS Nyaa absent');
    return [
      for (final item in channel.findElements('item'))
        if (_Release.parse(item, uploader) case final release?) release,
    ];
  }

  Future<HomeSection> published(
    HomeSection calendar,
    Future<BroadcastNumbering?> Function(String) numbering,
  ) async {
    final releases = await _feed(uploader: preferredGroup, interactive: false);
    final now = DateTime.now().toUtc();
    final since = now.subtract(const Duration(days: 7));
    final recent = <(String, DateTime), _Release>{};
    var page = releases;
    // Le paramètre p du RSS peut renvoyer indéfiniment le premier lot.
    for (var i = 1; i <= 6; i++) {
      final before = recent.length;
      var old = false;
      for (final release in page) {
        final at = release.publishedAt;
        if (at == null || at.isAfter(now)) continue;
        if (at.isBefore(since)) {
          old = true;
          continue;
        }
        recent[(release.raw, at)] = release;
      }
      if (old || recent.length == before || i == 6) break;
      try {
        page = await _feed(
          uploader: preferredGroup,
          page: i + 1,
          interactive: false,
        );
      } on Exception {
        // Une page complémentaire en panne ne retire pas les preuves du RSS.
        break;
      }
    }
    final versions = <(String, int), List<_Release>>{};
    final section = await _published(
      calendar,
      recent.values,
      numbering,
      _numberings,
      since,
      now,
      versions,
    );
    _publishedSources
      ..clear()
      ..addAll(versions);
    _publishedUntil = now.add(const Duration(minutes: 15));
    return section;
  }

  Future<Set<String>> available(
    List<AnimeCard> cards,
    Future<BroadcastNumbering?> Function(String) numbering,
  ) => availableProgressive(cards, numbering, onPartial: (_) async {});

  /// Chaque notification ne contient que les nouvelles preuves. Comparer
  /// chaque flux à toutes les fiches, même les homonymes déjà confirmés.
  Future<Set<String>> availableProgressive(
    List<AnimeCard> cards,
    Future<BroadcastNumbering?> Function(String) numbering, {
    required Future<void> Function(Set<String>) onPartial,
    bool interactive = false,
  }) async {
    final works = {for (final card in cards) card.id: _Work(card)}.values;
    final confirmed = <String>{};
    final seen = <String>{};
    final uncertain = <String, _Release>{};
    var notification = Future<void>.value();
    Future<void> report(Set<String> ids) {
      final added = ids.difference(confirmed);
      if (added.isEmpty) return Future.value();
      confirmed.addAll(added);
      return notification = notification.then((_) => onPartial(added));
    }

    var lookupLimit = 4;
    Future<void> check(Iterable<_Release> releases) => _available(
      works,
      releases,
      numbering,
      _numberings,
      seasonStarts,
      confirmed,
      report,
      lookupLimit,
    );

    Exception? failure;
    var succeeded = false;
    Future<void> search(String query) async {
      final List<_Release> items;
      try {
        items = await _feed(query: query, interactive: interactive);
        succeeded = true;
      } on Exception catch (error) {
        failure = error;
        return;
      }
      final fresh = <_Release>[];
      for (final release in items) {
        if (release.hasFrenchSubs && seen.add(release.hash)) fresh.add(release);
        if (release.needsTracks) uncertain[release.hash] = release;
      }
      if (fresh.isNotEmpty) await check(fresh);
    }

    final queries = {
      ..._queries(works),
      for (final work in works.where((w) => !w.movie).take(50))
        ..._archiveQueries(work.card.episodeCount, work.titles.values),
    }.take(16).toList();
    await Future.wait(queries.map(search));
    if (!succeeded && failure != null) throw failure!;
    // Quand une suite occupe tout le flux, chercher le début des parties
    // manquantes par leurs coordonnées de diffusion, puis revérifier le lot.
    final missing = works.where((w) => !confirmed.contains(w.card.id));
    if (missing.isEmpty) return confirmed;
    // Réserver deux coordonnées aux recherches de rattrapage, même si
    // les premiers flux ont déjà épuisé le budget des alias principaux.
    lookupLimit = 6;
    await Future.wait(
      missing.where((w) => !w.movie && w.roots.isNotEmpty).take(4).map((
        work,
      ) async {
        final start = await _numberings.withResource(
          () => work.lookup(numbering, 1),
        );
        if (start == null || start.season <= 1) return;
        await search(
          _seasonQuery(
            work.roots.values.reduce((a, b) => a.length <= b.length ? a : b),
            start.season,
            start.episode,
          ),
        );
      }),
    );
    // Les MULTI internationaux saturent vite les 75 entrées. Les chercher
    // séparément, uniquement pour les œuvres encore sans preuve française.
    final extra = _batches(missing, filter: 'multi|multisub|multisubs|batch');
    await Future.wait(
      extra.take((12 - queries.length).clamp(0, 2)).map(search),
    );
    await _tracks.verify(
      uncertain.values.where(
        (r) =>
            !seen.contains(r.hash) &&
            missing.any((w) => (w.movie || r.batch) && w.candidate(r)),
      ),
      interactive: interactive,
      onVerified: (release) => check([release]),
    );
    return confirmed;
  }

  Future<List<String>> latest() async {
    final titles = <String, String>{};
    final seen = <String>{};
    for (final release in await _feed(uploader: preferredGroup)) {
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
        for (final release in await _feed(uploader: group, query: terms)) {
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
    final movie = isMovieKind(anime.kind);
    // Une fiche multi-saison porte l'année de la série. La saison peut
    // commencer en décembre et se terminer l'année suivante.
    final expectedYear = !movie && episode.seasonNumber > 1
        ? anime.episodes
                  .where(
                    (e) =>
                        e.seasonNumber == episode.seasonNumber &&
                        e.episodeNumber == 1,
                  )
                  .firstOrNull
                  ?.airDate
                  ?.year ??
              (episode.episodeNumber == 1 ? episode.airDate?.year : null) ??
              anime.seasonYear
        : anime.seasonYear;
    final aliases = [
      anime.titleEnglish,
      anime.canonicalTitle,
      anime.titleRomaji,
      anime.titleFr,
      anime.titleNative,
    ].nonNulls.map(_baseTitle).toSet();
    // AniList publie aussi des fiches indépendantes pour les suites. Seul
    // un numéro explicite et non contradictoire permet de changer de saison.
    final broadcast = movie ? null : numbering;
    String? partQuery;
    final episodeNumber = broadcast?.episode ?? episode.episodeNumber;
    var seasonNumber = broadcast?.season ?? episode.seasonNumber;
    if (!movie && episode.seasonNumber == 1 && anime.numberOfSeasons == 1) {
      final hints = aliases
          .map(_season.firstMatch)
          .nonNulls
          .where(
            (m) =>
                m.start > 0 && (m.end == m.input.length || broadcast != null),
          )
          .toList();
      final numbers = hints.map((m) => int.parse(m[1] ?? m[2]!)).toSet();
      if (numbers.length == 1 &&
          numbers.single >= 1 &&
          (broadcast == null || numbers.single == broadcast.season)) {
        seasonNumber = numbers.single;
        aliases.addAll(
          hints.map((m) => _baseTitle(m.input.substring(0, m.start))),
        );
      }
      if (broadcast != null && seasonNumber > 1) {
        final roots = aliases
            .where((s) => s.contains(RegExp(r'[:：]|\s[-–—]\s')))
            .map((s) => s.split(RegExp(r'[:：]|\s[-–—]\s')).first.trim())
            .where((s) => s.length >= 4)
            .toList();
        aliases.addAll(roots);
        aliases.addAll(
          aliases
              .where((s) => s.contains(':') && s.contains(' - '))
              .map((s) => s.split(' - ').first.trim())
              .toList(),
        );
        final start = episodeNumber - episode.episodeNumber + 1;
        if (roots.isNotEmpty && start > 0) {
          partQuery = _seasonQuery(roots.first, seasonNumber, start);
        }
      }
    }
    final absolute = broadcast != null
        ? broadcast.absolute ?? (seasonNumber == 1 ? episodeNumber : null)
        : movie || seasonNumber != episode.seasonNumber
        ? null
        : _absolute(anime, episode);
    final keys = aliases.map(_key).where((s) => s.isNotEmpty).toSet();
    final titles = aliases
        .map(_searchTitle)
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

      final published =
          !movie &&
              episode.seasonNumber == 1 &&
              _publishedUntil?.isAfter(DateTime.now()) == true
          ? _publishedSources[(anime.id, episode.episodeNumber)]
          : null;
      // Les flux groupés peuvent être les seuls à avoir trouvé une version.
      // Revalider son épisode avant de la mêler aux résultats ciblés.
      final now = DateTime.now();
      final cached = _recent.values
          .where((e) => e.until.isAfter(now))
          .expand((e) => e.items)
          .where((r) => r.confirmedFor.contains(anime.id));
      for (final release in [...cached, ...?published]) {
        if (release.matches(
          keys,
          seasonNumber,
          episodeNumber,
          absolute,
          movie,
          expectedYear,
        )) {
          found[release.hash] = release;
        }
      }
      final archives = movie
          ? const <String>[]
          : _archiveQueries(
              anime.numberOfEpisodes,
              [
                anime.titleEnglish,
                anime.titleRomaji,
                anime.canonicalTitle,
              ].nonNulls,
            );
      final feeds = [
        if (movie) _feed(query: '$titles vostfr|subfrench'),
        if (published == null ||
            !published.any((r) => found.containsKey(r.hash)))
          _feed(
            uploader: preferredGroup,
            query: query({...markers, '$season ', '${season}E01-'}),
          ),
        _feed(
          query: query({
            ...markers,
            '$season ',
            number,
            if (absolute != null) padded(absolute),
            if (absolute != null && absolute < 100)
              absolute.toString().padLeft(3, '0'),
            'batch',
            'complete',
          }),
        ),
      ];
      // Chaque recherche peut réussir seule. Ne pas transformer une panne
      // générale en un épisode sans source.
      Exception? failure;
      var succeeded = found.isNotEmpty;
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
              expectedYear,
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

      await Future.wait([
        ...feeds.map(collect),
        for (final archive in archives) collect(_feed(query: archive)),
        if (partQuery != null) collect(_feed(query: partQuery)),
      ]);
      if (!succeeded) throw failure!;
      if (!movie &&
          !found.values.any((r) => r.hasFrenchSubs) &&
          (failure == null || found.isNotEmpty)) {
        // Indépendant du numéro : réutilisable sur toute la saison. Ne pas
        // entourer le second OU de guillemets (syntaxe de recherche Nyaa).
        await collect(_feed(query: '$titles vostfr|subfrench'));
      }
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
              _feed(uploader: preferredGroup, query: words.take(5).join(' ')),
            );
          }
        }
      }
    }

    final releases = found.values.toList()
      ..sort((a, b) => a.hash.compareTo(b.hash));
    final verified = await _tracks.verify(
      releases.where((r) => r.needsTracks && (movie || r.batch)),
      limit: preferences.dataSaver ? 1 : 6,
    );
    return selectVersions(
      episodeId: episode.id,
      season: seasonNumber,
      episode: episodeNumber,
      absolute: absolute,
      sources: releases.map((r) => r.source(verified: verified[r.hash])),
      preferences: preferences,
    );
  }
}

String _seasonQuery(String root, int season, int episode) =>
    '"${_searchTitle(root)}" S${season.toString().padLeft(2, '0')}E${episode.toString().padLeft(2, '0')}';

// Le dernier numéro ramène les intégrales même quand les 75 entrées du RSS
// sont occupées par une suite. La clé est commune à tous les épisodes.
Iterable<String> _archiveQueries(int? count, Iterable<String> aliases) sync* {
  if (count == null || count < 50) return;
  final terms = aliases
      .map(_searchTitle)
      .where((s) => s.isNotEmpty && s.length <= 150)
      .toSet();
  if (terms.isNotEmpty) yield '"${terms.first}" $count';
}

// Les apostrophes et la ponctuation finale sont souvent absentes du flux.
// L'identité reste vérifiée avec les alias complets après la recherche.
String _searchTitle(String name) => name
    .replaceAll(RegExp("['’]"), '')
    .replaceAll(RegExp(r'["|\s,!?。，！？]+'), ' ')
    .trim()
    .replaceFirst(RegExp(r'\.+$'), '')
    .trim();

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
