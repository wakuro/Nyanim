part of 'nyaa.dart';

/// Seules les fiches des films et lots MULTI déjà rapprochés du catalogue
/// sont consultées. Le RSS ne contient pas la liste des pistes.
class _Tracks {
  _Tracks(this.dio, this.pool);

  final Dio dio;
  final _SearchQueue pool;
  final _pending = <String, Future<String?>>{};
  final _cache = <String, ({DateTime until, String? kind})>{};

  Future<Map<String, String>> verify(
    Iterable<_Release> releases, {
    int limit = 6,
    bool interactive = true,
    Future<void> Function(_Release)? onVerified,
  }) async {
    final candidates = releases.toList()
      ..sort((a, b) => b.seeders.compareTo(a.seeders));
    final result = <String, String>{};
    await Future.wait(
      candidates.take(limit).map((release) async {
        final hash = release.hash;
        final now = DateTime.now();
        final entry = _cache[hash];
        if (interactive) pool.promote(hash);
        final String? kind;
        try {
          kind = entry != null && entry.until.isAfter(now)
              ? entry.kind
              : await _pending.putIfAbsent(hash, () async {
                  try {
                    final value = await pool.run(
                      hash,
                      interactive,
                      () => _read(release),
                    );
                    _cache[hash] = (
                      until: DateTime.now().add(const Duration(minutes: 15)),
                      kind: value,
                    );
                    if (_cache.length > 96) _cache.remove(_cache.keys.first);
                    return value;
                  } finally {
                    _pending.remove(hash);
                  }
                });
        } on Exception {
          return;
        }
        if (kind != null) {
          result[hash] = kind;
          await onVerified?.call(release);
        }
      }),
    );
    return result;
  }

  Future<String?> _read(_Release release) async {
    final response = await dio.get<String>(
      'https://nyaa.si/view/${release.viewId}',
      options: Options(
        responseType: ResponseType.plain,
        followRedirects: false,
        receiveTimeout: const Duration(seconds: 3),
      ),
    );
    final body = response.data ?? '';
    if (body.length > 2 * 1024 * 1024) return null;
    final page = html.parse(body);
    final hash = page.querySelector('kbd')?.text.trim().toLowerCase();
    if (hash != release.hash) return null;
    final description = page.querySelector('#torrent-description')?.text;
    if (description == null || description.length > 65536) return null;
    return _describedTracks(description);
  }
}

final _trackHeader = _pattern(
  r'^[- ]*(audio|subtitles?|subs)(?:s|\(s\))?(?: info| \(\d+\))?\s*:\s*(.*)$',
);
final _trackName = _pattern(
  r'^(japanese|jpn|ja|french|fran[cç]ais|fra|fre|fr)\b',
);
final _partial = _pattern(
  r'\b(?:forced|signs?|songs?|dub\w*|forc[eé]s?|sdh|descriptive)\b',
);

String? _describedTracks(String description) {
  var audio = false;
  var list = false;
  var japanese = false, french = false, subtitles = false;
  for (final raw in description.split('\n')) {
    final line = raw.replaceAll(RegExp(r'[*`]'), '').trim();
    final header = _trackHeader.firstMatch(line);
    if (header != null) {
      audio = header[1]!.toLowerCase() == 'audio';
      list = header[2]!.isEmpty;
    } else if (!list || line.isEmpty || !line.contains('|')) {
      list = false;
      continue;
    }
    // Listes en ligne (Trix, ToonsHub, VARYG) ou une ligne par piste
    // sous « Audio Info » / « Subtitles Info » (Erai-raws).
    final entries = header == null
        ? [line]
        : header[2]!.split(RegExp(r'[,│|;]'));
    for (final entry in entries) {
      final name = _trackName.firstMatch(entry.trim())?[1];
      if (name == null || _partial.hasMatch(entry)) continue;
      final language = normalizeLang(name);
      if (audio) {
        if (language == 'ja') japanese = true;
        if (language == 'fr') french = true;
      } else if (language == 'fr') {
        subtitles = true;
      }
    }
  }
  if (!japanese || !subtitles) return null;
  return french ? 'multi' : 'vostfr';
}
