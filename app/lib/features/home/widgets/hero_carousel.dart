import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/di/providers.dart';
import '../../../core/platform/viewport.dart';
import '../../../core/theme/app_theme.dart';
import '../../../domain/entities/anime.dart';
import '../../../shared/widgets/app_shell.dart';
import '../../../shared/widgets/clay/clay_tappable.dart';
import '../../../shared/widgets/media/poster_card.dart' show statusLabel;
import '../../../shared/widgets/media/smart_image.dart';
import '../../../shared/widgets/media/artwork_scope.dart';
import '../../catalog/catalog_controller.dart';
import '../../catalog/widgets/library_action.dart';

part 'poster_gallery.dart';

class HeroCarousel extends StatefulWidget {
  const HeroCarousel({
    super.key,
    required this.items,
    required this.onOpen,
    required this.onPlay,
    this.interval = Motion.carousel,
    this.onPosterError,
    this.onSelected,
  });

  final List<AnimeCard> items;
  final ValueChanged<AnimeCard> onOpen;
  final ValueChanged<AnimeCard> onPlay;
  final ValueChanged<String>? onPosterError;
  final ValueChanged<String>? onSelected;

  /// Un intervalle nul laisse les flèches et le sélecteur manuels actifs.
  final Duration? interval;

  @override
  State<HeroCarousel> createState() => _HeroCarouselState();
}

class _HeroCarouselState extends State<HeroCarousel>
    with WidgetsBindingObserver {
  int _index = 0;
  bool _hovered = false;
  bool _focused = false;
  bool _choosing = false;
  final _touches = <int>{};
  bool _paused = false;
  bool _reduceMotion = false;
  bool _visible = true;
  Timer? _timer;
  ScrollPosition? _scroll;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _schedule();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion =
        MediaQuery.disableAnimationsOf(context) ||
        MediaQuery.accessibleNavigationOf(context);
    _visible = TickerMode.valuesOf(context).enabled;
    final position = Scrollable.maybeOf(context, axis: Axis.vertical)?.position;
    if (_scroll != position) {
      _scroll?.removeListener(_schedule);
      _scroll = position;
      _scroll?.addListener(_schedule);
    }
    _schedule();
  }

  @override
  void didUpdateWidget(HeroCarousel old) {
    super.didUpdateWidget(old);
    if (widget.items.isEmpty) {
      _index = 0;
    } else if (old.items.isNotEmpty) {
      final id = old.items[_index].id;
      final index = widget.items.indexWhere((card) => card.id == id);
      _index = index < 0 ? 0 : index;
    }
    if (old.items.length != widget.items.length ||
        old.interval != widget.interval) {
      _schedule();
    }
  }

  void _schedule() {
    _timer?.cancel();
    final interval = widget.interval;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (interval == null ||
        (lifecycle != null && lifecycle != AppLifecycleState.resumed) ||
        widget.items.length < 2 ||
        _hovered ||
        _focused ||
        _choosing ||
        _touches.isNotEmpty ||
        _paused ||
        _reduceMotion ||
        !_visible) {
      return;
    }
    // Le carrousel est le premier élément de l’accueil. Un sliver sorti du
    // champ conserve son état et son TickerMode, mais ne doit plus tourner.
    final position = _scroll;
    if (position != null && position.hasPixels && position.pixels > 0) {
      final box = context.findRenderObject() as RenderBox?;
      if (box != null && box.hasSize && position.pixels >= box.size.height) {
        return;
      }
    }
    _timer = Timer(interval, () => _select(_index + 1));
  }

  void _select(int index) {
    setState(() => _index = index % widget.items.length);
    widget.onSelected?.call(widget.items[_index].id);
    _schedule();
  }

  void _choosingPage(bool choosing) {
    _choosing = choosing;
    _schedule();
  }

  void _release(PointerEvent event) {
    if (_touches.remove(event.pointer)) _schedule();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _scroll?.removeListener(_schedule);
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.items.isEmpty) return const SizedBox.shrink();
    final card = widget.items[_index];
    final multiple = widget.items.length > 1;
    return Focus(
      canRequestFocus: false,
      onFocusChange: (focused) {
        _focused = focused;
        _schedule();
      },
      child: CallbackShortcuts(
        bindings: {
          if (multiple) ...{
            const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
                _select(_index - 1),
            const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
                _select(_index + 1),
          },
        },
        child: MouseRegion(
          onEnter: (_) {
            _hovered = true;
            _schedule();
          },
          onExit: (_) {
            _hovered = false;
            _schedule();
          },
          child: AppShell.isPhone(context)
              ? Listener(
                  onPointerDown: (event) {
                    _touches.add(event.pointer);
                    _timer?.cancel();
                  },
                  onPointerUp: _release,
                  onPointerCancel: _release,
                  child: _PosterGallery(
                    items: widget.items,
                    index: _index,
                    reduceMotion: _reduceMotion,
                    onSelect: _select,
                    onPlay: () => widget.onPlay(card),
                    onOpen: () => widget.onOpen(card),
                    onError: widget.onPosterError,
                  ),
                )
              : _HeroFrame(
                  card: card,
                  reduceMotion: _reduceMotion,
                  onPlay: () => widget.onPlay(card),
                  onOpen: () => widget.onOpen(card),
                  pagination: multiple ? _pagination() : null,
                ),
        ),
      ),
    );
  }

  Widget _pagination() => _Pagination(
    items: widget.items,
    index: _index,
    automatic: !_reduceMotion && widget.interval != null,
    paused: _paused,
    onPause: () {
      setState(() => _paused = !_paused);
      _schedule();
    },
    onChoosing: _choosingPage,
    onSelect: _select,
  );
}

