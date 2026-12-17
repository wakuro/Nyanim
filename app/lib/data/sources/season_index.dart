part of 'metadata.dart';

/// Certaines suites ont une fiche AniList distincte mais partagent leur saison
/// sur TMDB. L'index public donne alors les deux numérotations explicitement.
class _SeasonLink {
  const _SeasonLink(
    this.tmdb,
    this.tvdb,
    this.season,
    this.tvSeason,
    this.offset,
    this.tvOffset,
    this.imdb,
    this.mal,
    this.series,
  );
  final String? imdb;
  final int? mal;
  final bool series;
  final int tmdb, offset, tvOffset;
  final int? tvdb, season, tvSeason;

  EpisodeReference? episode(int n, int? sourceSeason, int? sourceEpisode) {
    if (season == null ||
        tvSeason == null ||
        tvSeason != sourceSeason ||
        sourceEpisode != n + tvOffset ||
        n + offset <= 0) {
      return null;
    }
    return (tmdb: tmdb, type: 'tv', season: season!, episode: n + offset);
  }
}

typedef _Links = Map<(int, String), _SeasonLink>;

class _SeasonIndex {
  _SeasonIndex(this.dio);
  final Dio dio;
  Future<_Links>? _links;
  DateTime? _expires;

  Future<_SeasonLink?> find(int id, String type, _Json? source) async {
    if (_expires?.isBefore(DateTime.now()) == true) _links = null;
    final links = await (_links ??= _load());
    final link = links[(id, type)];
    final tvdb = int.tryParse('${source?['thetvdb_id']}');
    if (tvdb != null && link?.tvdb != null && tvdb != link!.tvdb) return null;
    return link;
  }

  Future<_Links> _load() async {
    _expires = null;
    try {
      final response = await dio.get<String>(
        'https://raw.githubusercontent.com/Fribb/anime-lists/master/anime-list-mini.json',
        options: Options(
          responseType: ResponseType.plain,
          followRedirects: false,
        ),
      );
      final text = response.data;
      if (text == null || text.length > 12000000) {
        throw const FormatException('Index invalide');
      }
      final entries = await _readLinks(text);
      _expires = DateTime.now().add(const Duration(days: 1));
      return entries;
    } on Exception {
      _expires = DateTime.now().add(const Duration(minutes: 2));
      return const {};
    }
  }
}

Future<_Links> _readLinks(String source) => Isolate.run(() {
  final rows = jsonDecode(source);
  if (rows is! List) throw const FormatException('Index invalide');
  final links = <(int, String), _SeasonLink>{};
  final seen = <(int, String)>{};
  for (final row in rows.whereType<_Json>()) {
    final id = _positive(row['anilist_id']);
    final ids = row['themoviedb_id'];
    if (id == null || ids is! _Json) continue;
    final movies = ids['movie'];
    final type = movies == null ? 'tv' : 'movie';
    final tmdb = movies == null
        ? _positive(ids['tv'])
        : movies is List && movies.length == 1
        ? _positive(movies.single)
        : null;
    if (tmdb == null) continue;
    final key = (id, type);
    if (!seen.add(key)) {
      links.remove(key);
      continue;
    }
    final seasons = row['season'];
    final offsets = row['episode_offset'];
    if (seasons != null && seasons is! _Json ||
        offsets != null && offsets is! _Json) {
      continue;
    }
    final offset = offsets?['tmdb'] ?? 0;
    final tvOffset = offsets?['tvdb'] ?? 0;
    if (offset is! int || tvOffset is! int) continue;
    final imdb = row['imdb_id'];
    links[key] = _SeasonLink(
      tmdb,
      _positive(row['tvdb_id']),
      _positive(seasons?['tmdb']),
      _positive(seasons?['tvdb']),
      offset,
      tvOffset,
      imdb is List && imdb.length == 1 ? _text(imdb.single) : null,
      _positive(row['mal_id']),
      _seriesType(row['type']),
    );
  }
  return links;
});
