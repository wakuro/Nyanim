part of 'metadata.dart';

typedef EpisodeClip = ({
  String? title,
  String? image,
  EpisodeReference? reference,
});
typedef EpisodeText = ({String? title, String? synopsis, String? image});

class PublicArtwork {
  const PublicArtwork({
    this.title,
    this.synopsis,
    this.banner,
    this.logo,
    this.poster,
    this.posterWidth = 0,
    this.posterHeight = 0,
    this.posterHD = false,
    this.pixels = 0,
    this.uhd = false,
    this.verified = false,
  });
  final String? title, synopsis, banner, logo, poster;
  final int pixels, posterWidth, posterHeight;
  final bool uhd, verified, posterHD;
}

/// Les demandes en vol sont partagées mais une erreur est relançable.
class _Recent<K, V> {
  _Recent(this.limit, {this.cacheable, this.ttl = const Duration(minutes: 15)});
  final int limit;
  final Duration ttl;
  final bool Function(V)? cacheable;
  final _pending = <K, Future<V>>{};
  final _cache = <K, ({DateTime at, V value})>{};

  Future<V> read(K key, Future<V> Function() load) {
    final old = _cache.remove(key);
    if (old != null && DateTime.now().difference(old.at) < ttl) {
      _cache[key] = old;
      return Future.value(old.value);
    }
    return _pending.putIfAbsent(key, () async {
      try {
        final value = await Future.sync(load);
        if (limit == 0 || cacheable?.call(value) == false) return value;
        _cache[key] = (at: DateTime.now(), value: value);
        if (_cache.length > limit) _cache.remove(_cache.keys.first);
        return value;
      } finally {
        _pending.remove(key);
      }
    });
  }
}

String? _tvdb(dynamic value) {
  final url = _text(value)?.replaceFirst(RegExp(r'^http://'), 'https://');
  return url != null &&
          RegExp(
            r'^https://artworks\.thetvdb\.com/banners/[\w./-]+\.(jpg|jpeg|png|webp)$',
          ).hasMatch(url)
      ? url
      : null;
}

const _redirects = {301, 302, 307, 308};

/// TMDB ajoute parfois un slug au numéro. Le domaine, le type, l'identifiant
/// complet et la sous-page doivent tous rester ceux de la demande d'origine.
bool _samePage(Uri? uri, String path) {
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.authority != 'www.themoviedb.org') {
    return false;
  }
  final parts = path.split('/');
  final segments = uri.pathSegments;
  return segments.length == parts.length - 1 &&
      segments.first == parts[1] &&
      (segments[1] == parts[2] || segments[1].startsWith('${parts[2]}-')) &&
      segments.skip(2).join('/') == parts.skip(3).join('/') &&
      !segments.any((s) => s.contains('/'));
}

Document _verified(String source, String path) {
  final doc = html.parse(source);
  final canonical = doc
      .querySelector('link[rel="canonical"]')
      ?.attributes['href'];
  if (!_samePage(Uri.tryParse(canonical ?? ''), path)) {
    throw const FormatException('Fiche TMDB inattendue');
  }
  return doc;
}

bool _fr(Document doc) =>
    _language(doc.documentElement?.attributes['lang']) == 'fr';

String? _frenchMeta(Document doc, String name) => _fr(doc)
    ? _text(
        doc.querySelector('meta[property="og:$name"]')?.attributes['content'],
      )
    : null;

String? _frenchSynopsis(Document doc) =>
    frenchEpisodeSummary(_description(_frenchMeta(doc, 'description')));

String? _description(String? text) {
  final value = _text(text);
  if (value == null ||
      value.startsWith('Get more information about ') ||
      value.startsWith('We don\'t have an overview') ||
      value.startsWith('Nous ne disposons pas de synopsis')) {
    return null;
  }
  return value;
}

bool _sameShow(_Json row, _Json map) =>
    row['tvdbShowId'] == null ||
    map['thetvdb_id'] == null ||
    '${row['tvdbShowId']}' == '${map['thetvdb_id']}';

