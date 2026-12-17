part of 'browse_screen.dart';

typedef _Select = void Function(String? filter, String? genre);

bool _illustrated(AnimeCard card) =>
    (card.bannerImageUrl?.isNotEmpty ?? false) ||
    (card.coverImageUrl?.isNotEmpty ?? false);

Set<String> _labels(AnimeCard card) => card.genres
    .map(genreLabel)
    .where((g) => g.isNotEmpty && g.toLowerCase() != 'animation')
    .toSet();

class _BrowseHeader extends StatelessWidget {
  const _BrowseHeader({
    required this.filter,
    required this.genre,
    required this.genres,
    required this.select,
  });

  final String? filter;
  final String? genre;
  final List<String> genres;
  final _Select select;

  static const _formats = {null: 'Tout', 'series': 'Séries', 'movies': 'Films'};

  void _format(String? value) => select(value, value == null ? null : genre);

  void _filters(BuildContext context, {bool onlyGenres = false}) {
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      backgroundColor: context.palette.surface,
      builder: (context) {
        Widget option(String label, bool active, VoidCallback onTap) =>
            ListTile(
              selected: active,
              title: Text(label),
              trailing: active ? const Icon(Icons.check_rounded) : null,
              onTap: () {
                Navigator.pop(context);
                onTap();
              },
            );
        return SafeArea(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!onlyGenres) ...[
                  for (final format in _formats.entries)
                    option(
                      format.value,
                      filter == format.key,
                      () => _format(format.key),
                    ),
                  const Divider(),
                ],
                option(
                  'Tous les genres',
                  genre == null,
                  () => select(filter, null),
                ),
                for (final g in genres)
                  option(
                    g,
                    genre != null &&
                        genreLabel(genre!).toLowerCase() == g.toLowerCase(),
                    () => select(filter, g),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final theme = Theme.of(context);
    Widget chip(
      String label,
      bool selected,
      VoidCallback onPressed, {
      bool menu = false,
    }) {
      final color = selected ? theme.colorScheme.onPrimary : p.textHigh;
      return Semantics(
        selected: selected,
        child: OutlinedButton(
          onPressed: onPressed,
          style: OutlinedButton.styleFrom(
            foregroundColor: color,
            backgroundColor: selected ? p.galleryAccent : null,
            side: selected
                ? BorderSide.none
                : BorderSide(color: p.hairline.withValues(alpha: .68)),
            padding: const EdgeInsets.symmetric(
              horizontal: Space.sm,
              vertical: Space.xs,
            ),
            minimumSize: const Size(0, 36),
            textStyle: theme.textTheme.labelLarge?.copyWith(fontSize: 13),
          ),
          child: menu
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(child: Text(label)),
                    const Icon(Icons.expand_more_rounded, size: 16),
                  ],
                )
              : Text(label),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: phoneGutter),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PhoneCatalogHeading(
            'Explorer',
            icon: Icons.tune_rounded,
            tooltip: 'Filtres',
            onPressed: () => _filters(context),
          ),
          ClayTappable(
            onTap: () => showSearchOverlay(context),
            hoverLift: 0,
            builder: (_, _, _) => Container(
              decoration: BoxDecoration(
                color: p.surfaceRaised,
                borderRadius: Radii.rPill,
              ),
              constraints: const BoxConstraints(minHeight: 48),
              padding: const EdgeInsets.symmetric(
                horizontal: Space.md,
                vertical: Space.xs,
              ),
              child: Row(
                children: [
                  Icon(Icons.search_rounded, color: p.textMid, size: 22),
                  const SizedBox(width: Space.xs),
                  Expanded(
                    child: Text(
                      'Rechercher une œuvre',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontSize: 15,
                        height: 1.3,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: Space.xs,
            children: [
              for (final format in _formats.entries)
                chip(
                  format.value,
                  filter == format.key && (genre == null || filter != null),
                  () => _format(format.key),
                ),
              if (genres.isNotEmpty || genre != null)
                chip(
                  genre == null ? 'Genres' : genreLabel(genre!),
                  genre != null,
                  () => _filters(context, onlyGenres: true),
                  menu: true,
                ),
            ],
          ),
          const SizedBox(height: 10),
        ],
      ),
    );
  }
}

class _Discovery extends StatelessWidget {
  const _Discovery({required this.cards, required this.select});
  final List<AnimeCard> cards;
  final _Select select;

  @override
  Widget build(BuildContext context) {
    final groups = <String, List<AnimeCard>>{};
    final movies = <AnimeCard>[];
    final series = <AnimeCard>[];
    AnimeCard? featured;
    for (final card in cards) {
      (card.isMovie ? movies : series).add(card);
      final labels = _labels(card);
      for (final label in labels) {
        (groups[label] ??= []).add(card);
      }
      if (labels.isEmpty || !_illustrated(card)) continue;
      if (featured == null ||
          (!(featured.bannerImageUrl?.isNotEmpty ?? false) &&
              (card.bannerImageUrl?.isNotEmpty ?? false))) {
        featured = card;
      }
    }
    final genre = featured == null ? null : _labels(featured).first;
    final genres =
        groups.keys.where((g) => g != genre && groups[g]!.length >= 2).toList()
          ..sort((a, b) => groups[b]!.length.compareTo(groups[a]!.length));
    final rows = [
      if (movies.isNotEmpty)
        _BrowseRow('Films d’animation', movies, () => select('movies', null)),
      for (final g in genres.take(6))
        _BrowseRow(g, groups[g]!, () => select(null, g)),
      if (series.isNotEmpty)
        _BrowseRow('Séries', series, () => select('series', null)),
    ];
    return SliverMainAxisGroup(
      slivers: [
        if (featured != null && genre != null)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: phoneGutter),
              child: AnimeContextMenu(
                card: featured,
                child: PhoneCatalogBanner(
                  card: featured,
                  title: genre,
                  subtitle: featured.displayTitle,
                  onTap: () => select(null, genre),
                ),
              ),
            ),
          ),
        SliverList.builder(
          itemCount: rows.length,
          itemBuilder: (_, i) => rows[i],
        ),
      ],
    );
  }
}

class _BrowseRow extends ConsumerWidget {
  const _BrowseRow(this.title, this.cards, this.onSeeAll);
  final String title;
  final List<AnimeCard> cards;
  final VoidCallback onSeeAll;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final progress = ref.watch(viewingProvider).valueOrNull;
    final p = context.palette;
    final width = ((MediaQuery.sizeOf(context).width - 60) / 3).clamp(
      96.0,
      140.0,
    );
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: phoneGutter),
          child: PhoneSectionHeading(title, 'Voir tout', onTap: onSeeAll),
        ),
        SizedBox(
          height: width / MediaRatio.poster,
          child: ListView.separated(
            key: PageStorageKey(title),
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: phoneGutter),
            itemCount: cards.length.clamp(0, 16),
            separatorBuilder: (_, _) => const SizedBox(width: 10),
            itemBuilder: (_, i) {
              final card = cards[i];
              final poster = card.coverImageUrl?.isNotEmpty ?? false;
              final fraction = progress?[card.id]?.fraction(card);
              final art = poster
                  ? SmartImage(
                      url: card.coverImageUrl,
                      tone: animeTone(p, card.colorHex),
                    )
                  : ExcludeSemantics(
                      child: Container(
                        color: p.surfaceRaised,
                        alignment: Alignment.center,
                        padding: const EdgeInsets.all(Space.xs),
                        child: Text(
                          card.displayTitle,
                          textAlign: TextAlign.center,
                          maxLines: 4,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    );
              return AnimeContextMenu(
                card: card,
                child: ClayTappable(
                  semanticLabel: card.displayTitle,
                  hoverLift: 0,
                  onTap: () => context.push('/catalog/${card.id}', extra: card),
                  builder: (_, _, _) => ClipRRect(
                    borderRadius: Radii.rSm,
                    child: SizedBox(
                      width: width,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          art,
                          if (fraction != null && fraction > 0)
                            Positioned(
                              left: Space.xs,
                              right: Space.xs,
                              bottom: Space.xs,
                              child: ClayProgressBar(
                                value: fraction,
                                height: 4,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
