part of 'hero_carousel.dart';

/// Les visuels suivent le doigt. Seul HeroCarousel valide le changement
/// d’œuvre, pour que le titre et les actions partagent toujours la même fiche.
class _PosterGallery extends StatefulWidget {
  const _PosterGallery({
    required this.items,
    required this.index,
    required this.reduceMotion,
    required this.onSelect,
    required this.onPlay,
    required this.onOpen,
    required this.onError,
  });

  final List<AnimeCard> items;
  final int index;
  final bool reduceMotion;
  final ValueChanged<int> onSelect;
  final VoidCallback onPlay, onOpen;
  final ValueChanged<String>? onError;

  @override
  State<_PosterGallery> createState() => _PosterGalleryState();
}

class _PosterGalleryState extends State<_PosterGallery>
    with SingleTickerProviderStateMixin {
  late final _offset = AnimationController.unbounded(vsync: this);
  double _drag = 0;
  bool _dragging = false;

  @override
  void dispose() {
    _offset.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(_PosterGallery old) {
    super.didUpdateWidget(old);
    final previous = old.items[old.index].id;
    if (_dragging &&
        (widget.index != old.index ||
            widget.items.length != old.items.length ||
            widget.items.indexed.any(
              (entry) => entry.$2.id != old.items[entry.$1].id,
            ))) {
      // Ne pas valider une autre voisine si le catalogue change sous le doigt.
      _dragging = false;
      _offset.value = 0;
      return;
    }
    if (widget.reduceMotion || old.items.length != widget.items.length) {
      _offset.value = 0;
    } else if (previous != widget.items[widget.index].id) {
      final step = widget.index - old.index;
      if (step != 0 && widget.items[old.index].id == previous) {
        _offset.value += step.abs() == 1 ? step : -step.sign;
        _settle();
      } else {
        _offset.value = 0;
      }
    }
  }

  void _settle() {
    _dragging = false;
    if (widget.reduceMotion) {
      _offset.value = 0;
    } else {
      _offset.animateTo(0, duration: Motion.base, curve: Motion.standard);
    }
  }

  void _end(double speed) {
    if (!_dragging) return;
    _dragging = false;
    final direction = speed.abs() > 350
        ? speed.sign
        : _drag.abs() > .22
        ? _drag.sign
        : 0;
    final target = widget.index - direction.toInt();
    if (direction == 0 ||
        (widget.items.length == 2 && (target < 0 || target > 1))) {
      _settle();
    } else {
      widget.onSelect(target);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final size = MediaQuery.sizeOf(context);
    final card = widget.items[widget.index];
    final count = widget.items.length;
    return LayoutBuilder(
      builder: (context, constraints) {
        final landscape =
            size.width > size.height &&
            size.height < 500 &&
            constraints.maxWidth >= 460;
        final area = landscape
            ? constraints.maxWidth * .46
            : constraints.maxWidth;
        // Sur les écrans courts, préserver les actions et l’amorce du premier
        // rail. En paysage, la légende se trouve à côté de l’affiche.
        final maxHeight = landscape
            ? size.height * .5
            : math.min(size.height * .405, size.height - 440);
        final width = math
            .min(
              area * 220 / 390,
              (maxHeight / 1.5).clamp(128.0, galleryPosterWidth),
            )
            .roundToDouble();
        final stride = width * .9;
        final posters = Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onHorizontalDragStart: count < 2
                  ? null
                  : (_) {
                      _drag = 0;
                      _dragging = true;
                      _offset.stop();
                    },
              onHorizontalDragUpdate: count < 2
                  ? null
                  : (details) {
                      if (!_dragging) return;
                      _drag = (_drag + details.delta.dx / stride).clamp(
                        -1.0,
                        1.0,
                      );
                      if (!widget.reduceMotion) {
                        _offset.value = count == 2
                            ? _drag.clamp(
                                widget.index - 1.0,
                                widget.index.toDouble(),
                              )
                            : _drag;
                      }
                    },
              onHorizontalDragCancel: _settle,
              onHorizontalDragEnd: count < 2
                  ? null
                  : (details) => _end(details.primaryVelocity ?? 0),
              child: SizedBox(
                width: double.infinity,
                height: width * 1.5,
                child: AnimatedBuilder(
                  animation: _offset,
                  builder: (context, _) {
                    final places = <(int, double)>[];
                    for (var i = 0; i < count; i++) {
                      double distance = i - widget.index + _offset.value;
                      if (count > 2) {
                        distance = (distance + count / 2) % count - count / 2;
                      }
                      if (distance.abs() < 1.5) places.add((i, distance));
                    }
                    places.sort((a, b) => b.$2.abs().compareTo(a.$2.abs()));
                    return Stack(
                      alignment: Alignment.center,
                      clipBehavior: Clip.none,
                      children: [
                        for (final (i, distance) in places)
                          _poster(i, distance, width, stride),
                      ],
                    );
                  },
                ),
              ),
            ),
            if (count > 1)
              Semantics(
                label: 'Œuvre ${widget.index + 1} sur $count',
                child: SizedBox(
                  height: 34,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      for (var i = 0; i < count; i++)
                        AnimatedContainer(
                          duration: widget.reduceMotion
                              ? Duration.zero
                              : Motion.fast,
                          margin: const EdgeInsets.symmetric(horizontal: 3),
                          width: i == widget.index ? 15 : 5,
                          height: 5,
                          decoration: BoxDecoration(
                            color: i == widget.index
                                ? p.galleryAccent
                                : p.textMid.withValues(alpha: .45),
                            borderRadius: Radii.rPill,
                          ),
                        ),
                    ],
                  ),
                ),
              )
            else
              const SizedBox(height: Space.md),
          ],
        );
        final caption = _GalleryCaption(
          key: ValueKey(card.id),
          card: card,
          onPlay: widget.onPlay,
        );
        return Container(
          constraints: landscape
              ? BoxConstraints(
                  minHeight: size.height - 60 - AppShell.phoneBarHeight,
                )
              : null,
          padding: const EdgeInsets.only(top: 10),
          child: landscape
              ? Row(
                  children: [
                    SizedBox(
                      width: area,
                      child: ClipRect(child: posters),
                    ),
                    Expanded(child: caption),
                  ],
                )
              : Column(children: [posters, caption]),
        );
      },
    );
  }

  Widget _poster(int index, double distance, double width, double stride) {
    final card = widget.items[index];
    final selected = index == widget.index;
    final depth = distance.abs().clamp(0.0, 1.0);
    final p = context.palette;
    final radius = BorderRadius.circular(17);
    return Transform.translate(
      key: ValueKey(card.id),
      offset: Offset(distance * stride, 5 * depth),
      child: Transform.rotate(
        angle: distance * math.pi / 30,
        child: Transform.scale(
          scale: 1 - .17 * depth,
          child: ClayTappable(
            semanticLabel: selected
                ? 'Voir la fiche de ${card.displayTitle}'
                : 'Sélectionner ${card.displayTitle}',
            hoverLift: 0,
            onTap: selected ? widget.onOpen : () => widget.onSelect(index),
            builder: (_, _, _) => Container(
              width: width,
              height: width * 1.5,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                borderRadius: radius,
                color: p.surfaceRaised,
                boxShadow: [
                  BoxShadow(
                    color: p.clayShadow.withValues(alpha: .35),
                    offset: const Offset(0, 10),
                    blurRadius: 24,
                  ),
                ],
              ),
              foregroundDecoration: BoxDecoration(
                borderRadius: radius,
                color: Colors.black.withValues(alpha: .32 * depth),
              ),
              child: SmartImage(
                url: card.coverImageUrl,
                fit: BoxFit.cover,
                onError: widget.onError,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _GalleryCaption extends ConsumerWidget {
  const _GalleryCaption({super.key, required this.card, required this.onPlay});
  final AnimeCard card;
  final VoidCallback onPlay;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(animeStateProvider(card.id)).valueOrNull;
    final text = Theme.of(context).textTheme;
    final minutes = card.durationMinutes ?? 0;
    final episodes = card.episodeCount ?? 0;
    final meta = [
      ...card.genres
          .map(genreLabel)
          .where((g) => g.isNotEmpty && g.toLowerCase() != 'animation')
          .take(1),
      if (card.isMovie && minutes > 0)
        minutes < 60
            ? '$minutes min'
            : '${minutes ~/ 60} h ${(minutes % 60).toString().padLeft(2, '0')}',
      if (!card.isMovie && episodes > 0)
        episodes == 1 ? '1 épisode' : '$episodes épisodes',
      'VOSTFR',
    ];
    final play = FilledButton.icon(
      style: FilledButton.styleFrom(
        backgroundColor: context.palette.galleryAccent,
        minimumSize: const Size(0, 48),
        visualDensity: VisualDensity.standard,
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
        textStyle: const TextStyle(
          fontFamily: 'Inter',
          fontSize: 15,
          fontWeight: FontWeight.w700,
        ),
      ),
      onPressed: onPlay,
      icon: const Icon(Icons.play_arrow_rounded, size: 24),
      label: const Text('Lire'),
    );
    final library = LibraryAction(
      key: ValueKey(card.id),
      animeId: card.id,
      state: state,
      compact: true,
    );
    final narrow = MediaQuery.sizeOf(context).width < 360;
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: narrow ? 16 : 30),
      child: Column(
        children: [
          Text(
            card.displayTitle,
            textAlign: TextAlign.center,
            style: text.headlineSmall?.copyWith(
              fontSize: card.displayTitle.length > 28 ? 24 : 31,
              height: 1.16,
              fontWeight: FontWeight.w700,
              letterSpacing: -1.1,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            meta.join(narrow ? ' · ' : '  ·  '),
            textAlign: TextAlign.center,
            style: text.bodyMedium?.copyWith(
              fontSize: 13.5,
              height: 1.5,
              color: context.palette.textMid,
            ),
          ),
          const SizedBox(height: 16),
          LayoutBuilder(
            builder: (context, constraints) =>
                constraints.maxWidth <
                    MediaQuery.textScalerOf(context).scale(258)
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [play, const SizedBox(height: 8), library],
                  )
                : Row(
                    children: [
                      Expanded(flex: 11, child: play),
                      const SizedBox(width: 10),
                      Expanded(flex: 10, child: library),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}
