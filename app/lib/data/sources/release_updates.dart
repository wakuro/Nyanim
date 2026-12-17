part of 'local_catalog.dart';

extension ReleaseUpdates on LocalCatalog {
  // Les deux lectures réseau peuvent finir dans n'importe quel ordre. Fusionner
  // avec le dernier état local dans la transaction qui remplace les rangées.
  HomeSection _mergeCalendar(HomeSection fresh, List<HomeSection> saved) {
    final previous = saved.where((s) => s.key == _calendarKey).firstOrNull;
    final cards = {for (final c in fresh.items) c.id: c};
    final numbers = {...fresh.episodeNumbers};
    final dates = {...fresh.airedAt};
    final now = DateTime.now().toUtc();
    for (final c in previous?.items ?? const <AnimeCard>[]) {
      final at = previous!.airedAt[c.id];
      final n = previous.episodeNumbers[c.id];
      if (at == null ||
          at.isAfter(now) ||
          now.difference(at).inDays >= 7 ||
          n == null ||
          n <= (numbers[c.id] ?? 0) ||
          n > (cards[c.id]?.episodeCount ?? n)) {
        continue;
      }
      cards.putIfAbsent(c.id, () => c);
      numbers[c.id] = n;
      dates[c.id] = at;
    }
    return HomeSection(
      key: _calendarKey,
      title: 'Diffusions',
      items: cards.values.toList(),
      episodeNumbers: numbers,
      airedAt: dates,
    );
  }

  Future<void> _scanReleases(int revision) async {
    final db = store.db;
    Future<bool> active() async =>
        !db.isClosing &&
        revision == _revision &&
        (await store.all()).any((p) => p.active && p.isNyaa);
    if (!await active()) return;
    final sections = await cache.watchHomeSections().first;
    final saved = sections.where((s) => s.key == _calendarKey).firstOrNull;
    final cards = {
      for (final c in saved?.items ?? const <AnimeCard>[]) c.id: c,
    };
    final numbers = {...?saved?.episodeNumbers};
    final dates = {...?saved?.airedAt};
    // Le planning préparé à l'ouverture connaît aussi les diffusions à venir.
    // Une annonce RSS seule ne permet pas de déduire le numéro d'une saison.
    final schedule = await _optional(metadata.schedule);
    final now = DateTime.now().toUtc();
    final additions = <String>{};
    for (final entry in schedule ?? const <SimulcastEntry>[]) {
      final card = entry.anime;
      final n = entry.episodeNumber;
      if (n == null ||
          n <= (numbers[card.id] ?? 0) ||
          entry.airsAt.isAfter(now) ||
          now.difference(entry.airsAt).inDays >= 7 ||
          !card.id.startsWith('anilist:') ||
          !const {'tv', 'ona'}.contains(card.kind) ||
          card.status != 'releasing' ||
          (card.episodeCount != null && n > card.episodeCount!)) {
        continue;
      }
      cards[card.id] = card;
      numbers[card.id] = n;
      dates[card.id] = entry.airsAt.toUtc();
      additions.add(card.id);
    }
    if (cards.isEmpty || !await active()) return;
    final calendar = HomeSection(
      key: _calendarKey,
      title: 'Diffusions',
      items: cards.values.toList(),
      episodeNumbers: numbers,
      airedAt: dates,
    );
    final incoming = await _optional(
      () => nyaa.latestFeed(calendar, metadata.numbering),
    );
    if (incoming == null || !await active()) return;
    await db.transaction(() async {
      if (!await active()) return;
      final current = await cache.watchHomeSections().first;
      final airings = _mergeCalendar(calendar, current);
      final previous = (await _visibleSections(current))
          .where((s) => s.key == 'latest_episodes')
          .firstOrNull;
      final changed = incoming.episodeNumbers.entries.any((e) {
        final old = previous?.episodeNumbers[e.key] ?? 0;
        return e.value > old ||
            (e.value == old &&
                incoming.airedAt[e.key]!.isBefore(previous!.airedAt[e.key]!));
      });
      if (!changed && additions.isEmpty) return;
      final latest = changed
          ? await _mergePublished(airings, previous, incoming)
          : null;
      await cache.replaceHomeSections([
        ?latest,
        if (additions.isNotEmpty) airings,
      ], partial: true);
    });
  }

  Future<HomeSection> _mergePublished(
    HomeSection calendar,
    HomeSection? previous,
    HomeSection incoming,
  ) async {
    final now = DateTime.now().toUtc();
    final numbers = {...?previous?.episodeNumbers};
    final dates = {...?previous?.airedAt};
    for (final e in incoming.episodeNumbers.entries) {
      final at = incoming.airedAt[e.key];
      if (at == null) continue;
      final old = numbers[e.key] ?? 0;
      if (e.value > old || (e.value == old && at.isBefore(dates[e.key]!))) {
        numbers[e.key] = e.value;
        dates[e.key] = at;
      }
    }
    await _record([
      for (final e in incoming.episodeNumbers.entries)
        if (numbers[e.key] == e.value && incoming.airedAt.containsKey(e.key))
          VostfrProof(
            source: 'nyaa',
            animeId: e.key,
            episodeId: _episodeKey(e.key, e.value),
            checkedAt: now,
            publishedAt: dates[e.key],
          ),
    ]);
    return HomeSection(
      key: 'latest_episodes',
      title: previous?.title ?? 'Derniers épisodes sortis',
      items: calendar.items.where((c) => numbers.containsKey(c.id)).toList(),
      episodeNumbers: numbers,
      airedAt: dates,
    );
  }
}
