part of 'nyaa.dart';

typedef _Numbering = Future<BroadcastNumbering?> Function(String);
final _part = _pattern(
  r'\b(?:(?:part(?:ie)?|cour)\s*[-:]?\s*(\d{1,2})|(\d{1,2})(?:st|nd|rd|th|e|[eè]me)\s+(?:part(?:ie)?|cour))\b',
);

/// Les racines de titres de suites servent à chercher, jamais à elles seules
/// à confirmer une saison. Les alias sont comparés en entier, sans fuzzy match.
class _Work {
  _Work(this.card) {
    final names = [
      card.titleEnglish,
      card.canonicalTitle,
      card.titleRomaji,
      card.titleFr,
      card.titleNative,
    ].nonNulls;
    // Seul un macron explicite autorise l'écriture longue du romaji.
    // Ne jamais retirer les « u » de tous les titres pour les rapprocher.
    final romaji = card.titleRomaji;
    final long = romaji
        ?.replaceAll('ō', 'ou')
        .replaceAll('Ō', 'Ou')
        .replaceAll('ū', 'uu')
        .replaceAll('Ū', 'Uu');
    for (final name in [...names, if (long != null && long != romaji) long]) {
      final hint = movie ? null : _season.firstMatch(name);
      final part = movie ? null : _part.firstMatch(name);
      final title = _baseTitle(name.substring(0, hint?.start ?? name.length));
      if (_key(title).isEmpty) continue;
      if (part != null) parts.add(int.parse(part[1] ?? part[2]!));
      if (hint != null) {
        seasons.add(int.parse(hint[1] ?? hint[2]!));
        final suffix = name.substring(hint.end).replaceFirst(_part, '');
        if (_key(_baseTitle(suffix)).isNotEmpty) hasArc = true;
      }
      titles.putIfAbsent(_key(title), () => title);
      if (!movie) {
        if (part != null &&
            part.start < title.length &&
            part.end == name.length) {
          final base = _baseTitle(name.substring(0, part.start));
          if (base.length >= 4) partRoots[_key(base)] = base;
        }
        if (title.contains(':') && title.contains(' - ')) {
          final arc = title.split(' - ').first.trim();
          roots[_key(arc)] = arc;
        }
        final root = title.split(RegExp(r'[:：]|\s[-–—]\s')).first.trim();
        if (root.length >= 4 && root != title) roots[_key(root)] = root;
      }
    }
    roots.addAll(partRoots);
  }

  _Work.forAnime(Anime anime, int? year)
    : this(
        AnimeCard(
          id: anime.id,
          canonicalTitle: anime.canonicalTitle,
          titleEnglish: anime.titleEnglish,
          titleRomaji: anime.titleRomaji,
          titleFr: anime.titleFr,
          titleNative: anime.titleNative,
          kind: anime.kind,
          status: anime.status,
          seasonYear: year,
          episodeCount: anime.numberOfEpisodes,
        ),
      );

  final AnimeCard card;
  final titles = <String, String>{};
  final roots = <String, String>{};
  final partRoots = <String, String>{};
  final seasons = <int>{};
  final parts = <int>{};
  bool hasArc = false;
  bool get split => parts.any((part) => part > 1);
  bool get requiresMapping => split || hasArc;
  Map<String, String> mappedRoots(int season) => season > 1 ? roots : partRoots;
  bool get ambiguous => seasons.length > 1 || season < 1 || parts.length > 1;
  bool get movie => card.isMovie;
  int get season => seasons.firstOrNull ?? 1;

  bool candidate(_Release release) {
    if (ambiguous || (release.part != null && !parts.contains(release.part))) {
      return false;
    }
    if (!release.compatibleYear(card.seasonYear)) return false;
    if (movie) {
      return release.matches(
        titles.keys.toSet(),
        1,
        1,
        null,
        true,
        card.seasonYear,
      );
    }
    if (release.season == 0 ||
        release.first == 0 ||
        (release.season == null && release.first == null)) {
      return false;
    }
    if (seasons.isNotEmpty &&
        release.season != null &&
        release.season != season) {
      return false;
    }
    return release.aliases.any(titles.containsKey) ||
        release.aliases.any(
          (release.season == 1 ? partRoots : roots).containsKey,
        );
  }

