part of 'local_catalog.dart';

const _proofLife = Duration(hours: 24);
const _calendarKey = '_airings';

String _sourceKey(SourcePlugin p) => p.isNyaa ? p.id : '${p.id}@${p.url}';
String _episodeKey(String id, int n) => '$id:s1:e$n';
bool _animationGenre(String genre) => genre.trim().toLowerCase() == 'animation';

/// Les expirations doivent aussi s'appliquer si la base reste silencieuse.
Stream<T> _withExpiry<T>(Stream<T> input) => Stream.multi((out) {
  Timer? timer;
  final sub = input.listen(
    (event) {
      out.add(event);
      timer?.cancel();
      timer = Timer.periodic(
        const Duration(minutes: 15),
        (_) => out.add(event),
      );
    },
    onError: out.addError,
    onDone: () {
      timer?.cancel();
      out.close();
    },
  );
  out.onCancel = () {
    timer?.cancel();
    return sub.cancel();
  };
});

typedef Premiere = ({AnimeCard card, String episodeId});

extension CatalogAvailability on LocalCatalog {
  /// Ne jamais déduire la disponibilité du premier épisode d'une sortie
  /// récente ou d'une intégrale sans bornes. Aucun flux vidéo n'est ouvert.
  Future<Premiere?> similarPremiere(
    String id, {
    Future<int?> Function(AnimeCard)? prepare,
  }) async {
    final cards = await cache.watchCardIndex().first;
    final current = cards[id];
    if (current == null) return null;
    Set<String> genres(AnimeCard card) => card.genres
        .map((g) => g.trim().toLowerCase())
        .where((g) => g.isNotEmpty && !_animationGenre(g))
        .toSet();
    final reference = genres(current);
    if (reference.isEmpty) return null;
    final prefs = await SharedPreferences.getInstance();
    final taste = (prefs.getStringList('local.taste.$profileKey') ?? [])
        .toSet();
    final history = await viewing();
    final proofs = await _proofs();
    final available = {for (final p in proofs) p.animeId};
    final candidates = <({AnimeCard card, double score})>[];
    for (final other in cards.values) {
      final key = other.id;
      final progress = history[key];
      if (seriesKey(key) == seriesKey(id) ||
          other.status == 'not_yet_released' ||
          !key.startsWith('anilist:') ||
          !available.contains(key) ||
          other.displayTitle == current.displayTitle ||
          taste.contains('-$key') ||
          progress != null &&
              (progress._started ||
                  progress.count > 0 ||
                  progress.hide(other))) {
        continue;
      }
      final tags = genres(other);
      final common = reference.intersection(tags).length;
      if (common == 0) continue;
      final score =
          common / reference.union(tags).length +
          (taste.contains('+$key') ? .1 : 0) +
          (other.isMovie == current.isMovie ? .05 : 0);
      candidates.add((card: other, score: score));
    }
    candidates.sort((a, b) => b.score.compareTo(a.score));
    Premiere? confirmed(List<VostfrProof> rows) {
      final exact = {
        for (final p in rows)
          if (localPlayback || p.source != 'nyaa') p.episodeId,
      };
      for (final c in candidates) {
        final episodeId = _episodeKey(c.card.id, 1);
        if (exact.contains(episodeId)) {
          return (card: c.card, episodeId: episodeId);
        }
      }
      return null;
    }

    final ready = confirmed(proofs);
    if (ready != null || prepare == null) return ready;
    for (final c in candidates.take(3)) {
      if (store.db.isClosing) return null;
      await _optional(() => prepare(c.card));
      if (store.db.isClosing) return null;
      final choice = confirmed(await _proofs());
      if (choice != null) return choice;
    }
    return null;
  }

