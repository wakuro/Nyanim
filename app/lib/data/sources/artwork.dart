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
    this.pixels = 0,
    this.uhd = false,
    this.verified = false,
  });
  final String? title, synopsis, banner, logo;
  final int pixels;
  final bool uhd, verified;
}

/// Les demandes en vol sont partagées mais une erreur est relançable.
class _Recent<K, V> {
  _Recent(this.limit);
  final int limit;
  final _pending = <K, Future<V>>{};
  final _cache = <K, ({DateTime at, V value})>{};

  Future<V> read(K key, Future<V> Function() load) {
    final old = _cache[key];
    if (old != null &&
        DateTime.now().difference(old.at) < const Duration(minutes: 15)) {
      return Future.value(old.value);
    }
    return _pending.putIfAbsent(key, () async {
      try {
        final value = await load();
        _cache.remove(key);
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
  final url = _text(value);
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
  return segments.length == 4 &&
      segments.first == parts[1] &&
      (segments[1] == parts[2] || segments[1].startsWith('${parts[2]}-')) &&
      !segments[1].contains('/') &&
      segments[2] == parts[3] &&
      segments[3] == parts[4];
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
    doc.documentElement?.attributes['lang']?.split('-').first == 'fr';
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

// Analyse HTML hors de l’isolate graphique, sans capturer le client réseau.
Future<PublicArtwork> _parseArtwork(
  String source,
  String path,
  PublicArtwork fallback,
) => Isolate.run(() {
  final doc = _verified(source, path);
  String? meta(String name) => _fr(doc)
      ? _text(
          doc.querySelector('meta[property="og:$name"]')?.attributes['content'],
        )
      : null;
  var pixels = 0;
  var language = -1;
  var uhd = false;
  var banner = fallback.banner;
  for (final element in doc.querySelectorAll('[data-image-kind="backdrop"]')) {
    final a = element.attributes;
    final url = a['data-image-url'] ?? '';
    final w = int.tryParse(a['data-image-width'] ?? '') ?? 0;
    final h = int.tryParse(a['data-image-height'] ?? '') ?? 0;
    if (!RegExp(
          r'^https://image\.tmdb\.org/t/p/original/[\w-]+\.(?:jpg|jpeg|png|webp)$',
        ).hasMatch(url) ||
        w <= h ||
        h <= 0 ||
        w > 16384 ||
        w / h > 2.5) {
      continue;
    }
    final native = w >= 3840 && h >= 2160;
    final lang = switch (a['data-language']?.split('-').first) {
      'xx' => 2,
      'fr' => 1,
      _ => 0,
    };
    if (uhd && !native) continue;
    if (uhd == native &&
        (w * h < pixels || (w * h == pixels && lang <= language))) {
      continue;
    }
    banner = url;
    pixels = w * h;
    language = lang;
    uhd = native;
  }
  return PublicArtwork(
    title: meta('title') ?? fallback.title,
    synopsis: _description(meta('description')),
    banner: banner,
    logo: fallback.logo,
    pixels: pixels,
    uhd: uhd,
    verified: _fr(doc),
  );
});

Future<Map<int, EpisodeText>> _parseSeason(String source, String path) =>
    Isolate.run(() {
      final doc = _verified(source, path);
      final result = <int, EpisodeText>{};
      if (!_fr(doc)) return result;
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
        final src = card.querySelector('img.backdrop')?.attributes['src'] ?? '';
        final file = RegExp(
          r'^https://media\.themoviedb\.org/t/p/\w+/([\w-]+\.jpg)$',
        ).firstMatch(src)?[1];
        result[number] = (
          title: _text(card.querySelector('h3 a')?.text),
          synopsis: _description(card.querySelector('.overview p')?.text),
          image: file == null ? null : 'https://image.tmdb.org/t/p/w780/$file',
        );
      }
      return result;
    });
