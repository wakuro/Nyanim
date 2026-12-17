part of 'library_screen.dart';

// Ne pas laisser un titre long réduire la hauteur de son affiche. Le texte
// agrandi dispose d’une seconde ligne, y compris dans le rail de découverte.
int _lines(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(14) > 16 ? 2 : 1;

double _tileHeight(BuildContext context, double width) {
  final scaler = MediaQuery.textScalerOf(context);
  final text = Theme.of(context).textTheme;
  double line(TextStyle style) =>
      (scaler.scale(style.fontSize!) * style.height!).ceilToDouble();
  return width / MediaRatio.poster +
      Space.md +
      _lines(context) * (line(text.titleSmall!) + line(text.bodySmall!));
}

class _LibraryGrid extends StatelessWidget {
  const _LibraryGrid({required this.entries, required this.onFavorite});

  final List<_Entry> entries;
  final ValueChanged<String> onFavorite;

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    return SliverLayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.crossAxisExtent;
        final gap = width < 600 ? Space.sm : Space.md;
        final count = ((width + gap) / (scaler.scale(188) + gap)).ceil();
        final columns = width < 480 ? min(2, count) : count;
        final tileWidth = (width + gap) / columns - gap;
        return SliverGrid.builder(
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisSpacing: Space.lg,
            crossAxisSpacing: gap,
            mainAxisExtent: _tileHeight(context, tileWidth),
          ),
          itemCount: entries.length,
          itemBuilder: (_, i) {
            final entry = entries[i];
            final id = entry.state.animeId;
            return _LibraryTile(
              key: ValueKey(id),
              card: entry.card,
              state: entry.state,
              onAction: () => onFavorite(id),
            );
          },
        );
      },
    );
  }
}

String _caption(AnimeCard? card, UserAnimeState? state) {
  final total = card?.episodeCount ?? 0;
  final seen = state?.episodesWatched ?? 0;
  final bits = [
    if (state != null) _statusLabels[state.status]!,
    if (card?.isMovie == true)
      'Film'
    else if (seen > 0 && state?.status != WatchStatus.completed)
      total >= seen
          ? '$seen/$total ép.'
          : '$seen ép. ${seen == 1 ? 'vu' : 'vus'}'
    else ...[
      if (state == null && card != null)
        card.kind == 'tv' ? 'Série' : kindLabel(card.kind),
      if (total > 0) '$total ép.',
    ],
  ];
  return bits.join(' · ');
}

/// Les deux cibles sont sœurs : au clavier comme au toucher, le cœur ne
/// déclenche jamais le lien de la fiche. Dans le rail, le + occupe sa place.
class _LibraryTile extends ConsumerStatefulWidget {
  const _LibraryTile({
    super.key,
    required this.card,
    this.state,
    this.railCaption,
    required this.onAction,
  });
  final AnimeCard? card;
  final UserAnimeState? state;
  final String? railCaption;
  final VoidCallback onAction;

  @override
  ConsumerState<_LibraryTile> createState() => _LibraryTileState();
}

