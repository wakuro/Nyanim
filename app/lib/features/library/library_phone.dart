part of 'library_screen.dart';

class _PhoneHeader extends StatelessWidget {
  const _PhoneHeader({
    required this.status,
    required this.statuses,
    required this.searching,
    required this.onSearch,
    required this.onStatus,
  });

  final WatchStatus? status;
  final Set<WatchStatus> statuses;
  final bool searching;
  final VoidCallback onSearch;
  final ValueChanged<WatchStatus?> onStatus;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final text = Theme.of(context).textTheme;
    const mainTabs = {
      WatchStatus.watching: 'En cours',
      WatchStatus.planToWatch: 'À voir',
      WatchStatus.completed: 'Terminés',
      null: 'Favoris',
    };
    final extraTabs = {
      for (final s in [WatchStatus.onHold, WatchStatus.dropped])
        if (statuses.contains(s) || status == s) s: _statusLabels[s]!,
    };
    final tabs = statuses.any(mainTabs.containsKey)
        ? {...mainTabs, ...extraTabs}
        : {...extraTabs, ...mainTabs};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Semantics(
                    header: true,
                    child: Text(
                      'Bibliothèque',
                      style: text.displaySmall?.copyWith(letterSpacing: -1.6),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: Space.xs),
            IconButton.filledTonal(
              tooltip: searching ? 'Fermer la recherche' : 'Rechercher',
              style: IconButton.styleFrom(
                backgroundColor: p.surfaceRaised,
                foregroundColor: p.textHigh,
              ),
              onPressed: onSearch,
              icon: Icon(
                searching ? Icons.close_rounded : Icons.search_rounded,
                size: 24,
              ),
            ),
          ],
        ),
        if (!searching) ...[
          const SizedBox(height: Space.md),
          DecoratedBox(
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: p.hairline)),
            ),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final entry in tabs.entries) ...[
                    if (entry.key != tabs.keys.first)
                      const SizedBox(width: Space.lg),
                    Semantics(
                      selected: entry.key == status,
                      child: ClayTappable(
                        hoverLift: 0,
                        onTap: () => onStatus(entry.key),
                        builder: (context, hovered, _) => AnimatedContainer(
                          duration: Motion.duration(context, Motion.fast),
                          curve: Motion.standard,
                          alignment: Alignment.center,
                          constraints: const BoxConstraints(
                            minHeight: 48,
                            minWidth: 44,
                          ),
                          decoration: BoxDecoration(
                            border: Border(
                              bottom: BorderSide(
                                width: 3,
                                color: entry.key == status
                                    ? p.galleryAccent
                                    : Colors.transparent,
                              ),
                            ),
                          ),
                          child: Text(
                            entry.value,
                            style: text.titleSmall?.copyWith(
                              fontSize: 15,
                              letterSpacing: -.35,
                              color: entry.key == status || hovered
                                  ? p.galleryAccent
                                  : p.textMid,
                              fontWeight: entry.key == status
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ] else
          const SizedBox(height: Space.sm),
      ],
    );
  }
}

class _Collections extends ConsumerWidget {
  const _Collections({
    required this.entries,
    required this.onSeeAll,
    required this.onFavorite,
  });
  final List<_Entry> entries;
  final ValueChanged<LibraryKind> onSeeAll;
  final ValueChanged<String> onFavorite;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final activity = ref.watch(continueWatchingProvider);
    final byId = {for (final entry in entries) entry.state.animeId: entry};
    final positions = <String, ContinueWatchingItem>{};
    for (final item in activity.valueOrNull ?? const <ContinueWatchingItem>[]) {
      if (byId.containsKey(item.animeId) && item.progressSeconds > 0) {
        positions.putIfAbsent(item.animeId, () => item);
      }
    }
    final last = positions.values.firstOrNull;
    final groups = <LibraryKind, List<_Entry>>{};
    for (final entry in entries) {
      if (entry.state.animeId == last?.animeId) continue;
      final kind = switch (entry.card?.isMovie) {
        true => LibraryKind.movies,
        false => LibraryKind.series,
        null => LibraryKind.all,
      };
      (groups[kind] ??= []).add(entry);
    }
    final width = ((MediaQuery.sizeOf(context).width - 64) / 3).clamp(
      92.0,
      148.0,
    );
    final large = MediaQuery.textScalerOf(context).scale(14) > 16;
    final tileWidth = large ? min(220.0, width * 1.65) : width;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (last != null)
          Padding(
            padding: const EdgeInsets.only(
              left: 20,
              right: 20,
              bottom: Space.sm,
            ),
            child: _Resume(item: last, entry: byId[last.animeId]!),
          ),
        if (activity.hasError)
          TextButton(
            onPressed: () => ref.invalidate(continueWatchingProvider),
            child: const Text('Réessayer les reprises'),
          ),
        for (final kind in [
          LibraryKind.series,
          LibraryKind.movies,
          LibraryKind.all,
        ])
          if (groups[kind] case final group?)
            Padding(
              padding: const EdgeInsets.only(bottom: Space.xs),
              child: HomeRail(
                key: ValueKey(kind),
                title: switch (kind) {
                  LibraryKind.series => 'Séries en cours',
                  LibraryKind.movies =>
                    group.every((e) => positions.containsKey(e.state.animeId))
                        ? 'Films à reprendre'
                        : 'Films en cours',
                  _ => 'Autres titres',
                },
                trailing: TextButton(
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.only(left: Space.xs),
                    foregroundColor: context.palette.galleryAccent,
                  ),
                  onPressed: () => onSeeAll(kind),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(child: Text('Voir tout')),
                      Icon(Icons.chevron_right_rounded, size: 18),
                    ],
                  ),
                ),
                itemWidth: tileWidth,
                itemHeight:
                    tileWidth / MediaRatio.poster +
                    Space.xs +
                    _lines(context) *
                        MediaQuery.textScalerOf(context).scale(21),
                itemCount: group.length,
                itemBuilder: (_, i) {
                  final entry = group[i];
                  final id = entry.state.animeId;
                  final n = entry.state.episodesWatched;
                  final caption = switch (entry.card?.isMovie) {
                    false when n > 0 =>
                      n == 1 ? '1 épisode vu' : '$n épisodes vus',
                    _ =>
                      positions[id]?.timeLabel ??
                          entry.card?.displayTitle ??
                          'Œuvre suivie',
                  };
                  return _LibraryTile(
                    key: ValueKey(id),
                    card: entry.card,
                    state: entry.state,
                    railCaption: caption,
                    onAction: () => onFavorite(id),
                  );
                },
              ),
            ),
      ],
    );
  }
}