class _Visual {
  const _Visual(
    this.kind,
    this.url,
    this.language,
    this.width,
    this.height, {
    this.tmdb = true,
  });
  final String kind, url;
  final String? language;
  final int width, height;
  final bool tmdb;
  int get pixels => width * height;
  bool get uhd => width >= 3840 && height >= 2160;
  bool detailed(int target) => width >= target && height >= target * 1.4;
  int get neutral => language == 'xx'
      ? 2
      : language == 'fr'
      ? 1
      : 0;

  bool betterPoster(_Visual? current, int target) {
    if (tmdb && (width <= 0 || height <= width || height > 2.5 * width)) {
      return false;
    }
    if (current == null) return true;
    final fr = language == 'fr' && detailed(target);
    final currentFr = current.language == 'fr' && current.detailed(target);
    if (fr != currentFr) return fr;
    return pixels > current.pixels;
  }

  bool betterBanner(_Visual? current) {
    if (tmdb && (height <= 0 || width <= height || width > 2.5 * height)) {
      return false;
    }
    if (current == null) return true;
    if (uhd != current.uhd) return uhd;
    if (pixels != current.pixels) return pixels > current.pixels;
    return neutral > current.neutral;
  }
}

typedef _Gallery = ({
  String? title,
  String? synopsis,
  bool french,
  List<_Visual> images,
  List<String> alternatives,
});
final _tmdbFile = RegExp(
  r'^https://image\.tmdb\.org/t/p/original/[\w-]+\.(?:jpg|jpeg|png|webp)$',
);

String? _language(String? value) =>
    value?.toLowerCase().split(RegExp('[-_]')).first;

const _latin = ['en', 'es', 'pt', 'it', 'de', 'nl', 'pl', 'tr'];
int _logoLanguage(String? language) => language == 'fr'
    ? 3
    : _latin.contains(language)
    ? 2
    : language == 'ja'
    ? 1
    : 0;

// Analyse HTML hors de l’isolate graphique, sans capturer le client réseau.
Future<_Gallery> _gallery(String source, String path, int? season) =>
    Isolate.run(() {
      final doc = _verified(source, path);
      final images = <_Visual>[];
      final parts = path.split('/');
      final type = parts[1];
      final id = parts[2];
      for (final element in doc.querySelectorAll('[data-image-kind]')) {
        final a = element.attributes;
        final kind = a['data-image-kind']!;
        final url = a['data-image-url'] ?? '';
        final taggedSeason = a['data-season-number'] ?? a['data-season'];
        final taggedEpisode = a['data-episode-number'] ?? a['data-episode'];
        final taggedId = a['data-tmdb-id'] ?? a['data-media-id'];
        final taggedType = a['data-media-type']?.toLowerCase();
        if (!_tmdbFile.hasMatch(url) ||
            (taggedEpisode != null &&
                (parts.elementAtOrNull(5) != 'episode' ||
                    parts.elementAtOrNull(6) != taggedEpisode)) ||
            (taggedSeason != null &&
                (season == null || int.tryParse(taggedSeason) != season)) ||
            (taggedId != null && taggedId != id) ||
            (taggedType != null &&
                taggedType != type &&
                !(type == 'tv' && taggedType == 'tvseries'))) {
          continue;
        }
        final w = int.tryParse(a['data-image-width'] ?? '') ?? 0;
        final h = int.tryParse(a['data-image-height'] ?? '') ?? 0;
        images.add(
          _Visual(
            kind == 'title_logo' ? 'logo' : kind,
            url,
            _language(a['data-language']),
            w,
            h,
          ),
        );
      }
      return (
        title: _frenchMeta(doc, 'title'),
        synopsis: _frenchSynopsis(doc),
        french: _fr(doc),
        images: images,
        alternatives: const ['fr', 'xx', ..._latin, 'ja']
            .where((lang) => doc.getElementById('image_language_$lang') != null)
            .toList(),
      );
    });

