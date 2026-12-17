part of 'nyaa.dart';

// Conserver les mots courts, les répétitions et tous les chiffres du titre.
final _letters = <String, String>{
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
final _accented = RegExp('[${_letters.keys.join()}]');
final _separators = RegExp(
  r'[^\p{L}\p{N}\p{M}]+|[\u0300-\u036f]',
  unicode: true,
);
String _key(String s) => s
    .toLowerCase()
    .replaceAllMapped(_accented, (m) => _letters[m[0]]!)
    .replaceAll(_separators, '');

RegExp _pattern(String pattern) => RegExp(pattern, caseSensitive: false);

final _hash = RegExp(r'^[a-f0-9]{40}$');
final _view = RegExp(r'^https://nyaa\.si/view/([1-9]\d{0,9})$');
final _multi = _pattern(r'\bmulti(?:[ -]?subs?(?:titles?)?)?\b');
final _pack = _pattern(r'\b(?:batch|complete|pack|integrale|intégrale)\b');
final _prefix = RegExp(r'^\[([^\]]+)\]\s*((?:\[[^\]]+\]\s*)*)');
final _suffix = _pattern(r'-([a-z][\w-]{1,40})\s*(?=\(|\.(?:mkv|mp4)$|$)');
final _discImage = _pattern(r'\b(?:bdmv|dvdiso|dvd9|bdiso)\b|\.iso\b');
final _technical = _pattern(
  r'\b(?:\d{3,4}p|\d{3,4}x\d{3,4}|4k|uhd|web[- ]?dl|webrip|bd(?:rip)?|blu[- ]?ray|'
  r'vost[ -]?fr|sub[ -]?french|truefrench|french|vf[fq]?|multi(?:subs?)?|dual[ -]?audio|vosta|batch|complete|'
  r'hevc|av1|x26[45]|aac|flac|uncensored|repack)\b',
);
final _season = _pattern(
  r'\b(?:s(?:eason|aison)?\s*(\d{1,2})|(\d{1,2})(?:(?:st|nd|rd|th)\s+season|(?:re|[eè]me|e)\s+saison))(?=\b|e\d)',
);
final _compactEpisode = _pattern(r'\b(\d{1,2})x(\d{1,4})(?=v\d+\b|\b)');
final _doubleNumber = _pattern(
  r'^(\s*[-–—]?\s*(?:e(?:p(?:isode)?)?\s*)?\d{1,5}(?:v\d+)?)\s*[\[(]\s*(?:ep?\s*)?(\d{1,5})\s*[\])]\s*[\[(]?\s*$',
);
final _titleSeparator = RegExp(r'\s+[|/]\s+');
final _synonyms = RegExp(r'\(([^()]+)\)');
final _restrictedTag = _pattern(
  r'[\[(]\s*(?:part(?:ie)?|cour|ova|oav|special|extras?|(?:s\d{1,2})?ep?\d+|\d{1,5}\s*[-–—~]\s*\d{1,5})(?=\b|\d)',
);
final _tvSuffix = _pattern(r'\s*\(TV\)\s*$');
String _baseTitle(String name) => name
    .trim()
    .replaceFirst(RegExp(r'\s+[-–—]$'), '')
    .replaceFirst(_tvSuffix, '')
    .trim();
final _year = RegExp(r'\b(19\d\d|20\d\d)\b');
final _number = _pattern(
  r'(?:(?<!\w)(?:[eé]pisodes?|ep?)\s*|[\[(]\s*|\s+[-–—]\s*|\s+(?!\d+\s+[-–—]\s+\d))(\d{1,5})(?:v\d+)?\b'
  r'(?:\s*(?:[-–—~]|\sà\s)\s*(?:s(\d{1,2})e|ep?)?(\d{1,5})(?:v\d+)?\b)?',
);
final _numberedBatch = _pattern(r'\bbatch\s+(?=\d{1,5}\s*[-–—~]\s*\d{1,5}\b)');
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
    required this.part,
    required this.alsoAbsolute,
    required this.first,
    required this.last,
    required this.year,
    required this.seeders,
    required this.leechers,
    required this.size,
    required this.tags,
    required this.aliases,
    required this.publishedAt,
    this.viewId,
  });

  final String raw, title, hash, tags;
  final String? group, viewId;
  final bool fromUploader;
  final int? season, part, first, last, alsoAbsolute, year;
  final int seeders, leechers, size;
  final Set<String> aliases;
  // Les références suivent la durée de vie du flux qui les a fournies.
  final confirmedFor = <String>{};
  final DateTime? publishedAt;
  bool get batch => last != null || (season != null && first == null);
  bool get hasFrenchSubs => language == 'vostfr' || language == 'multi';
  bool get needsTracks =>
      viewId != null && language == 'unknown' && _multi.hasMatch(tags);

  bool compatibleYear(int? expected) {
    if (expected == null) return true;
    if (year != null && year != expected) return false;
    // Une réédition peut être bien plus récente que l'œuvre. Une publication
    // antérieure à sa saison appartient en revanche à un autre titre.
    return publishedAt == null || publishedAt!.year >= expected;
  }

  static _Release? parse(XmlElement item, String? uploader) {
    String field(String key) =>
        item.getElement(key, namespaceUri: '*')?.innerText.trim() ?? '';
    final hash = field('infoHash').toLowerCase();
    if (!_hash.hasMatch(hash)) return null;
    return fromTitle(
      field('title'),
      viewId: _view.firstMatch(field('guid'))?[1],
      uploader: uploader,
      publishedAt: _rssDate(field('pubDate')),
      hash: hash,
      seeders: int.tryParse(field('seeders')) ?? 0,
      leechers: int.tryParse(field('leechers')) ?? 0,
      size: _bytes(field('size')),
    );
  }

  static _Release? fromTitle(
    String raw, {
    required String? uploader,
    required DateTime? publishedAt,
    String hash = '',
    String? viewId,
    int seeders = 0,
    int leechers = 0,
    int size = 0,
  }) {
    if (raw.isEmpty || raw.length > 1024 || _discImage.hasMatch(raw)) {
      return null;
    }
    final prefix = _prefix.firstMatch(raw);
    final group = prefix?[1] ?? _suffix.firstMatch(raw)?[1] ?? uploader;
    final body = raw
        .substring(prefix?.end ?? 0)
        .replaceAll('_', ' ')
        .replaceAll(_numberedBatch, ' ')
        .replaceAll(RegExp(r'(?<!\d)\.|\.(?!\d)'), ' ');
    // Couper les tags avant de lire les chiffres : ni résolution, ni codec,
    // ni saison citée dans un synonyme ne désignent l'épisode.
    final tagStart = _technical.firstMatch(body)?.start ?? body.length;
    final head = body
        .substring(0, tagStart)
        .replaceAllMapped(_compactEpisode, (m) => 'S${m[1]}E${m[2]}')
        .replaceFirst(_pattern(r'\s+v\d+\s*\[?\s*$'), '')
        .replaceFirst(_pattern(r'\s+-\s+film\s*\[?\s*$'), '');
    final marker = _season.firstMatch(head);
    final season = int.tryParse(marker?[1] ?? marker?[2] ?? '');
    var tail = marker == null ? head : ' ${head.substring(marker.end)}';
    final part = marker == null ? null : _part.firstMatch(tail);
    if (part != null) {
      if (_key(tail.substring(0, part.start)).isNotEmpty) return null;
      tail = ' ${tail.substring(part.end)}';
    }
    final seasonDate = marker == null ? null : _year.firstMatch(tail);
    if (seasonDate != null) {
      tail = tail.replaceRange(seasonDate.start, seasonDate.end, ' ');
    }
    // S02E10 (35) donne deux contraintes. Le second numéro ne doit jamais
    // remplacer le premier, même si la numérotation absolue est indisponible.
    final dual = marker == null ? null : _doubleNumber.firstMatch(tail);
    if (dual != null) tail = dual[1]!;
    final number = _number
        .allMatches(tail)
        .where(
          (m) => !_year.hasMatch(m[1]!) || m[0]!.toLowerCase().contains('e'),
        )
        // « Jujutsu Kaisen 0 » est un titre ; EP0 et S01E00 restent
        // des numéros explicites et ne doivent pas devenir des films.
        .where((m) => marker != null || m[0]!.trim() != '0')
        .lastOrNull;
    final first = int.tryParse(number?[1] ?? '');
    final last = int.tryParse(number?[3] ?? '');
    if (part != null && first == null) return null;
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
    if (last != null) {
      title = title
          .replaceFirst(_pattern(r'\s+(?:int[eé]grale|pack)\s*$'), '')
          .replaceFirst(_edges, '');
      if (season != null) {
        title = title
            .replaceFirst(_pattern(r'\s+[-–—]\s+partie\s+\d+$'), '')
            .replaceFirst(_edges, '');
      }
    }
    final date = _year.allMatches(title).lastOrNull;
    final titleYear = date != null && date.end == title.length && date.start > 0
        ? int.parse(date[1]!)
        : null;
    if (titleYear != null) {
      title = title.substring(0, date!.start).replaceFirst(_edges, '');
    }
    final year = seasonDate == null ? titleYear : int.parse(seasonDate[1]!);
    final alias = RegExp(r'\s+\(([^()]+)$').firstMatch(title);
    if (alias != null) title = title.substring(0, alias.start);
    title = title.trim();
    if (_key(title).isEmpty) return null;
    final tags = '${prefix?[2] ?? ''} ${body.substring(tagStart)}'
        .toLowerCase();
    if (_restrictedTag.hasMatch(tags)) return null;
    final aliases = {
      _key(title),
      if (_titleSeparator.hasMatch(title))
        for (final name in title.split(_titleSeparator)) _key(name),
      if (year != null) _key('$title $year'),
      if (alias != null && _key(alias[1]!) != 'tv') _key(alias[1]!),
    };
    // Une empreinte ou un tag peut suivre la liste des titres Tsundere-Raws.
    final blocks = tags.replaceAll(_pattern(r'\(tv\)'), '');
    for (final block in _synonyms.allMatches(blocks)) {
      final names = block[1]!;
      if (!names.contains(',') &&
          blocks.substring(block.end).trim().isNotEmpty) {
        continue;
      }
      for (final name in names.split(',')) {
        if (_technical.hasMatch(name)) continue;
        final hint = _season.firstMatch(name);
        if (hint != null &&
            (int.parse(hint[1] ?? hint[2]!) != season ||
                name.substring(hint.end).trim().isNotEmpty)) {
          continue;
        }
        final key = _key(name.substring(0, hint?.start ?? name.length));
        if (key.isNotEmpty) aliases.add(key);
      }
    }
    return _Release(
      raw: raw,
      viewId: viewId,
      title: title,
      hash: hash,
      group: group,
      fromUploader: uploader != null,
      first: first,
      last: last,
      season: season,
      part: part == null ? null : int.parse(part[1] ?? part[2]!),
      alsoAbsolute: dual == null ? null : int.parse(dual[2]!),
      year: year,
      tags: tags,
      aliases: aliases,
      publishedAt: publishedAt,
      seeders: seeders,
      leechers: leechers,
      size: size,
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
    if (!compatibleYear(expectedYear)) return false;
    if (movie) {
      return season == null && first == null;
    }
    if (season != null && season != targetSeason) return false;
    if (alsoAbsolute != null && alsoAbsolute != absolute) return false;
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

  EpisodeSource source({String? verified}) {
    final language = verified ?? this.language;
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
        if (last != null && season == null) 'absolute_batch',
        if (batch && season != null) 'season_start:${first ?? 1}',
        if (batch && first == null) 'unbounded_batch',
        if (_multi.hasMatch(tags)) 'multilingual',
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

DateTime? _rssDate(String value) {
  if (value.isEmpty) return null;
  // Nyaa emploie la zone RFC 822 « -0000 » à la place de GMT.
  try {
    return HttpDate.parse(value.replaceFirst(RegExp(r'[+-]0000$'), 'GMT'));
  } on HttpException {
    return DateTime.tryParse(value)?.toUtc();
  }
}

List<_Release> _htmlReleases(String page) {
  final releases = <_Release>[];
  for (final row in html.parse(page).querySelectorAll('tr')) {
    final link = row.querySelector('a[href^="/view/"]:not([href*="#"])');
    final stamp = row
        .querySelector('[data-timestamp]')
        ?.attributes['data-timestamp'];
    final seconds = int.tryParse(stamp ?? '');
    if (link == null ||
        seconds == null ||
        seconds <= 0 ||
        seconds > 9999999999) {
      continue;
    }
    final magnet = row.querySelector('a[href^="magnet:?"]')?.attributes['href'];
    final xt = Uri.tryParse(magnet ?? '')?.queryParameters['xt']?.toLowerCase();
    final hash = xt?.startsWith('urn:btih:') == true ? xt!.substring(9) : '';
    final dateCell = row.querySelector('[data-timestamp]');
    final seeds = dateCell?.nextElementSibling;
    final release = _Release.fromTitle(
      (link.attributes['title'] ?? link.text).trim(),
      uploader: preferredGroup,
      hash: _hash.hasMatch(hash) ? hash : '',
      size: _bytes(dateCell?.previousElementSibling?.text.trim() ?? ''),
      seeders: int.tryParse(seeds?.text.trim() ?? '') ?? 0,
      leechers: int.tryParse(seeds?.nextElementSibling?.text.trim() ?? '') ?? 0,
      publishedAt: DateTime.fromMillisecondsSinceEpoch(
        seconds * 1000,
        isUtc: true,
      ),
    );
    if (release != null) releases.add(release);
  }
  return releases;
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
  // Liste de langues rattachée explicitement aux sous-titres. Un code
  // [FRE] isolé peut aussi désigner une piste audio.
  if (!RegExp(r'\b(?:vosta|dub(?:bed)?|dual[ -]?audio|multi[ -]?audio)\b')
          .hasMatch(tags) &&
      RegExp(
        r'\[(?:multiple subtitles?|multi[ -]?subs?|subtitles?)\](?:\s*\[[a-z]{2,3}(?:-[a-z]{2,3})?\])*\s*\[(?:fre|fra|fr)\]',
      ).hasMatch(tags)) {
    return 'vostfr';
  }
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