class _Resume extends ConsumerWidget {
  const _Resume({required this.item, required this.entry});
  final ContinueWatchingItem item;
  final _Entry entry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final label = [
      if (entry.card?.isMovie != true) item.episodeLabel(ref),
      item.timeLabel,
    ].join(' · ');
    return ContinueWatchingContextMenu(
      item: item,
      onMarkWatched: () => ref.read(markEpisodeWatchedProvider)(item),
      child: ClayTappable(
        onTap: () => item.resume(context),
        semanticLabel: 'Reprendre',
        hoverLift: 0,
        builder: (_, _, _) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ClipRRect(
              borderRadius: Radii.rSm,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: SmartImage(
                      url: item.wideImageUrl ?? entry.card?.bannerImageUrl,
                      backdrop: true,
                    ),
                  ),
                  Positioned.fill(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            p.onAccent.withValues(alpha: .96),
                            p.onAccent.withValues(alpha: .65),
                            p.onAccent.withValues(alpha: .13),
                          ],
                          stops: const [0, .5, 1],
                        ),
                      ),
                    ),
                  ),
                  Container(
                    constraints: BoxConstraints(
                      minHeight:
                          ((MediaQuery.sizeOf(context).width - 40) * .525)
                              .clamp(144.0, 208.0),
                    ),
                    padding: const EdgeInsets.all(18),
                    alignment: Alignment.centerLeft,
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                item.animeTitle,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: text.headlineMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -.8,
                                  color: Colors.white,
                                ),
                              ),
                              const SizedBox(height: Space.xxs),
                              Text(
                                label,
                                style: text.bodyMedium?.copyWith(
                                  height: 1.3,
                                  color: Colors.white,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const Icon(
                          Icons.chevron_right_rounded,
                          size: 26,
                          color: Colors.white,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (item.remainingSeconds != null) ...[
              const SizedBox(height: Space.sm),
              item.progressBar(context),
            ],
          ],
        ),
      ),
    );
  }
}