  Future<List<AnimeCard>> related(String id) async {
    if (store.db.isClosing) return [];
    final links = metadata.related(id);
    final part = seriesPart(id);
    if (links.isEmpty && part == null) return [];
    final saved = await confirmedIds();
    if ((await settings.getPreferences()).valueOrNull?.dataSaver == true) {
      return links.where((c) => saved.contains(c.id)).toList();
    }
    if (part == null) return _verified(links);
    final missing = part.ids
        .where(
          (key) =>
              key != id &&
              !saved.contains(key) &&
              !links.any((c) => c.id == key),
        )
        .toList();
    final extra = missing.isEmpty
        ? null
        : await _optional(() => metadata.seriesMembers(missing));
    if (store.db.isClosing) return [];
    return _verified(
      [...links, ...?extra],
      onPartial: (cards) async {
        final seasons = cards.where((c) => part.ids.contains(c.id)).toList();
        if (seasons.isNotEmpty && !store.db.isClosing) {
          await cache.upsertCards(seasons, fromSearch: true);
        }
      },
    );
  }

  Future<List<VostfrProof>> _proofs() async {
    final active = (await store.all())
        .where((p) => p.active)
        .map(_sourceKey)
        .toSet();
    if (active.isEmpty) return [];
    final db = store.db;
    final now = DateTime.now().toUtc();
    final rows =
        await (db.select(db.vostfrProofs)..where(
              (p) => p.checkedAt.isBiggerThanValue(now.subtract(_proofLife)),
            ))
            .get();
    return rows
        .where((p) => active.contains(p.source) && !p.checkedAt.isAfter(now))
        .toList();
  }

  Future<Set<String>> confirmedIds() async => {
    for (final p in await _proofs()) p.animeId,
  };

  Future<void> _record(Iterable<VostfrProof> proofs) async {
    if (proofs.isEmpty || store.db.isClosing) return;
    final db = store.db;
    await db.batch(
      (b) => b.insertAllOnConflictUpdate(db.vostfrProofs, [
        for (final p in proofs) p.toCompanion(true),
      ]),
    );
  }

  Future<void> _rememberSources(
    SourcePlugin plugin,
    String id,
    String episodeId,
    EpisodeSources batch,
  ) async {
    await _saveVersions(plugin, id, episodeId, batch);
    final versions = batch.candidates.where(hasVostfr);
    if (versions.isEmpty) return;
    final exact = versions.any((s) => !s.flags.contains('unbounded_batch'));
    await _record([
      VostfrProof(
        source: _sourceKey(plugin),
        animeId: id,
        episodeId: exact ? episodeId : '',
        checkedAt: DateTime.now().toUtc(),
      ),
    ]);
  }

  Future<void> _confirmApi(
    SourcePlugin plugin,
    AnimeCard card, {
    Episode? exact,
  }) async {
    final api = await _api(plugin);
    Future<bool> check(String target, String episodeId) async {
      final batch = await _versions(
        plugin,
        card.id,
        episodeId,
        () => api.sources(target, null),
        confirmVostfr: true,
      );
      return batch?.candidates.any(hasVostfr) ?? false;
    }

    final anilist = card.id.startsWith('anilist:');
    if (anilist && (exact != null || card.isMovie)) {
      final id = exact?.id ?? _episodeKey(card.id, 1);
      final ref = await metadata.reference(id);
      if (ref == null) return;
      final target = await api.matchEpisode(
        card.titleRomaji ?? card.canonicalTitle,
        ref,
      );
      if (target != null) await check(target, id);
      return;
    }
    var work = card.id;
    final local = <String, String>{};
    if (anilist) {
      // Une fiche TMDB peut regrouper plusieurs saisons ou parties AniList.
      // Ne tester que les coordonnées vérifiées, sans extrapoler de décalage.
      final clips = await metadata.clips(card.id);
      for (final entry in clips.entries) {
        final ref = entry.value.reference;
        if (ref == null ||
            ref.type != 'tv' ||
            entry.key <= 0 ||
            (card.episodeCount != null && entry.key > card.episodeCount!)) {
          continue;
        }
        final key = 'tmdb:tv:${ref.tmdb}';
        final id = '$key:s${ref.season}:e${ref.episode}';
        if ((local.isNotEmpty && work != key) || local.containsKey(id)) return;
        work = key;
        local[id] = _episodeKey(card.id, entry.key);
      }
    }
    if (!work.startsWith(api.prefix) && !work.startsWith('tmdb:')) return;
    final detail = await api.detail(work);
    if (isMovieKind(detail.kind) != card.isMovie) return;
    if (work.startsWith(api.prefix) && !detail.genres.any(_animationGenre)) {
      return;
    }
    final episodes = detail.episodes
        .where(
          (e) =>
              (!anilist || local.containsKey(e.id)) &&
              e.airDate?.isAfter(DateTime.now()) != true &&
              (card.isMovie || e.seasonNumber > 0),
        )
        .toList();
    // Les anciennes instances peuvent omettre tous les compteurs. Parcourir
    // les épisodes en série et s'arrêter dès la première preuve.
    final indexed = episodes.reversed.where((e) => e.sourceCount > 0);
    for (final ep in indexed.isEmpty ? episodes.reversed : indexed) {
      final target = await api.alias(ep.id) ?? ep.id;
      if (await check(target, local[ep.id] ?? ep.id)) return;
    }
  }