({int? season, List<_Visual> images, Set<String> excluded}) _mappedArtwork(
  _Json? body,
  String type,
  _SeasonLink? link, {
  required bool grouped,
  bool strict = false,
}) {
  final map = body?['mappings'] as _Json? ?? const {};
  final rows = body?['episodes'];
  final episodes = rows is _Json
      ? rows.values.whereType<_Json>()
      : const <_Json>[];
  final seasons = {
    for (final row in episodes)
      if (_sameShow(row, map)) ?_positive(row['seasonNumber']),
  };
  final tvSeason = seasons.length == 1 ? seasons.single : null;
  final season = type != 'tv'
      ? null
      : link == null
      ? tvSeason
      : link.season;
  final images = <_Visual>[];
  final excluded = {for (final row in episodes) ?_tvdb(row['image'])};
  final source = body?['images'];
  if (source is List) {
    for (final row in source.whereType<_Json>()) {
      final url = _tvdb(row['url']);
      if (url == null || !_sameShow(row, map)) continue;
      final owner = RegExp(r'/(series|movies?)/(\d+)/').firstMatch(url);
      if (strict &&
          (owner == null ||
              map['thetvdb_id'] == null ||
              excluded.contains(url))) {
        continue;
      }
      // Les films classés en spéciaux héritent parfois de toutes les
      // images de la série mère, y compris les anciennes URL sans /v4/.
      if (type == 'movie' && (owner == null || map['thetvdb_id'] == null)) {
        continue;
      }
      if (owner != null &&
          ((owner[1] == 'series') != (type == 'tv') ||
              (map['thetvdb_id'] != null &&
                  owner[2] != '${map['thetvdb_id']}'))) {
        continue;
      }
      if (row['seasonNumber'] != null && row['seasonNumber'] != tvSeason) {
        continue;
      }
      final kind = switch (row['coverType']) {
        'Clearlogo' when owner != null && url.contains('/clearlogo/') => 'logo',
        'Fanart' => 'backdrop',
        'Poster' => 'poster',
        _ => 'other',
      };
      if (grouped && kind == 'poster' && row['seasonNumber'] == null) {
        continue;
      }
      images.add(
        _Visual(
          kind,
          url,
          _language(_text(row['language'])),
          _positive(row['width']) ?? 0,
          _positive(row['height']) ?? 0,
          tmdb: false,
        ),
      );
    }
  }
  return (season: season, images: images, excluded: excluded);
}

