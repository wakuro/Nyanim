import 'entities/anime.dart';

enum SearchKind { all, series, movies }

// L’ordre des catégories est aussi celui des résultats. Le serveur connaît
// d’autres titres (anglais, japonais…) que les deux qu’il renvoie.
enum _Rank { exact, prefix, contains, typo, server }

final _accents = <String, String>{
  for (final group in [
    'aàáâäãåā',
    'cçćč',
    'eéèêëē',
    'iìíîïī',
    'nñń',
    'oòóôöõøō',
    'sšś',
    'uùúûüū',
    'yýÿ',
    'zžź',
  ])
    for (final letter in group.substring(1).split('')) letter: group[0],
  'œ': 'oe',
  'æ': 'ae',
  'ß': 'ss',
};
final _accented = RegExp('[${_accents.keys.join()}]');
final _combining = RegExp(r'[\u0300-\u036f]');
final _separator = RegExp(r'[^\p{L}\p{N}\p{M}]+', unicode: true);

String _normalize(String value) => value
    .toLowerCase()
    .replaceAll(_combining, '')
    .replaceAllMapped(_accented, (m) => _accents[m[0]]!)
    .replaceAll(_separator, ' ')
    .trim();

// Une insertion, suppression, substitution ou inversion adjacente. Le coût
// reste linéaire même pour un titre long collé dans le champ.
bool _oneEdit(String a, String b) {
  if ((a.length - b.length).abs() > 1) return false;
  if (a.length > b.length) return _oneEdit(b, a);
  var i = 0;
  while (i < a.length && a[i] == b[i]) {
    i++;
  }
  if (i == a.length) return true;
  if (a.length < b.length) return a.substring(i) == b.substring(i + 1);
  return a.substring(i + 1) == b.substring(i + 1) ||
      (i + 1 < a.length &&
          a[i] == b[i + 1] &&
          a[i + 1] == b[i] &&
          a.substring(i + 2) == b.substring(i + 2));
}

/// Limité à la session. Les titres sont les clés : une correction est
/// prise en compte même si l'identifiant de la fiche n'a pas changé.
class TitleIndex {
  final _words = <String, String>{};

  String normalize(String title) => _words[title] ?? _normalize(title);

  void prepare(Iterable<AnimeCard> cards) {
    for (final card in cards) {
      for (final title in [
        card.titleFr,
        card.canonicalTitle,
        card.titleRomaji,
        card.titleEnglish,
        card.titleNative,
      ].nonNulls) {
        _words.putIfAbsent(title, () => _normalize(title));
      }
    }
  }
}

class TitleSearch {
  TitleSearch(String query) : _term = _normalize(query).replaceAll(' ', '');

  final String _term;

  bool closeTitle(String value) {
    final other = _normalize(value).replaceAll(' ', '');
    if (_term == other) return true;
    // Un chiffre ajouté ou changé peut désigner une suite ou un film.
    final digits = RegExp(r'[^0-9]');
    return _term.length >= 4 &&
        _oneEdit(_term, other) &&
        _term.replaceAll(digits, '') == other.replaceAll(digits, '');
  }

  static List<String> words(String query) =>
      _normalize(query).split(' ').where((s) => s.length >= 3).toSet().toList();

  _Rank _rank(String words) {
    final compact = words.replaceAll(' ', '');
    if (_term.isEmpty) return _Rank.server;
    if (compact == _term) return _Rank.exact;
    if (compact.startsWith(_term)) return _Rank.prefix;
    if (compact.contains(_term)) return _Rank.contains;
    if (_term.length >= 4 &&
        (_oneEdit(_term, compact) ||
            words.split(' ').any((word) => _oneEdit(_term, word)))) {
      return _Rank.typo;
    }
    return _Rank.server;
  }

  bool matches(AnimeCard card) => [
    card.titleFr,
    card.canonicalTitle,
    card.titleRomaji,
    card.titleEnglish,
    card.titleNative,
  ].nonNulls.any((title) => _rank(_normalize(title)) != _Rank.server);