  Future<void> _once(String source, String key, Future<void> Function() work) =>
      _checking.putIfAbsent(
        (source, key),
        () => _checks.withResource(work).whenComplete(() {
          _checking.remove((source, key));
        }),
      );

  Future<List<AnimeCard>> _verified(
    Iterable<AnimeCard> candidates, {
    SourcePlugin? owner,
    Set<String> unimported = const {},
    Future<void> Function(List<AnimeCard>)? onPartial,
    bool interactive = false,
  }) async {
    final cards = {
      for (final c in candidates)
        if (c.status != 'not_yet_released') c.id: c,
    };
    if (cards.isEmpty) return [];
    // Une preuve de sous-titres ne prouve pas qu'un résultat d'instance
    // est animé. Contrôler le type avant de le proposer à Nyaa ou de l'importer.
    await Future.wait([
      for (final id in cards.keys.toList())
        if (id.startsWith('tmdb:'))
          _checks.withResource(() async {
            if (await _optional(() => metadata.isAnimation(id)) != true) {
              cards.remove(id);
            }
          }),
    ]);
    if (cards.isEmpty) return [];
    final plugins = (await store.all()).where((p) => p.active).toList();
    final known = await confirmedIds();
    final missing = cards.values.where((c) => !known.contains(c.id)).toList();
    if (onPartial != null && known.isNotEmpty && !store.db.isClosing) {
      final ready = cards.values.where((c) => known.contains(c.id)).toList();
      if (ready.isNotEmpty) await onPartial(ready);
    }
    if (missing.isEmpty) return cards.values.toList();
    if (plugins.any((p) => p.isNyaa)) {
      final public = cards.values
          .where(
            (c) =>
                c.id.startsWith('anilist:') || c.id.startsWith('tmdb:movie:'),
          )
          .toList();
      final unchecked = public.where((c) => !known.contains(c.id)).toList();
      if (unchecked.isNotEmpty) {
        // Garder les homonymes déjà confirmés dans la comparaison locale.
        final targets = [
          ...unchecked,
          ...public.where((c) => known.contains(c.id)),
        ];
        Future<void> record(Set<String> found) async {
          if (found.isEmpty || store.db.isClosing) return;
          final added = unchecked
              .where((c) => found.contains(c.id) && !known.contains(c.id))
              .toList();
          if (added.isEmpty) return;
          final now = DateTime.now().toUtc();
          await _record([
            for (final c in added)
              VostfrProof(
                source: 'nyaa',
                animeId: c.id,
                episodeId: '',
                checkedAt: now,
              ),
          ]);
          known.addAll(added.map((c) => c.id));
          if (onPartial != null &&
              !store.db.isClosing &&
              (await store.all()).any((p) => p.isNyaa && p.active)) {
            await onPartial(added);
          }
        }

        final found = await _optional(
          () => onPartial == null
              ? nyaa.available(targets, metadata.numbering)
              : nyaa.availableProgressive(
                  targets,
                  metadata.numbering,
                  interactive: interactive,
                  onPartial: record,
                ),
        );
        if (found != null) await record(found);
      }
    }
    if (store.db.isClosing) return [];
    await Future.wait([
      for (final plugin in plugins)
        if (!plugin.isNyaa &&
            (owner == null || _sourceKey(plugin) == _sourceKey(owner)))
          for (final card in missing)
            if (!known.contains(card.id) && !unimported.contains(card.id))
              _optional(() async {
                await _once(
                  _sourceKey(plugin),
                  card.id,
                  () => _confirmApi(plugin, card),
                );
                if (onPartial != null &&
                    !store.db.isClosing &&
                    !known.contains(card.id) &&
                    (await confirmedIds()).contains(card.id) &&
                    known.add(card.id)) {
                  await onPartial([card]);
                }
              }),
    ]);
    final ids = await confirmedIds();
    return cards.values.where((c) => ids.contains(c.id)).toList();
  }