class _HeroFrame extends StatelessWidget {
  const _HeroFrame({
    required this.card,
    required this.reduceMotion,
    required this.onPlay,
    required this.onOpen,
    this.pagination,
  });

  final AnimeCard card;
  final bool reduceMotion;
  final VoidCallback onPlay;
  final VoidCallback onOpen;
  final Widget? pagination;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final banner = (card.bannerImageUrl ?? '').isNotEmpty;
    final hasCover = (card.coverImageUrl ?? '').isNotEmpty;
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 720;
        final width =
            constraints.maxWidth - 2 * (compact ? Space.md : Space.gutter);
        final inset = compact
            ? Space.md
            : banner
            ? width * .04
            : Space.xl;
        final narrow = width < 1040;
        final bottom = compact ? Space.sm : width * .021;
        final controls = pagination == null ? 0.0 : bottom + 48;
        final height = MediaQuery.sizeOf(context).height;
        final minHeight = compact
            ? (banner ? (height * .6).clamp(380.0, 540.0) : 0.0)
            : height * .70;
        final content = _HeroContent(
          card: card,
          compact: compact,
          width: width,
          onBanner: banner,
          onPlay: onPlay,
          onOpen: onOpen,
        );
        final artwork = ExcludeSemantics(
          child: AnimatedSwitcher(
            duration: reduceMotion ? Duration.zero : Motion.slow,
            layoutBuilder: (current, previous) => Stack(
              fit: StackFit.expand,
              children: [...previous, if (current != null) current],
            ),
            child: SmartImage(
              key: ValueKey(card.id),
              url: banner ? card.bannerImageUrl : card.coverImageUrl,
              backdrop: banner,
              fit: banner ? BoxFit.cover : BoxFit.contain,
              alignment: banner ? const Alignment(0, -.44) : Alignment.center,
              placeholderColor: banner ? Colors.black87 : p.surfaceRaised,
            ),
          ),
        );
        final poster = !banner && hasCover
            ? SizedBox(
                width: compact
                    ? 112
                    : (constraints.maxWidth * 0.18).clamp(128.0, 248.0),
                child: AspectRatio(
                  aspectRatio: MediaRatio.poster,
                  child: ClipRRect(borderRadius: Radii.rSm, child: artwork),
                ),
              )
            : null;
        return Padding(
          padding: EdgeInsets.fromLTRB(
            compact ? Space.md : Space.gutter,
            AppShell.topInset + Space.md,
            compact ? Space.md : Space.gutter,
            0,
          ),
          child: RepaintBoundary(
            child: Container(
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: p.surface,
                borderRadius: compact ? Radii.rMd : Radii.rXl,
              ),
              child: Stack(
                children: [
                  if (banner) Positioned.fill(child: artwork),
                  if (banner)
                    Positioned.fill(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: const [
                              Color(0xde090b15),
                              Color(0xa8090b15),
                              Color(0x8c090b15),
                              Color(0x00090b15),
                            ],
                            stops: compact
                                ? const [0, .74, 1, 1]
                                : narrow
                                ? const [0, .51, .65, .93]
                                : const [0, .34, .42, .65],
                          ),
                        ),
                      ),
                    ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          // La pagination reste dans les 70 %, même à un seul titre.
                          minHeight: (minHeight - controls).clamp(
                            0.0,
                            double.infinity,
                          ),
                        ),
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(
                            inset,
                            compact || !banner ? inset : inset + controls,
                            inset,
                            inset,
                          ),
                          child: compact
                              ? Column(
                                  mainAxisAlignment: MainAxisAlignment.end,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    if (poster != null) ...[
                                      poster,
                                      const SizedBox(height: Space.md),
                                    ],
                                    content,
                                  ],
                                )
                              : Row(
                                  children: [
                                    Expanded(
                                      child: Align(
                                        alignment: Alignment.centerLeft,
                                        child: ConstrainedBox(
                                          constraints: BoxConstraints(
                                            maxWidth: !banner
                                                ? constraints.maxWidth * .4
                                                : width * (narrow ? .56 : .38),
                                          ),
                                          child: content,
                                        ),
                                      ),
                                    ),
                                    if (poster != null) ...[
                                      const SizedBox(width: Space.xl),
                                      poster,
                                    ],
                                  ],
                                ),
                        ),
                      ),
                      if (pagination != null)
                        Padding(
                          padding: EdgeInsets.fromLTRB(
                            inset,
                            0,
                            compact ? inset : width * .025,
                            bottom,
                          ),
                          child: pagination,
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _HeroButton extends StatelessWidget {
  const _HeroButton({
    required this.icon,
    required this.onPressed,
    this.tooltip,
    this.label,
    this.background = Colors.transparent,
  });

  final IconData icon;
  final VoidCallback onPressed;
  final String? tooltip;
  final String? label;
  final Color background;

  @override
  Widget build(BuildContext context) {
    final color = label == null ? Colors.white : const Color(0xff1b1620);
    final button = ClayTappable(
      semanticLabel: label ?? tooltip,
      onTap: onPressed,
      hoverLift: 0,
      builder: (_, hovered, pressed) => Container(
        constraints: BoxConstraints(
          minHeight: 48,
          minWidth: label == null ? 48 : 114,
        ),
        decoration: BoxDecoration(
          color: hovered || pressed
              ? Color.alphaBlend(color.withValues(alpha: .13), background)
              : background,
          borderRadius: Radii.rPill,
        ),
        child: ExcludeSemantics(
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: color, size: 21),
              if (label != null) ...[
                const SizedBox(width: Space.xs),
                Flexible(
                  child: Text(
                    label!,
                    style: TextStyle(
                      fontFamily: 'Inter',
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: color,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
    return tooltip == null ? button : Tooltip(message: tooltip!, child: button);
  }
}

class _Pagination extends StatelessWidget {
  const _Pagination({
    required this.items,
    required this.index,
    required this.automatic,
    required this.paused,
    required this.onPause,
    required this.onChoosing,
    required this.onSelect,
  });
  final List<AnimeCard> items;
  final int index;
  final bool automatic;
  final bool paused;
  final VoidCallback onPause;
  final ValueChanged<bool> onChoosing;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerRight,
      child: DecoratedBox(
        decoration: const BoxDecoration(
          color: Color(0xa6241d29),
          borderRadius: Radii.rPill,
        ),
        child: Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (automatic)
              _HeroButton(
                tooltip: paused
                    ? 'Reprendre le défilement'
                    : 'Suspendre le défilement',
                icon: paused ? Icons.play_arrow_rounded : Icons.pause_rounded,
                onPressed: onPause,
              ),
            _HeroButton(
              tooltip: 'Œuvre précédente',
              icon: Icons.chevron_left_rounded,
              onPressed: () => onSelect(index - 1),
            ),
            PopupMenuButton<String>(
              tooltip: 'Choisir une œuvre, ${index + 1} sur ${items.length}',
              initialValue: items[index].id,
              onOpened: () => onChoosing(true),
              onCanceled: () => onChoosing(false),
              onSelected: (id) {
                onChoosing(false);
                final selected = items.indexWhere((card) => card.id == id);
                if (selected >= 0) onSelect(selected);
              },
              itemBuilder: (_) => [
                for (var i = 0; i < items.length; i++)
                  CheckedPopupMenuItem(
                    value: items[i].id,
                    checked: i == index,
                    child: Text(items[i].displayTitle),
                  ),
              ],
              child: ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (var i = 0; i < items.length; i++)
                      Container(
                        margin: const EdgeInsets.symmetric(horizontal: 3),
                        width: i == index ? 20 : 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: i == index ? Colors.white : Colors.white54,
                          borderRadius: Radii.rPill,
                        ),
                      ),
                  ],
                ),
              ),
            ),
            _HeroButton(
              tooltip: 'Œuvre suivante',
              icon: Icons.chevron_right_rounded,
              onPressed: () => onSelect(index + 1),
            ),
          ],
        ),
      ),
    );
  }
}

