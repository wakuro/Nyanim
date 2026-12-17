part of 'metadata.dart';

/// Identité d’un fichier, quelle que soit la taille CDN déjà en cache.
String artworkFileKey(String url) =>
    _stillFile.hasMatch(url) ? _still(url)! : url;

/// FR et sans texte forment un même groupe. La définition est toujours celle
/// de l’original annoncé par la galerie, jamais celle du palier CDN demandé.
int compareArtwork(AnimeArtwork a, AnimeArtwork b) {
  int group(AnimeArtwork i) => switch (_language(i.lang)) {
    'fr' || 'xx' || null || '' => 0,
    _ => 1,
  };
  final language = group(a).compareTo(group(b));
  if (language != 0) return language;
  int area(AnimeArtwork i) => (i.width ?? 0) * (i.height ?? 0);
  return area(b).compareTo(area(a));
}

extension _ManualArtwork on MetadataClient {
  Future<List<AnimeArtwork>> _choices(
    String id,
    bool? movie,
    String? episodeId,
  ) async {
    final key = RegExp(r'^(anilist|tmdb:movie|tmdb:tv):([1-9]\d*)$')
        .firstMatch(id);
    if (key == null) return const [];
    final episode = episodeId == null
        ? null
        : RegExp('^$id:s([1-9]\\d*):e([1-9]\\d*)\$').firstMatch(episodeId);
    if (episodeId != null && episode == null) return const [];
    var number = int.parse(key[2]!);
    _Json? body;
    _Match? match;
    EpisodeReference? ref;
    final String type;
    if (key[1] == 'anilist') {
      try {
        body = await _mapping(key[2]!);
      } on DioException {
        if (movie == null) return const [];
      }
      final mapped = body?['mappings']['type'];
      type = (movie ?? mapped == 'MOVIE') ? 'movie' : 'tv';
      if (body != null &&
          !(type == 'movie' ? mapped == 'MOVIE' : _seriesType(mapped))) {
        return const [];
      }
      match = await _resolve(number, type, body);
      if (match == null) return const [];
      number = match.number;
      // Pour un choix persistant, le seul couple titre/année ne suffit pas.
      // Sans lien typé de l’index, exiger le même identifiant IMDb.
      if (match.link == null) {
        final expected = _text(body?['mappings']['imdb_id']);
        if (expected == null ||
            (await _identity(type, number))?.imdb != expected) {
          return const [];
        }
      }
      if (episode != null) {
        if (episode[1] != '1') return const [];
        final row = body?['episodes']?[episode[2]];
        if (row is _Json && _sameShow(row, body!['mappings'])) {
          ref = match.episode(int.parse(episode[2]!), row);
        }
      }
    } else {
      type = key[1]!.substring(5);
      if (movie != null && movie != (type == 'movie') ||
          !await isAnimation(id)) {
        return const [];
      }
      if (episode != null) {
        ref = (
          tmdb: number,
          type: type,
          season: int.parse(episode[1]!),
          episode: int.parse(episode[2]!),
        );
      }
    }
    final grouped = match?.grouped != null || (match?.link?.offset ?? 0) > 0;
    final (:images, :season, :excluded) = _mappedArtwork(
      body,
      type,
      match?.link,
      grouped: grouped,
      strict: true,
    );
    final base = '/$type/$number';
    final root = season == null ? base : '$base/season/$season';
    final galleries = await Future.wait([
      _variants('$base/images/backdrops', 'backdrop', season),
      if (episode == null) ...[
        if (!grouped) _variants('$root/images/posters', 'poster', season),
        _variants('$base/images/logos', 'logo', season),
      ] else if (type == 'tv' && ref != null)
        _variants(
          '$base/season/${ref.season}/episode/${ref.episode}/images/backdrops',
          'still',
          ref.season,
        ),
    ]);
    images.addAll(galleries.expand((g) => g));
    excluded.addAll(images.where((i) => i.kind != 'logo').map((i) => i.url));
    final choices = <AnimeArtwork>[];
    for (final i in images) {
      if (episode != null && i.kind != 'backdrop' && i.kind != 'still') {
        continue;
      }
      if (i.width > 16384 || i.height > 16384 || i.width < 0 || i.height < 0) {
        continue;
      }
      final valid = switch (i.kind) {
        'poster' =>
          i.pixels == 0 || i.width < i.height && i.height <= i.width * 2.5,
        'backdrop' || 'still' =>
          i.pixels == 0 || i.width > i.height && i.width <= i.height * 2.5,
        'logo' => !excluded.contains(i.url),
        _ => false,
      };
      if (!valid) continue;
      final size = i.kind == 'poster' ? 'w342' : 'w500';
      choices.add(
        AnimeArtwork(
          kind: i.kind,
          path: i.url,
          fullUrl: i.url,
          thumbUrl: i.tmdb
              ? i.url.replaceFirst('/original/', '/$size/')
              : i.url,
          width: _positive(i.width),
          height: _positive(i.height),
          lang: i.language == 'xx' ? null : i.language,
        ),
      );
    }
    choices.sort(compareArtwork);
    final seen = <String>{};
    return choices.where((i) => seen.add(i.path)).toList();
  }

  Future<List<_Visual>> _variants(String path, String kind, int? season) async {
    Future<_Gallery?> page([String? language]) async {
      try {
        return await _galleries.read(
          (path, season, language),
          () => _pages.withResource(
            () async => _gallery(
              await _page(path, imageLanguage: language),
              path,
              season,
            ),
          ),
        );
      } on Exception {
        return null;
      }
    }

    final first = await page();
    if (first == null) return const [];
    final expected = kind == 'still' ? 'backdrop' : kind;
    final present = first.images
        .where((i) => i.kind == expected)
        .map((i) => i.language)
        .toSet();
    // Ne charger que les filtres annoncés par la page vérifiée, avec deux
    // langues de repli au plus. Les erreurs restent propres à chaque page.
    final more = await Future.wait([
      for (final lang in const ['fr', 'xx', 'en', 'ja'])
        if (first.alternatives.contains(lang) && !present.contains(lang))
          page(lang),
    ]);
    return [
      for (final gallery in [first, ...more.whereType<_Gallery>()])
        for (final i in gallery.images)
          if (i.kind == expected)
            _Visual(kind, i.url, i.language, i.width, i.height),
    ];
  }
}