  Future<List<HomeSection>> _visibleSections(List<HomeSection> sections) async {
    final proofs = await _proofs();
    final ids = proofs.map((p) => p.animeId).toSet();
    final now = DateTime.now().toUtc();
    final releases = {
      for (final p in proofs)
        if (p.source == 'nyaa' &&
            p.publishedAt != null &&
            !p.publishedAt!.isAfter(now) &&
            now.difference(p.publishedAt!) <= const Duration(days: 7))
          p.episodeId: p.publishedAt!,
    };
    final visible = <HomeSection>[];
    for (final section in sections) {
      if (section.key == _calendarKey ||
          section.key == 'nyaa' ||
          section.key.endsWith(':latest_episodes')) {
        continue;
      }
      final latest = section.key == 'latest_episodes';
      final items = <AnimeCard>[];
      final numbers = <String, int>{};
      final dates = <String, DateTime>{};
      for (final c in section.items) {
        if (!ids.contains(c.id)) continue;
        if (latest) {
          final number = section.episodeNumbers[c.id];
          if (number == null || number <= 0 || c.isMovie) continue;
          final published = releases[_episodeKey(c.id, number)];
          if (published == null) continue;
          numbers[c.id] = number;
          dates[c.id] = published;
        }
        items.add(c);
      }
      if (latest) {
        items.sort((a, b) => dates[b.id]!.compareTo(dates[a.id]!));
      }
      if (items.isNotEmpty) {
        visible.add(
          HomeSection(
            key: section.key,
            title: section.title,
            items: items,
            episodeNumbers: numbers,
            airedAt: dates,
          ),
        );
      }
    }
    return visible;
  }