  // Les numéros locaux d'un titre et d'une saison explicites sont directement
  // utilisables. Réserver ani.zip aux suites, parties et numéros décalés.
  bool needsMapping(_Release release) {
    if (requiresMapping ||
        release.alsoAbsolute != null ||
        !release.aliases.any(titles.containsKey)) {
      return true;
    }
    if (release.season == null) return season != 1;
    return release.season != season;
  }

  bool matches(_Release release, BroadcastNumbering mapped) {
    final target = mapped.season;
    if (seasons.isNotEmpty && target != season) return false;
    final episode = mapped.episode;
    final absolute = mapped.absolute ?? (target == 1 ? episode : null);
    return release.matches(
      {...titles.keys, ...mappedRoots(target).keys},
      target,
      episode,
      absolute,
      false,
      card.seasonYear,
    );
  }

  final _lookups = <int, Future<BroadcastNumbering?>>{};
  Future<Map<int, int>>? _starts;

  Future<BroadcastNumbering?> lookup(_Numbering numbering, int local) =>
      _lookups.putIfAbsent(local, () async {
        try {
          return await numbering('${card.id}:s1:e$local');
        } on Exception {
          return null;
        }
      });
}

Future<HomeSection> _published(
  HomeSection calendar,
  Iterable<_Release> feed,
  _Numbering numbering,
  Pool pool,
  DateTime since,
  DateTime now,
  Map<(String, int), List<_Release>> versions,
) async {
  final singles = feed
      .where(
        (r) =>
            r.hasFrenchSubs &&
            !r.batch &&
            r.first != null &&
            !_pack.hasMatch(r.raw),
      )
      .toList();
  final matches = <_Release, Set<(String, int)>>{};
  final cards = {for (final card in calendar.items) card.id: card};
  await Future.wait(
    cards.values.map(
      (card) => pool.withResource(() async {
        final work = _Work(card);
        final latest = calendar.episodeNumbers[card.id];
        final aired = calendar.airedAt[card.id];
        if (work.movie ||
            latest == null ||
            latest < 1 ||
            (card.episodeCount != null && latest > card.episodeCount!) ||
            aired == null ||
            aired.isBefore(since) ||
            aired.isAfter(now)) {
          return;
        }
        final deferred = <_Release>[];
        for (final release in singles.where(work.candidate)) {
          final n = release.first!;
          if (work.needsMapping(release) ||
              (release.season == null && n > latest)) {
            if (n >= latest - 1) deferred.add(release);
          } else if (n == latest || n == latest - 1) {
            (matches[release] ??= {}).add((card.id, n));
          }
        }
        if (deferred.isEmpty) return;
        // Le calendrier ne donne que le dernier numéro diffusé. Tolérer un
        // décalage d'un épisode, pas une ancienne réédition de la même série.
        for (var n = latest; n > 0 && n >= latest - 1; n--) {
          final mapped = await work.lookup(numbering, n);
          if (mapped == null) continue;
          for (final release in deferred) {
            if (work.matches(release, mapped)) {
              (matches[release] ??= {}).add((card.id, n));
            }
          }
        }
      }),
    ),
  );
  final numbers = <String, int>{};
  final dates = <String, DateTime>{};
  for (final entry in matches.entries) {
    if (entry.value.length != 1) continue;
    final (id, n) = entry.value.single;
    if (entry.key.hash.isNotEmpty) {
      (versions[(id, n)] ??= []).add(entry.key);
    }
    final date = entry.key.publishedAt!;
    final previous = numbers[id] ?? 0;
    if (n > previous || (n == previous && date.isBefore(dates[id]!))) {
      numbers[id] = n;
      dates[id] = date;
    }
  }
  final ids = numbers.keys.toList()
    ..sort((a, b) => dates[b]!.compareTo(dates[a]!));
  return HomeSection(
    key: calendar.key,
    title: calendar.title,
    items: [for (final id in ids) cards[id]!],
    episodeNumbers: numbers,
    airedAt: dates,
  );
}

/// Un OU de titres, puis un filtre de langue commun. Nyaa tronque les RSS à
/// 75 lignes : limiter la taille de chaque lot et le nombre de recherches.
Iterable<String> _queries(Iterable<_Work> works) sync* {
  // Les séries longues saturent les 75 résultats et masquent leurs films.
  // Donner la priorité au premier titre de chaque œuvre avant les alias.
  final groups = [
    for (final movie in [true, false])
      _batches(works.where((w) => w.movie == movie)).take(12).toList(),
  ];
  var sent = 0;
  for (var i = 0; i < 12; i++) {
    for (final group in groups) {
      if (group.length <= i) continue;
      yield group[i];
      if (++sent == 12) return;
    }
  }
}