class _LibraryTileState extends ConsumerState<_LibraryTile> {
  bool _hovered = false;
  bool _focused = false;
  int _attempt = 0;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final theme = Theme.of(context);
    final state = widget.state;
    final id = state?.animeId ?? widget.card!.id;
    if (widget.card != null && publicWork(id)) {
      ref.watch(cardArtworkProvider(id));
    }
    final title = widget.card?.displayTitle ?? 'Œuvre suivie';
    final rail = widget.railCaption != null;
    final seen = state?.episodesWatched ?? 0;
    final total = widget.card?.episodeCount ?? 0;
    final favorite = state?.isFavorite ?? false;
    final action = state == null
        ? 'Ajouter $title à ma liste'
        : favorite
        ? 'Retirer $title des favoris'
        : 'Ajouter $title aux favoris';
    final showAction =
        state == null ||
        favorite ||
        _hovered ||
        _focused ||
        !rail &&
            (AppShell.isPhone(context) ||
                MediaQuery.sizeOf(context).width < 700 ||
                !WidgetsBinding.instance.mouseTracker.mouseIsConnected);
    void open() => context.push('/catalog/$id', extra: widget.card);
    final tile = MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Focus(
        canRequestFocus: false,
        onFocusChange: (focused) => setState(() => _focused = focused),
        child: Stack(
          fit: StackFit.expand,
          children: [
            ClayTappable(
              semanticLabel: rail ? title : null,
              hoverLift: 0,
              onTap: open,
              builder: (context, hovered, pressed) => Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ClipRRect(
                    borderRadius: Radii.rSm,
                    child: AspectRatio(
                      aspectRatio: MediaRatio.poster,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          AnimatedScale(
                            scale:
                                hovered &&
                                    !MediaQuery.disableAnimationsOf(context)
                                ? 1.035
                                : 1,
                            duration: MediaQuery.disableAnimationsOf(context)
                                ? Duration.zero
                                : Motion.fast,
                            child: SmartImage(
                              key: ValueKey(_attempt),
                              url: widget.card?.coverImageUrl,
                              onRetry: () => setState(() => _attempt++),
                            ),
                          ),
                          if (rail &&
                              widget.railCaption != title &&
                              widget.card?.coverImageUrl?.isNotEmpty != true)
                            Align(
                              alignment: Alignment.bottomLeft,
                              child: Padding(
                                padding: const EdgeInsets.all(Space.xs),
                                child: Text(
                                  title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.titleSmall,
                                ),
                              ),
                            ),
                          if (!rail &&
                              seen > 0 &&
                              seen < total &&
                              widget.card?.isMovie == false &&
                              state?.status != WatchStatus.completed)
                            Positioned(
                              left: 0,
                              right: 0,
                              bottom: 0,
                              child: Container(
                                padding: const EdgeInsets.fromLTRB(
                                  Space.sm,
                                  Space.xl,
                                  Space.sm,
                                  Space.sm,
                                ),
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    begin: Alignment.topCenter,
                                    end: Alignment.bottomCenter,
                                    colors: [
                                      p.onAccent.withValues(alpha: 0),
                                      p.onAccent.withValues(alpha: .8),
                                    ],
                                  ),
                                ),
                                child: ClayProgressBar(
                                  value: seen / total,
                                  height: 4,
                                  trackColor: Colors.white38,
                                  color: p.accentGlow,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: Space.xs),
                  if (rail)
                    Text(
                      widget.railCaption!,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontSize: 13,
                        height: 1.35,
                      ),
                      maxLines: _lines(context),
                      overflow: TextOverflow.ellipsis,
                    )
                  else ...[
                    Text(
                      title,
                      style: theme.textTheme.titleSmall,
                      maxLines: _lines(context),
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: Space.xxs),
                    Text(
                      _caption(widget.card, state),
                      style: theme.textTheme.bodySmall,
                      maxLines: _lines(context),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ],
              ),
            ),
            Positioned(
              top: 0,
              right: 0,
              child: IgnorePointer(
                ignoring: !showAction,
                child: Opacity(
                  opacity: showAction ? 1 : 0,
                  alwaysIncludeSemantics: true,
                  child: IconButton(
                    tooltip: action,
                    onPressed: widget.onAction,
                    style: IconButton.styleFrom(
                      minimumSize: const Size.square(48),
                      padding: EdgeInsets.zero,
                      visualDensity: VisualDensity.standard,
                    ),
                    icon: Container(
                      width: 32,
                      height: 32,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: p.onAccent.withValues(alpha: .88),
                      ),
                      child: Icon(
                        state == null
                            ? Icons.add_rounded
                            : favorite
                            ? Icons.favorite_rounded
                            : Icons.favorite_border_rounded,
                        size: 19,
                        color: favorite ? p.accentSoft : Colors.white,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
    // Le menu local reste accessible pendant le chargement des métadonnées.
    return AnimeContextMenu(
      card:
          widget.card ??
          AnimeCard(id: id, canonicalTitle: title, kind: '', status: ''),
      onOpen: open,
      child: tile,
    );
  }
}