  Future<List<HomeSection>> _refreshVerified(
    List<HomeSection> sections,
    int revision,
  ) async {
    final db = store.db;
    await (db.delete(db.cachedVersions)..where(
          (v) => v.checkedAt.isSmallerThanValue(
            DateTime.now().toUtc().subtract(_versionLife),
          ),
        ))
        .go();
    // Garder le repère historique des épisodes vus. Seules les preuves
    // fraîches de _proofs() peuvent alimenter la découverte ou « À suivre ».
    await db.customUpdate(
      '''DELETE FROM vostfr_proofs WHERE checked_at < unixepoch() - ${_proofLife.inSeconds}
      AND NOT EXISTS (SELECT 1 FROM episode_progress_table p WHERE p.episode_id=vostfr_proofs.episode_id
      AND p.anime_id=vostfr_proofs.anime_id AND NOT p.is_deleted)''',
      updates: {db.vostfrProofs},
    );
    final calendar = sections
        .where((s) => s.key == 'latest_episodes')
        .firstOrNull;
    final regular = sections.where((s) => s.key != 'latest_episodes').toList();
    // Une page manquante ou une réédition ne doit pas écraser le dernier
    // numéro confirmé ni la première date de publication de cet épisode.
    final previous = (await _visibleSections(
      await cache.watchHomeSections().first,
    )).where((s) => s.key == 'latest_episodes').firstOrNull;
    HomeSection? latest = previous;
    if (calendar != null &&
        (await store.all()).any((p) => p.active && p.isNyaa)) {
      final incoming = await _optional(
        () => nyaa.published(calendar, metadata.numbering),
      );
      if (incoming != null) {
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
            if (numbers[e.key] == e.value &&
                incoming.airedAt.containsKey(e.key))
              VostfrProof(
                source: 'nyaa',
                animeId: e.key,
                episodeId: _episodeKey(e.key, e.value),
                checkedAt: now,
                publishedAt: dates[e.key],
              ),
        ]);
        latest = HomeSection(
          key: calendar.key,
          title: calendar.title,
          items: calendar.items,
          episodeNumbers: numbers,
          airedAt: dates,
        );
      }
    }
    final eligible = (await _verified(regular.expand((s) => s.items)))
        .map((c) => c.id)
        .toSet();
    final progress = await viewing();
    // Rattraper les tendances écartées sans modifier l'ordre du classement.
    // La grille déduplique ensuite les identifiants si elle relit une page.
    for (final (index, section) in regular.indexed) {
      if (!const {
        'top_month',
        'current_season',
        'movies',
      }.contains(section.key)) {
        continue;
      }
      final items = {
        for (final c in section.items)
          if (eligible.contains(c.id)) c.id: c,
      };
      final target = section.key == 'top_month'
          ? 10
          : items.length.clamp(1, 20);
      for (
        var page = 2;
        page <= 3 &&
            items.values.where((c) => progress[c.id]?.hide(c) != true).length <
                target &&
            section.items.length >= (section.key == 'top_month' ? 10 : 20);
        page++
      ) {
        final more = await _optional(() => categoryPage(section.key, page));
        if (more == null) break;
        items.addEntries(more.items.map((c) => MapEntry(c.id, c)));
        eligible.addAll(items.keys);
        if (!more.hasNext) break;
      }
      regular[index] = HomeSection(
        key: section.key,
        title: section.title,
        items: items.values.toList(),
      );
    }
    final visible = await _visibleSections([
      for (final section in regular)
        HomeSection(
          key: section.key,
          title: section.title,
          items: section.items.where((c) => eligible.contains(c.id)).toList(),
        ),
      ?latest,
    ]);
    if (revision != _revision) return watchHomeSections().first;
    await cache.replaceHomeSections([
      ...visible,
      if (calendar != null)
        HomeSection(
          key: _calendarKey,
          title: 'Diffusions',
          items: calendar.items,
          episodeNumbers: calendar.episodeNumbers,
          airedAt: calendar.airedAt,
        ),
    ]);
    return _personalize(visible, progress);
  }

  Future<List<ContinueWatchingItem>> _nextEpisodes() async {
    final sections = await cache.watchHomeSections().first;
    final calendar = sections.where((s) => s.key == _calendarKey).firstOrNull;
    if (calendar == null) return [];
    final next = await cache.watchNextEpisodes(calendar).first;
    if (next.isEmpty) return [];
    final confirmed = (await _proofs()).map((p) => p.episodeId).toSet();
    final plugins = (await store.all()).where((p) => p.active).toList();
    final cards = {for (final c in calendar.items) c.id: c};
    await Future.wait(
      next.where((e) => !confirmed.contains(e.episodeId)).map((item) async {
        final c = cards[item.animeId]!;
        final ep = Episode(
          id: item.episodeId,
          seasonNumber: 1,
          episodeNumber: item.episodeNumber,
        );
        for (final plugin in plugins) {
          await _optional(
            () => _once(_sourceKey(plugin), ep.id, () async {
              if (!plugin.isNyaa) return _confirmApi(plugin, c, exact: ep);
              final anime = _forEpisode(c, ep.episodeNumber);
              await _versions(
                plugin,
                c.id,
                ep.id,
                () => _nyaaSources(anime, ep, const Preferences()),
                confirmVostfr: true,
              );
            }),
          );
        }
      }),
    );
    final valid = (await _proofs()).map((p) => p.episodeId).toSet();
    return distinctSeries(
      next.where((e) => valid.contains(e.episodeId)),
      (e) => e.animeId,
    );
  }
}
