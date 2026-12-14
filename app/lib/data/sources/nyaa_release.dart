part of 'nyaa.dart';

final _separators = RegExp(r'[^\p{L}\p{N}]', unicode: true);
String _key(String s) => s.toLowerCase().replaceAll(_separators, '');

RegExp _pattern(String pattern) => RegExp(pattern, caseSensitive: false);

final _hash = RegExp(r'^[a-f0-9]{40}$');
final _prefix = RegExp(r'^\[([^\]]+)\]\s*((?:\[[^\]]+\]\s*)*)');
final _suffix = _pattern(r'-([a-z][\w-]{1,40})\s*(?=\(|\.(?:mkv|mp4)$|$)');
final _discImage = _pattern(r'\b(?:bdmv|dvdiso|dvd9|bdiso)\b|\.iso\b');
final _technical = _pattern(
  r'\b(?:\d{3,4}p|\d{3,4}x\d{3,4}|4k|uhd|web[- ]?dl|webrip|bd(?:rip)?|bluray|'
  r'vostfr|subfrench|truefrench|french|vf[fq]?|multi|vosta|batch|complete|'
  r'hevc|av1|x26[45]|aac|flac|uncensored|repack)\b',
);
final _season = _pattern(
  r'\b(?:s(?:eason|aison)?\s*(\d{1,2})|(\d{1,2})(?:st|nd|rd|th) season)(?=\b|e\d)',
);
final _year = RegExp(r'\b(19\d\d|20\d\d)\b');
final _number = _pattern(
  r'(?:\b(?:episodes?|ep?)\s*|[\[(]\s*|\s+[-–—]\s*|\s+(?!\d+\s+[-–—]\s+\d))(\d{1,5})(?:v\d+)?\b'
  r'(?:\s*[-–—~]\s*(?:s(\d{1,2})e|ep?)?(\d{1,5})(?:v\d+)?\b)?',
);
final _invalidTail = _pattern(
  r'^\s*(?:\.\d|[-–—~+/,&]\s*(?:s\d+e|ep?)?\d)|\b(?:part|cour|ova|oav|special|movie|trailer|extras?|ncop|nced|vol|disc|sample)\d*\b',
);
final _edges = RegExp(r'[\s\[\]().–—-]+$');
final _resolution = _pattern(
  r'(?:\b|\d{3,4}x)(2160|1440|1080|900|720|576|540|480|360)p?\b|\b(?:4k|uhd)\b',
);

class _Release {
  _Release({
    required this.raw,
    required this.title,
    required this.hash,
    required this.group,
    required this.fromUploader,
    required this.season,
    required this.first,
    required this.last,
    required this.year,
    required this.seeders,
    required this.leechers,
    required this.size,
    required this.tags,
    required this.aliases,
  });

  final String raw, title, hash, tags;
  final String? group;
  final bool fromUploader;
  final int? season, first, last, year;
  final int seeders, leechers, size;
  final Set<String> aliases;
  bool get batch => last != null || (season != null && first == null);

  static _Release? parse(XmlElement item, String? uploader) {
    String field(String key) =>
        item.getElement(key, namespaceUri: '*')?.innerText.trim() ?? '';
    final hash = field('infoHash').toLowerCase();
    final raw = field('title');
    if (!_hash.hasMatch(hash) ||
        raw.isEmpty ||
        raw.length > 1024 ||
        _discImage.hasMatch(raw)) {
      return null;
    }
    final prefix = _prefix.firstMatch(raw);
    final group = prefix?[1] ?? _suffix.firstMatch(raw)?[1] ?? uploader;
    final body = raw
        .substring(prefix?.end ?? 0)
        .replaceAll('_', ' ')
        .replaceAll(RegExp(r'(?<!\d)\.|\.(?!\d)'), ' ');
    // Couper les tags avant de lire les chiffres : ni résolution, ni codec,
    // ni saison citée dans un synonyme ne désignent l'épisode.
    final head = body.substring(
      0,
      _technical.firstMatch(body)?.start ?? body.length,
    );
    final marker = _season.firstMatch(head);
    final season = int.tryParse(marker?[1] ?? marker?[2] ?? '');
    final tail = marker == null ? head : ' ${head.substring(marker.end)}';
    final number = _number
        .allMatches(tail)
        .where(
          (m) => !_year.hasMatch(m[1]!) || m[0]!.toLowerCase().contains('e'),
        )
        .lastOrNull;
    final first = int.tryParse(number?[1] ?? '');
    final last = int.tryParse(number?[3] ?? '');
    if (number?[2] != null && int.parse(number![2]!) != season) return null;
    if (last != null && (first == null || first >= last)) return null;
    if (marker != null || number != null) {
      if (_invalidTail.hasMatch(tail.substring(number?.end ?? 0))) return null;
      if (marker != null &&
          number != null &&
          _key(tail.substring(0, number.start)).isNotEmpty) {
        return null;
      }
      if (season != null && first == null && _key(tail).isNotEmpty) return null;
    } else if (_pattern(r'\b(batch|complete)\b').hasMatch(body)) {
      return null;
    }
    var title = head
        .substring(0, marker?.start ?? number?.start ?? head.length)
        .replaceFirst(_edges, '');
    final date = _year.allMatches(title).lastOrNull;
    final year = date != null && date.end == title.length && date.start > 0
        ? int.parse(date[1]!)
        : null;
    if (year != null) {
      title = title.substring(0, date!.start).replaceFirst(_edges, '');
    }
    final alias = RegExp(r'\s+\(([^()]+)$').firstMatch(title);
    if (alias != null) title = title.substring(0, alias.start);
    title = title.trim();
    if (_key(title).isEmpty) return null;
    final tags = '${prefix?[2] ?? ''} ${body.substring(head.length)}'
        .toLowerCase();
    final aliases = {_key(title), if (alias != null) _key(alias[1]!)};
    // Le dernier bloc Tsundere-Raws contient aussi les titres romaji.
    final synonyms = RegExp(r'\(([^()]*)\)\s*$')
        .firstMatch(tags.replaceAll(_pattern(r'\(tv\)'), ''))?[1];
    if (synonyms != null) {
      for (final name in synonyms.split(',')) {
        if (_technical.hasMatch(name)) continue;
        final hint = _season.firstMatch(name);
        if (hint == null || int.parse(hint[1] ?? hint[2]!) == season) {
          aliases.add(_key(name.substring(0, hint?.start ?? name.length)));
        }
      }
    }
    return _Release(
      raw: raw,
      title: title,
      hash: hash,
      group: group,
      fromUploader: uploader != null,
      first: first,
      last: last,
      season: season,
      year: year,
      tags: tags,
      aliases: aliases,
      seeders: int.tryParse(field('seeders')) ?? 0,
      leechers: int.tryParse(field('leechers')) ?? 0,
      size: _bytes(field('size')),
    );
  }