class _HeroContent extends ConsumerWidget {
  const _HeroContent({
    required this.card,
    required this.compact,
    required this.width,
    required this.onBanner,
    required this.onOpen,
    required this.onPlay,
  });
  final AnimeCard card;
  final bool compact;
  final double width;
  final bool onBanner;
  final VoidCallback onOpen;
  final VoidCallback onPlay;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final state = ref.watch(animeStateProvider(card.id));
    // Aucun appel par œuvre avec l'accueil enrichi, même sans genres.
    final missing = card.synopsis?.trim().isNotEmpty != true;
    final detail = missing && ref.watch(accountSessionProvider) != null
        ? ref.watch(animeDetailProvider(card.id)).valueOrNull
        : null;
    final synopsis = missing ? detail?.synopsis : card.synopsis;
    final genres = card.genres.isEmpty
        ? detail?.genres ?? card.genres
        : card.genres;
    TextStyle? foreground(TextStyle? style) => style?.copyWith(
      fontFamily: 'Inter',
      color: onBanner ? Colors.white : null,
    );
    final label = foreground(text.labelLarge)
        ?.copyWith(fontSize: 15, fontWeight: const FontWeight(460));
    final size = (width * .0445).clamp(30.0, 76.0);
    final written = Text(
      card.displayTitle,
      style: !onBanner
          ? foreground(compact ? text.headlineMedium : text.displayLarge)
          : foreground(text.displayLarge)?.copyWith(
              fontWeight: const FontWeight(620),
              fontSize: size,
              height: 1.04,
              letterSpacing: -size * .05,
            ),
    );
    final logo = ArtworkScope.url(context, card.logoImageUrl);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          label: card.displayTitle,
          excludeSemantics: true,
          child: logo == null || logo.isEmpty
              ? written
              : Image.network(
                  logo,
                  fit: BoxFit.contain,
                  alignment: Alignment.centerLeft,
                  cacheWidth: 1240,
                  frameBuilder: (_, child, frame, sync) =>
                      frame == null && !sync
                      ? written
                      : ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: compact ? width * .72 : width * .27,
                            maxHeight: compact ? 100 : width * .1,
                          ),
                          child: child,
                        ),
                  errorBuilder: (_, __, ___) => written,
                ),
        ),
        const SizedBox(height: Space.md),
        Wrap(
          spacing: Space.sm,
          runSpacing: Space.xxs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (ratingLabel(card.averageScore) case final score?) ...[
              Semantics(
                label: 'Note : $score sur 10',
                excludeSemantics: true,
                child: Text.rich(
                  TextSpan(
                    children: [
                      WidgetSpan(
                        alignment: PlaceholderAlignment.middle,
                        child: Icon(
                          Icons.star_rounded,
                          size: 17,
                          color: p.accent,
                        ),
                      ),
                      TextSpan(text: ' $score'),
                    ],
                  ),
                  style: label,
                ),
              ),
              Text('·', style: label),
            ],
            Text(
              [
                statusLabel(card.status),
                if ((card.durationMinutes ?? 0) > 0)
                  '${card.durationMinutes} min',
                if ((card.episodeCount ?? 0) > 0)
                  '${card.episodeCount} épisodes',
                ...genres.take(3),
              ].join('  ·  '),
              style: label,
            ),
          ],
        ),
        if (synopsis != null && synopsis.isNotEmpty) ...[
          const SizedBox(height: Space.md),
          Text(
            synopsis,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: foreground(text.bodyLarge)?.copyWith(
              fontSize: compact ? 16 : 18,
              fontWeight: const FontWeight(380),
              letterSpacing: -.2,
              height: 1.52,
            ),
          ),
        ],
        const SizedBox(height: Space.lg),
        Wrap(
          spacing: Space.xs,
          runSpacing: Space.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _HeroButton(
              label: 'Lire',
              icon: Icons.play_arrow_rounded,
              background: Colors.white,
              onPressed: onPlay,
            ),
            LibraryAction(
              key: ValueKey(card.id),
              animeId: card.id,
              state: state.valueOrNull,
              onBanner: onBanner,
            ),
            _HeroButton(
              icon: Icons.info_outline_rounded,
              background: const Color(0x806e6974),
              tooltip: "Plus d'infos",
              onPressed: onOpen,
            ),
          ],
        ),
      ],
    );
  }
}