  List<SearchHit> results(
    Map<String, AnimeCard> cache,
    List<SearchHit> remote,
    SearchKind kind, {
    Set<String> catalogMatches = const {},
    TitleIndex? index,
  }) {
    final normalize = index?.normalize ?? _normalize;
    final buckets = [for (final _ in _Rank.values) <SearchHit>[]];
    final ids = <String>{};
    final tmdb = <(String, int)>{};
    String compartment(AnimeCard card) =>
        card.mediaType ?? (card.isMovie ? 'movie' : 'tv');
    final known = {
      for (final card in cache.values)
        if (card.tmdbId != null) (compartment(card), card.tmdbId!): card,
    };

    void add(AnimeCard? card, SearchHit? hit) {
      final mediaType = hit?.mediaType ?? compartment(card!);
      final format = hit?.isCatalogued == true
          ? hit!.kind
          : card?.kind ?? mediaType;
      final movie = isMovieKind(format);
      if (kind != SearchKind.all && movie != (kind == SearchKind.movies)) {
        return;
      }
      final id = hit?.animeId ?? card?.id;
      final tmdbId = hit?.tmdbId ?? card?.tmdbId;
      if (id == null && tmdbId == null) return;
      if (id != null && !ids.add(id)) return;
      if (tmdbId != null && !tmdb.add((mediaType, tmdbId))) return;

      final title =
          [
            card?.titleFr,
            hit?.title,
            card?.displayTitle,
            card?.canonicalTitle,
            hit?.titleRomaji,
          ].nonNulls.firstWhere(
            (title) => title.trim().isNotEmpty,
            orElse: () => 'Sans titre',
          );
      final primary = normalize(title);
      var rank = _rank(primary);
      String? alias;
      var aliasRank = _Rank.server;
      for (final other in {
        hit?.matchedTitle,
        hit?.titleRomaji,
        card?.titleRomaji,
        card?.canonicalTitle,
        card?.titleEnglish,
        card?.titleNative,
        hit?.title,
      }.nonNulls) {
        if (other == title) continue;
        final words = normalize(other);
        if (words.isEmpty || words == primary) continue;
        final score = _rank(words);
        if (alias == null || score.index < aliasRank.index) {
          alias = other;
          aliasRank = score;
        }
      }
      if (aliasRank.index < rank.index) rank = aliasRank;
      // L’index du serveur connaît aussi des alias absents des vignettes.
      if (hit == null && rank == _Rank.server && !catalogMatches.contains(id)) {
        return;
      }
      buckets[rank.index].add(
        SearchHit(
          animeId: id,
          tmdbId: tmdbId,
          mediaType: mediaType,
          kind: movie ? 'movie' : format,
          title: title,
          titleRomaji: alias,
          status: hit?.status ?? card?.status,
          year: hit?.year ?? card?.seasonYear,
          coverImageUrl: hit?.coverImageUrl ?? card?.coverImageUrl,
          bannerImageUrl: hit?.bannerImageUrl ?? card?.bannerImageUrl,
          logoImageUrl: hit?.logoImageUrl ?? card?.logoImageUrl,
          colorHex: hit?.colorHex ?? card?.colorHex,
          averageScore: hit?.averageScore ?? card?.averageScore,
        ),
      );
    }

    // Une fiche déjà cataloguée évite l’import. À score égal, conserver
    // l’ordre du serveur, puis compléter avec les autres titres en cache.
    for (final hit in remote.where((h) => h.isCatalogued)) {
      add(cache[hit.animeId], hit);
    }
    for (final hit in remote.where((h) => !h.isCatalogued)) {
      add(known[(hit.mediaType, hit.tmdbId)], hit);
    }
    for (final card in cache.values) {
      add(card, null);
    }
    return buckets.expand((bucket) => bucket).take(24).toList();
  }
}