Iterable<String> _batches(
  Iterable<_Work> works, {
  String filter = 'vostfr|subfrench',
}) sync* {
  final names = [
    for (final work in works) {...work.titles, ...work.roots}.entries.toList(),
  ];
  final seen = <String>{};
  final terms = <String>[];
  for (var i = 0; names.any((list) => list.length > i); i++) {
    for (final list in names) {
      if (list.length <= i) continue;
      final entry = list[i];
      if (!seen.add(entry.key)) continue;
      final term = _searchTitle(entry.value);
      if (term.isEmpty || term.length > 150) continue;
      if (terms.length >= 8 || terms.join('|').length + term.length > 450) {
        yield '${terms.join('|')} $filter';
        terms.clear();
      }
      terms.add('"$term"');
    }
  }
  if (terms.isNotEmpty) yield '${terms.join('|')} $filter';
}

Future<void> _available(
  Iterable<_Work> works,
  Iterable<_Release> releases,
  _Numbering numbering,
  Pool pool,
  Future<Map<int, int>> Function(String, int)? seasonStarts,
  Set<String> confirmed,
  Future<void> Function(Set<String>) report,
  int lookupLimit,
) async {
  final matches = <_Release, Set<String>>{};
  final deferred = <_Work, List<_Release>>{};
  final pending = <_Release>{};
  for (final work in works) {
    final count = work.card.episodeCount;
    for (final release in releases.where(work.candidate)) {
      final first = release.first ?? 1;
      if (!work.movie &&
          (work.needsMapping(release) || (count != null && first > count))) {
        (deferred[work] ??= []).add(release);
        pending.add(release);
      } else {
        (matches[release] ??= {}).add(work.card.id);
      }
    }
  }
  // Une preuve directe ne peut être publiée que si aucune autre fiche
  // n'est encore susceptible de revendiquer cette même version.
  Future<void> publish() {
    final ids = <String>{};
    for (final entry in matches.entries) {
      if (entry.value.length != 1 || pending.contains(entry.key)) continue;
      final id = entry.value.single;
      entry.key.confirmedFor.add(id);
      ids.add(id);
    }
    return report(ids);
  }

  await publish();
  if (deferred.isEmpty) return;
  final needed = {
    for (final entry in deferred.entries)
      if (!confirmed.contains(entry.key.card.id)) ...entry.value,
    for (final entry in matches.entries)
      if (entry.value.length == 1 && !confirmed.contains(entry.value.single))
        entry.key,
  };
  await Future.wait(
    deferred.keys
        .where((w) => deferred[w]!.any(needed.contains))
        .map(
          (work) => pool.withResource(() async {
            final card = work.card;
            final start = await work.lookup(numbering, 1);
            if (start == null) return;
            // Une valeur absolue n'est pas un numéro local. Retrouver un
            // candidat via le début de la fiche, puis vérifier l'épisode même.
            for (final release in deferred[work]!.where(needed.contains)) {
              final first = release.first ?? 1;
              final base = release.season == null
                  ? start.absolute
                  : start.episode;
              if (base == null) continue;
              var local = first > base ? first - base + 1 : 1;
              if (release.season != null && release.season != start.season) {
                final count = card.episodeCount;
                if (seasonStarts == null ||
                    start.season != 1 ||
                    count == null ||
                    count < 50) {
                  continue;
                }
                final Map<int, int> starts;
                try {
                  starts = await (work._starts ??= seasonStarts(
                    card.id,
                    count,
                  ));
                } on Exception {
                  continue;
                }
                final bound = starts[release.season];
                if (bound == null) continue;
                local = bound + first - 1;
              }
              if (card.episodeCount != null && local > card.episodeCount!) {
                continue;
              }
              if (work._lookups.length >= lookupLimit &&
                  !work._lookups.containsKey(local)) {
                continue;
              }
              final mapped = await work.lookup(numbering, local);
              if (mapped == null || !work.matches(release, mapped)) {
                continue;
              }
              (matches[release] ??= {}).add(card.id);
            }
          }),
        ),
  );
  pending.clear();
  await publish();
}
