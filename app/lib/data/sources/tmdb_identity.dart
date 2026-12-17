part of 'metadata.dart';

/// Index d'une seule saison. Ani.zip utilise parfois un accent grave à la
/// place de l'apostrophe. Garder les accents, numéros et autres ponctuations.
class EpisodeTitleIndex {
  EpisodeTitleIndex(Map<int, EpisodeText> texts) {
    for (final entry in texts.entries) {
      final key = _key(entry.value.title);
      if (key.length < 4) continue;
      _numbers[key] = _numbers.containsKey(key) ? null : entry.key;
    }
  }

  final _numbers = <String, int?>{};
  static String _key(String? title) =>
      title?.trim().toLowerCase().replaceAll('`', "'").replaceAll('’', "'") ??
      '';

  bool confirms(String? title, int episode) => _numbers[_key(title)] == episode;
}

/// Les numéros TVDB sont des coordonnées de diffusion, pas nécessairement
/// celles de TMDB. Un décalage connu mais incompatible interdit le repli.
class _Match {
  const _Match(this.number, this.link, {this.grouped});
  final int number;
  final _SeasonLink? link;
  final EpisodeTitleIndex? grouped;

  EpisodeReference? episode(int n, _Json row) {
    final season = _positive(row['seasonNumber']);
    final episode = _positive(row['episodeNumber']);
    if (season == null || episode == null) return null;
    if (grouped case final texts?) {
      final absolute = _positive(row['absoluteEpisodeNumber']);
      final titles = row['title'];
      if (absolute == null ||
          titles is! _Json ||
          row['tvdbShowId'] != link?.tvdb ||
          link?.tvdb == null ||
          link?.episode(n, season, episode) == null ||
          !texts.confirms(_text(titles['fr']), absolute)) {
        return null;
      }
      return (tmdb: number, type: 'tv', season: 1, episode: absolute);
    }
    if (link != null) return link!.episode(n, season, episode);
    return (tmdb: number, type: 'tv', season: season, episode: episode);
  }
}

String _normalized(String title) =>
    title.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '');

class _Identity {
  const _Identity(
    this.imdb,
    this.year,
    this.name,
    this.firstSeasonOnly,
    this.titleFr,
    this.synopsisFr,
  );
  final bool firstSeasonOnly;
  final String? imdb;
  final String? titleFr, synopsisFr;
  final int? year;
  final String name;

  bool matches(_Json body, {required bool movie, _SeasonLink? link}) {
    final expected = _text(body['mappings']['imdb_id']) ?? link?.imdb;
    final rows = body['episodes'];
    final first = rows is _Json ? rows['1'] : null;
    final date = first is _Json ? _text(first['airdate']) : null;
    final release = date == null ? null : DateTime.tryParse(date)?.year;
    // La date de la saison 2 ne doit pas être comparée à celle de la série.
    if (movie && release != null && year != null && release != year) {
      return false;
    }
    if (expected != null && imdb != null) return expected == imdb;
    final titles = body['titles'];
    if (titles is! _Json ||
        name.isEmpty ||
        !titles.values.whereType<String>().map(_normalized).contains(name)) {
      return false;
    }
    return link != null || (movie && release != null && release == year);
  }
}

