part of 'library_screen.dart';

const _kindLabels = {
  LibraryKind.all: 'Tout',
  LibraryKind.series: 'Séries',
  LibraryKind.movies: 'Films',
  LibraryKind.favorites: 'Favoris',
};

const _sortLabels = {
  LibrarySort.updated: 'Récents',
  LibrarySort.title: 'Titre',
  LibrarySort.score: 'Note personnelle',
  LibrarySort.episodes: 'Épisodes vus',
};

class _LibraryControls extends ConsumerWidget {
  const _LibraryControls({
    required this.phone,
    required this.kindCounts,
    required this.statusCounts,
    required this.resultCount,
    required this.onClear,
    required this.onRandom,
  });

  final bool phone;
  final Map<LibraryKind, int> kindCounts;
  final Map<WatchStatus?, int> statusCounts;
  final int resultCount;
  final VoidCallback? onClear;
  final VoidCallback? onRandom;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context).textTheme;
    final total = kindCounts[LibraryKind.all]!;
    final status = ref.watch(libraryFilterProvider);
    final sort = ref.watch(librarySortProvider);
    final scaler = MediaQuery.textScalerOf(context);
    void add() => AppShell.navigate(context, '/browse');

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= scaler.scale(900);
        final compact = constraints.maxWidth < scaler.scale(500);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: Space.md,
              runSpacing: Space.md,
              children: [
                Wrap(
                  spacing: Space.xs,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      phone ? 'Recherche' : 'Ma bibliothèque',
                      style: compact
                          ? theme.headlineMedium
                          : theme.displayMedium,
                    ),
                    Text(
                      total == 1 ? '1 titre' : '$total titres',
                      style: compact ? theme.bodySmall : theme.bodyMedium,
                    ),
                  ],
                ),
                SizedBox(
                  width: wide ? scaler.scale(448) : constraints.maxWidth,
                  child: Row(
                    children: [
                      const Expanded(child: _LibrarySearch()),
                      const SizedBox(width: Space.sm),
                      if (compact)
                        ClayIconButton(
                          icon: Icons.add_rounded,
                          tooltip: 'Ajouter',
                          onPressed: add,
                        )
                      else
                        ClayButton(
                          icon: Icons.add_rounded,
                          label: 'Ajouter',
                          onPressed: add,
                        ),
                    ],
                  ),
                ),
              ],
            ),
            SizedBox(height: wide ? Space.lg : Space.sm),
            DecoratedBox(
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(color: context.palette.hairline),
                ),
              ),
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: Space.md,
                children: [
                  _KindTabs(counts: kindCounts, compact: compact),
                  SizedBox(
                    width: wide ? null : constraints.maxWidth,
                    child: Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: wide ? Space.md : Space.xxs,
                      children: [
                        _LibraryMenu<WatchStatus?>(
                          tooltip: 'Filtrer par statut',
                          icon: Icons.tune_rounded,
                          labels: const {
                            null: 'Tous les statuts',
                            ..._statusLabels,
                          },
                          counts: statusCounts,
                          value: status,
                          onChanged: (value) =>
                              ref.read(libraryFilterProvider.notifier).state =
                                  value,
                        ),
                        _LibraryMenu<LibrarySort>(
                          tooltip: 'Trier par',
                          icon: Icons.sort_rounded,
                          labels: _sortLabels,
                          value: sort,
                          onChanged: (value) =>
                              ref.read(librarySortProvider.notifier).state =
                                  value,
                        ),
                        ClayIconButton(
                          icon: Icons.shuffle_rounded,
                          variant: ClayVariant.ghost,
                          tooltip: 'Au hasard',
                          onPressed: onRandom,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (onClear != null)
              Wrap(
                spacing: Space.sm,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    resultCount == 1 ? '1 résultat' : '$resultCount résultats',
                    style: theme.bodyMedium,
                  ),
                  TextButton(
                    onPressed: onClear,
                    child: const Text('Effacer les filtres'),
                  ),
                ],
              ),
          ],
        );
      },
    );
  }
}

class _LibrarySearch extends ConsumerStatefulWidget {
  const _LibrarySearch();

  @override
  ConsumerState<_LibrarySearch> createState() => _LibrarySearchState();
}