extension _ArtworkLookup on MetadataClient {
  Future<PublicArtwork> _collectArtwork(
    _Json? body,
    String type,
    int number,
    _SeasonLink? link,
    int target, {
    required bool grouped,
  }) async {
    final (:season, :images, :excluded) = _mappedArtwork(
      body,
      type,
      link,
      grouped: grouped,
    );
    final base = '/$type/$number';
    var incomplete = false;
    var invalidPage = false;
    Future<_Gallery?> load(String path, {String? language}) async {
      try {
        final page = await _gallery(
          await _page(path, imageLanguage: language),
          path,
          season,
        );
        images.addAll(page.images);
        return page;
      } on FormatException {
        invalidPage = true;
        incomplete = true;
        return null;
      } on DioException {
        incomplete = true;
        return null;
      }
    }

    var main = number > 0 ? await load('$base/images/backdrops') : null;
    var alternatives = const <String>[];
    // Une panne de réseau est locale à la galerie. En revanche, ne pas
    // poursuivre si l’identité de la fiche ou la redirection est incohérente.
    if (number > 0 && !invalidPage) {
      final posterRoot = season == null ? base : '$base/season/$season';
      final paths = ['$posterRoot/images/posters', '$base/images/logos'];
      final galleries = await Future.wait([
        if (!grouped) load(paths.first) else Future<_Gallery?>.value(),
        load(paths.last),
      ]);
      main ??= galleries.last ?? (season == null ? galleries.first : null);
      // TMDB filtre parfois la galerie par langue côté serveur.
      if (galleries.first?.alternatives
              .where((l) => l != 'fr' && l != 'xx')
              .firstOrNull
          case final lang?) {
        if (!images.any((i) => i.kind == 'poster' && i.detailed(target))) {
          await load(paths.first, language: lang);
        }
      }
      alternatives =
          galleries.last?.alternatives
              .where((l) => l != 'fr' && l != 'xx')
              .toList() ??
          const [];
    }
    _Visual? poster, banner;
    for (final i in images) {
      if (i.kind == 'logo') continue;
      excluded.add(i.url);
      if (i.width > 16384 || i.height > 16384) continue;
      if (i.kind == 'poster' && i.betterPoster(poster, target)) poster = i;
      if (i.kind == 'backdrop' && i.betterBanner(banner)) banner = i;
    }
    // Une variante internationale peut être masquée par le filtre de langue
    // de TMDB. Si le fichier est illisible, essayer la langue suivante.
    String? logo;
    final logos = images.where((i) => i.kind == 'logo');
    for (final priority in [3, 2, 1, 0]) {
      final local = logos.where((i) => _logoLanguage(i.language) == priority);
      logo = await _bestLogo(
        _dio,
        local.toList(),
        excluded,
        () => incomplete = true,
      );
      if (logo != null) break;
      for (final lang
          in alternatives.where((l) => _logoLanguage(l) == priority).take(2)) {
        if (local.any((i) => i.language == lang)) continue;
        final page = await load('$base/images/logos', language: lang);
        if (page == null) continue;
        excluded.addAll(
          page.images.where((i) => i.kind != 'logo').map((i) => i.url),
        );
        logo = await _bestLogo(
          _dio,
          page.images.where((i) => i.language == lang).toList(),
          excluded,
          () => incomplete = true,
        );
        if (logo != null) break;
      }
      if (logo != null) break;
    }
    // La fiche déjà vérifiée peut être traduite alors que sa galerie ne l'est pas.
    final identity = number > 0 && !invalidPage
        ? await _identity(type, number)
        : null;
    final title = identity?.titleFr ?? main?.title;
    final french = _text(body?['titles']?['fr']);
    final english = _text(body?['titles']?['en']);
    return PublicArtwork(
      title: title == english && french != null ? french : title ?? french,
      synopsis: identity?.synopsisFr ?? main?.synopsis,
      banner: banner?.url,
      pixels: banner?.pixels ?? 0,
      uhd: banner?.uhd ?? false,
      poster: poster?.url,
      posterWidth: poster?.width ?? 0,
      posterHeight: poster?.height ?? 0,
      posterHD: poster?.detailed(target) ?? false,
      logo: logo,
      verified: main?.french == true && !incomplete,
    );
  }
}

final _stillFile = RegExp(
  r'^https?://(?:media\.themoviedb\.org|image\.tmdb\.org)/t/p/\w+/([\w-]+\.(?:jpg|jpeg|png|webp))$',
);

String? _still(String? source) {
  for (final candidate in source?.split(',') ?? const <String>[]) {
    final file = _stillFile.firstMatch(candidate.trim().split(' ').first)?[1];
    if (file != null) return 'https://image.tmdb.org/t/p/original/$file';
  }
  return null;
}

Future<Map<int, EpisodeText>> _parseSeason(String source, String path) =>
    Isolate.run(() {
      final doc = _verified(source, path);
      final result = <int, EpisodeText>{};
      final french = _fr(doc);
      for (final card in doc.querySelectorAll('.card[data-url]')) {
        final url = Uri.tryParse(card.attributes['data-url']!);
        final number = int.tryParse(url?.pathSegments.lastOrNull ?? '');
        if (number == null ||
            url == null ||
            url.hasAuthority ||
            url.hasScheme ||
            number <= 0 ||
            !_samePage(
              Uri.https(
                'www.themoviedb.org',
                url.pathSegments.take(4).join('/'),
              ),
              path,
            ) ||
            url.pathSegments.length != 6 ||
            url.pathSegments[4] != 'episode') {
          continue;
        }
        final image = card.querySelector('img.backdrop')?.attributes;
        final title = card.querySelector('h3 a');
        final paragraph = card.querySelector('.overview p');
        bool translated(Element? node) {
          while (node != null && !node.attributes.containsKey('lang')) {
            node = node.parent;
          }
          return french && _language(node?.attributes['lang']) == 'fr';
        }

        result[number] = (
          title: translated(title) ? _text(title?.text) : null,
          synopsis: translated(paragraph)
              ? frenchEpisodeSummary(_description(paragraph?.text))
              : null,
          image:
              _still(image?['src']) ??
              _still(image?['data-src']) ??
              _still(image?['srcset']),
        );
      }
      return result;
    });