  bool matches(
    Set<String> titles,
    int targetSeason,
    int episode,
    int? absolute,
    bool movie,
    int? expectedYear,
  ) {
    if (!aliases.any(titles.contains)) return false;
    if (movie) {
      return season == null &&
          first == null &&
          (year == null || expectedYear == null || year == expectedYear);
    }
    if (season != null && season != targetSeason) return false;
    if (first == null) return season != null && season! > 0 && episode > 0;
    final wanted = season == null ? absolute : episode;
    return wanted != null && wanted >= first! && wanted <= (last ?? first!);
  }

  late final resolution = switch (_resolution.firstMatch(tags)) {
    null => 'unknown',
    final match => '${match[1] ?? '2160'}p',
  };
  late final video = _tag(tags, {
    r'\b(?:hevc|[xh][. ]?265)\b': 'h265',
    r'\b(?:avc|[xh][. ]?264)\b': 'h264',
    r'\bav1\b': 'av1',
    r'\bvp9\b': 'vp9',
  });
  late final language = _language(tags);

  EpisodeSource source() {
    final audio = switch (language) {
      'multi' => const ['ja', 'fr'],
      'vf' => const ['fr'],
      'vostfr' => const ['ja'],
      _ => const <String>[],
    };
    return EpisodeSource(
      id: 'nyaa:$hash',
      infoHash: hash,
      magnetUri:
          'magnet:?xt=urn:btih:$hash&dn=${Uri.encodeComponent(raw)}'
          '&tr=udp%3A%2F%2Ftracker.opentrackr.org%3A1337%2Fannounce'
          '&tr=udp%3A%2F%2Fopen.stealth.si%3A80%2Fannounce',
      resolution: resolution,
      videoCodec: video,
      audioCodec: _tag(tags, {
        r'\baac': 'aac',
        r'\b(?:ddp|e-?ac-?3)': 'eac3',
        r'\bac-?3': 'ac3',
        r'\bflac': 'flac',
        r'\bopus': 'opus',
      }),
      languageKind: language,
      audioLangs: audio,
      subLangs: switch (language) {
        'multi' || 'vostfr' => const ['fr'],
        _ => const [],
      },
      sourcePlatform: 'nyaa',
      releaseGroup: group,
      sizeBytes: size,
      seeders: seeders,
      leechers: leechers,
      flags: [
        if (batch) 'batch',
        if (RegExp(r'\bmulti\b').hasMatch(tags)) 'multilingual',
      ],
      supportsInlineLanguageSwitch: audio.length > 1,
      swarmHealth: switch (seeders) {
        >= 50 => 'excellent',
        >= 15 => 'good',
        >= 5 => 'fair',
        _ => 'poor',
      },
    );
  }
}

String _language(String tags) {
  final frenchSubs = RegExp(
    r'\b(?:vost[ -]?fr|subs?(?:titles?)?[ :_-]*(?:french|fr|fra)|(?:french|fr|fra)[ -]*subs?(?:titles?)?)\b',
  );
  final sub = frenchSubs.hasMatch(tags);
  final vf = RegExp(r'\b(?:vf[fq]?|truefrench|french|audio[ :_-]*(?:fr|fra))\b')
      .hasMatch(tags.replaceAll(frenchSubs, ' '));
  if (sub && vf) return 'multi';
  if (sub) return 'vostfr';
  if (vf) return 'vf';
  return 'unknown';
}

String _tag(String tags, Map<String, String> patterns) {
  for (final entry in patterns.entries) {
    if (RegExp(entry.key).hasMatch(tags)) return entry.value;
  }
  return 'unknown';
}

int _bytes(String size) {
  final m = _pattern(r'^(\d{1,15}(?:\.\d+)?)\s*([kmgt]?)i?b$').firstMatch(size);
  if (m == null) return 0;
  final shift = ' kmgt'.indexOf(m[2]!.toLowerCase()) * 10;
  return (double.parse(m[1]!) * (1 << shift)).round();
}