// Les galeries ne donnent pas le genre. Vérifier la fiche elle-même et
// ignorer les liens des recommandations ou des autres œuvres de la page.
Future<_Identity> _parseIdentity(String source, String path, String type) =>
    Isolate.run(() {
      final doc = _verified(source, path);
      final expected = type == 'movie' ? 'Movie' : 'TVSeries';
      for (final tag in doc.querySelectorAll(
        'script[type="application/ld+json"]',
      )) {
        final item = jsonDecode(tag.text);
        if (item is! _Json || item['@type'] != expected) continue;
        final url = _text(item['url']);
        if (url != null && !_samePage(Uri.tryParse(url), path)) continue;
        final genres = item['genre'];
        if (!(genres == 'Animation' ||
            genres is List && genres.contains('Animation'))) {
          continue;
        }
        final links = item['sameAs'];
        final ids = <String>{
          if (links is List)
            for (final link in links.whereType<String>())
              ?RegExp(r'^https://(?:www\.)?imdb\.com/title/(tt\d+)/?$')
                  .firstMatch(link)?[1],
        };
        if (ids.length > 1) continue;
        final date = _text(item['datePublished']);
        final seasons = {
          for (final a in doc.querySelectorAll('a[href^="$path/season/"]'))
            ?int.tryParse(
              Uri.tryParse(a.attributes['href']!)?.pathSegments
                      .elementAtOrNull(3) ??
                  '',
            ),
        }..remove(0);
        return _Identity(
          ids.firstOrNull,
          date == null ? null : DateTime.tryParse(date)?.year,
          _normalized(_text(item['name']) ?? ''),
          seasons.length == 1 && seasons.contains(1),
          _frenchMeta(doc, 'title'),
          _frenchSynopsis(doc),
        );
      }
      throw const FormatException('Animation non confirmée sur TMDB');
    });

Future<List<int>> _searchIds(String source, String type) => Isolate.run(() {
  final path = RegExp(
    '^/$type/'
    r'([1-9]\d*)(?:-|[?]|$)',
  );
  final ids = <int>{};
  for (final tag in html.parse(source).querySelectorAll('a[href]')) {
    final match = path.firstMatch(tag.attributes['href']!);
    if (match != null) ids.add(int.parse(match[1]!));
    if (ids.length == 5) break;
  }
  return ids.toList();
});

extension _TmdbLookup on MetadataClient {
  Future<_Identity?> _identity(String type, int number) async {
    final path = '/$type/$number';
    try {
      return await _identities.read(
        path,
        () => _identityPool.withResource(
          () async => _parseIdentity(await _page(path), path, type),
        ),
      );
    } on Exception {
      return null;
    }
  }

  Future<_Match?> _resolve(int id, String type, _Json? body) =>
      _matches.read((id, type), () async {
        final map = body?['mappings'] as _Json?;
        final movie = type == 'movie';
        final raw = int.tryParse('${map?['themoviedb_id']}');
        final link = await _index.find(id, type, map);
        final visited = <int>{};
        final tvOnly =
            movie &&
            raw != null &&
            link == null &&
            (await _index.find(id, 'tv', map))?.tmdb == raw;
        for (final number in <int>{?link?.tmdb, if (!tvOnly) ?raw}) {
          if (number <= 0 || !visited.add(number)) continue;
          final page = await _identity(type, number);
          if (page == null) continue;
          final typed = link?.tmdb == number ? link : null;
          if (body == null
              ? typed?.imdb != null && typed?.imdb == page.imdb
              : page.matches(body, movie: movie, link: typed)) {
            // Certains index annoncent une saison qui n'existe plus sur TMDB.
            // Un 404 explicite permet de vérifier chaque numéro absolu en S01.
            if (!movie && page.firstSeasonOnly && (typed?.season ?? 0) > 1) {
              try {
                await season(number, typed!.season!);
              } on DioException catch (error) {
                if (error.response?.statusCode != 404) return null;
                return _Match(
                  number,
                  typed,
                  grouped: EpisodeTitleIndex(await season(number, 1)),
                );
              }
            }
            return _Match(number, typed);
          }
        }
        // Une correspondance TV de secours n'autorise pas à deviner la saison.
        // Seuls les alias publics d'ani.zip sont envoyés à la recherche TMDB.
        final titles = body?['titles'];
        if (body == null || titles is! _Json || !movie) return null;
        final aliases = {
          for (final lang in ['en', 'ja', 'fr', 'x-jat']) ?_text(titles[lang]),
        };
        for (final title in aliases.take(2)) {
          try {
            final results = await _page('/search/$type', query: title);
            for (final number in await _searchIds(results, type)) {
              if (!visited.add(number)) continue;
              final page = await _identity(type, number);
              if (page == null || !page.matches(body, movie: true)) continue;
              if (page.imdb != null && page.imdb == map?['imdb_id']) {
                return _Match(number, null);
              }
            }
          } on Exception {
            continue;
          }
        }
        return null;
      });
}