class _LibrarySearchState extends ConsumerState<_LibrarySearch> {
  final _field = FocusNode();
  late final _controller = TextEditingController(
    text: ref.read(librarySearchProvider),
  );

  @override
  void dispose() {
    _controller.dispose();
    _field.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(librarySearchProvider, (_, next) {
      if (next != _controller.text) {
        _controller.value = TextEditingValue(
          text: next,
          selection: TextSelection.collapsed(offset: next.length),
        );
      }
    });
    return ClayTextField(
      controller: _controller,
      focusNode: _field,
      hintText: 'Dans ma bibliothèque',
      icon: Icons.search_rounded,
      trailing: ref.watch(librarySearchProvider).isEmpty
          ? null
          : ClayIconButton(
              icon: Icons.close_rounded,
              variant: ClayVariant.ghost,
              tooltip: 'Effacer la recherche',
              onPressed: () {
                ref.read(librarySearchProvider.notifier).state = '';
                _field.requestFocus();
              },
            ),
      onChanged: (q) => ref.read(librarySearchProvider.notifier).state = q,
    );
  }
}

class _KindTabs extends ConsumerWidget {
  const _KindTabs({required this.counts, required this.compact});

  final Map<LibraryKind, int> counts;
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final active = ref.watch(libraryKindProvider);
    final p = context.palette;
    final theme = Theme.of(context).textTheme;
    final style = compact ? theme.labelMedium : theme.titleSmall;
    final accent = p.isDark ? p.accentSoft : p.brandDeep;
    return Wrap(
      spacing: compact ? Space.sm : Space.lg,
      children: [
        for (final kind in LibraryKind.values)
          Semantics(
            selected: active == kind,
            child: ClayTappable(
              onTap: () => ref.read(libraryKindProvider.notifier).state = kind,
              hoverLift: 0,
              builder: (context, hovered, pressed) => AnimatedContainer(
                duration: Motion.duration(context, Motion.fast),
                curve: Motion.standard,
                constraints: const BoxConstraints(minHeight: 48, minWidth: 44),
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(
                      color: active == kind ? accent : Colors.transparent,
                      width: 3,
                    ),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (kind == LibraryKind.favorites) ...[
                      Icon(
                        Icons.favorite_border_rounded,
                        size: 16,
                        color: p.textMid,
                      ),
                      const SizedBox(width: Space.xxs),
                    ],
                    Flexible(
                      child: Text(
                        _kindLabels[kind]!,
                        style: style?.copyWith(
                          color: active == kind || hovered
                              ? p.textHigh
                              : p.textMid,
                        ),
                      ),
                    ),
                    if (!compact) ...[
                      const SizedBox(width: Space.xs),
                      Text('${counts[kind]}', style: theme.bodySmall),
                    ],
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _LibraryMenu<T> extends StatelessWidget {
  const _LibraryMenu({
    required this.tooltip,
    required this.icon,
    required this.labels,
    required this.value,
    required this.onChanged,
    this.counts,
  });

  final String tooltip;
  final IconData icon;
  final Map<T, String> labels;
  final T value;
  final ValueChanged<T> onChanged;
  final Map<T, int>? counts;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final theme = Theme.of(context).textTheme;
    // Le record distingue le choix « Tous les statuts » (null,) de la
    // fermeture du menu sans sélection (null).
    return PopupMenuButton<(T,)>(
      tooltip: tooltip,
      color: p.surfaceHigh,
      initialValue: (value,),
      onSelected: (choice) => onChanged(choice.$1),
      popUpAnimationStyle: Motion.reduced(context)
          ? AnimationStyle.noAnimation
          : null,
      itemBuilder: (context) => [
        for (final entry in labels.entries)
          PopupMenuItem(
            value: (entry.key,),
            child: Row(
              children: [
                Expanded(child: Text(entry.value)),
                if (counts != null) ...[
                  const SizedBox(width: Space.sm),
                  Text('${counts![entry.key]}', style: theme.bodySmall),
                ],
              ],
            ),
          ),
      ],
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: p.textMid),
            const SizedBox(width: Space.xxs),
            Flexible(child: Text(labels[value]!, style: theme.labelMedium)),
            const SizedBox(width: Space.xxs),
            Icon(Icons.expand_more_rounded, size: 16, color: p.textMid),
          ],
        ),
      ),
    );
  }
}
