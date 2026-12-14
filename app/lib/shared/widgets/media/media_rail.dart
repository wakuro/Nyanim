import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../clay/clay_surface.dart';

/// Rangée horizontale de vignettes, pensée pour la souris.
///
/// Les flèches de défilement n'apparaissent qu'au survol **et** seulement du
/// côté où il reste du contenu : une flèche gauche inerte au premier écran
/// est le défaut le plus répandu des carrousels bureau.
class MediaRail extends StatefulWidget {
  const MediaRail({
    super.key,
    required this.title,
    required this.itemCount,
    required this.itemBuilder,
    this.itemWidth = 176,
    this.itemWidthAt,
    this.itemHeight = 320,
    this.subtitle,
    this.trailing,
    this.gap = Space.md,
  });

  final String title;
  final String? subtitle;
  final Widget? trailing;
  final int itemCount;
  final Widget Function(BuildContext context, int index) itemBuilder;
  final double itemWidth;

  /// Largeur d'une vignette donnée, quand elles ne l'ont pas toutes la même.
  ///
  /// Le Top 10 en a besoin : son grand chiffre fait partie de la vignette, et
  /// « 10 » est deux fois plus large qu'un « 1 ». Tailler toute la rangée sur
  /// le plus large laissait aux neuf autres rangs une centaine de pixels de
  /// blanc mort, qui séparaient les œuvres au lieu de les ranger.
  final double Function(int index)? itemWidthAt;

  final double itemHeight;
  final double gap;

  @override
  State<MediaRail> createState() => _MediaRailState();
}

class _MediaRailState extends State<MediaRail> {
  /// Ce qu'une vignette survolée a le droit de déborder, en haut et en bas.
  ///
  /// Un rail défile, donc il découpe — sans quoi les vignettes hors écran
  /// baveraient dans la marge de page. Mais découper au ras des vignettes
  /// tranchait net le haut de celle qu'on survole : elle grandit et projette
  /// son halo, et le tout disparaissait sous une ligne horizontale invisible
  /// posée juste sous le titre de section.
  ///
  /// La découpe est donc ramenée au seul axe horizontal, celui qui défile.
  /// La rangée garde exactement sa hauteur de mise en page ; le survol, lui,
  /// respire dans le blanc qui l'entoure déjà.
  static const double _bleed = 28;

  final _controller = ScrollController();
  bool _hovered = false;
  bool _canLeft = false;
  bool _canRight = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_sync);
  }

  void _sync() {
    if (!_controller.hasClients || !mounted) return;
    final left = _controller.offset > 4;
    final right = _controller.offset < _controller.position.maxScrollExtent - 4;
    if (left != _canLeft || right != _canRight) {
      setState(() {
        _canLeft = left;
        _canRight = right;
      });
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// Fait défiler d'un écran moins une vignette : garder un élément visible
  /// des deux côtés préserve le repère de continuité.
  void _scrollBy(double direction) {
    final viewport = _controller.position.viewportDimension;
    final delta = (viewport - widget.itemWidth) * direction;
    final target = (_controller.offset + delta).clamp(
      0.0,
      _controller.position.maxScrollExtent,
    );
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.jumpTo(target);
      return;
    }
    _controller.animateTo(
      target,
      duration: Motion.slow,
      curve: Motion.emphasized,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.itemCount == 0) return const SizedBox.shrink();
    final theme = Theme.of(context);

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Space.gutter),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(widget.title, style: theme.textTheme.headlineSmall),
                if (widget.subtitle != null) ...[
                  const SizedBox(width: Space.sm),
                  Padding(
                    padding: const EdgeInsets.only(bottom: 3),
                    child: Text(
                      widget.subtitle!,
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                ],
                const Spacer(),
                if (widget.trailing != null) widget.trailing!,
              ],
            ),
          ),
          const SizedBox(height: Space.lg),
          SizedBox(
            height: widget.itemHeight,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                ClipRect(
                  clipper: const _RailClip(_bleed),
                  child: NotificationListener<ScrollMetricsNotification>(
                    onNotification: (notification) {
                      if (notification.depth == 0) _sync();
                      return false;
                    },
                    child: ListView.separated(
                      clipBehavior: Clip.none,
                      controller: _controller,
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(
                        horizontal: Space.gutter,
                      ),
                      itemCount: widget.itemCount,
                      separatorBuilder: (_, __) => SizedBox(width: widget.gap),
                      itemBuilder: (context, i) => SizedBox(
                        width: widget.itemWidthAt?.call(i) ?? widget.itemWidth,
                        child: widget.itemBuilder(context, i),
                      ),
                    ),
                  ),
                ),
                _Arrow(
                  visible: _hovered && _canLeft,
                  alignment: Alignment.centerLeft,
                  icon: Icons.chevron_left_rounded,
                  onTap: () => _scrollBy(-1),
                ),
                _Arrow(
                  visible: _hovered && _canRight,
                  alignment: Alignment.centerRight,
                  icon: Icons.chevron_right_rounded,
                  onTap: () => _scrollBy(1),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Découpe horizontale seule : la rangée retient ce qui défile hors cadre,
/// et laisse passer ce qui déborde en hauteur.
class _RailClip extends CustomClipper<Rect> {
  const _RailClip(this.bleed);

  final double bleed;

  @override
  Rect getClip(Size size) =>
      Rect.fromLTRB(0, -bleed, size.width, size.height + bleed);

  @override
  bool shouldReclip(_RailClip old) => old.bleed != bleed;
}

class _Arrow extends StatelessWidget {
  const _Arrow({
    required this.visible,
    required this.alignment,
    required this.icon,
    required this.onTap,
  });

  final bool visible;
  final Alignment alignment;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final left = alignment == Alignment.centerLeft;

    return Positioned(
      left: left ? 0 : null,
      right: left ? null : 0,
      top: 0,
      bottom: 0,
      child: IgnorePointer(
        ignoring: !visible,
        child: AnimatedOpacity(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : Motion.fast,
          opacity: visible ? 1 : 0,
          child: Container(
            width: Space.gutter + Space.xl,
            alignment: left ? Alignment.centerLeft : Alignment.centerRight,
            padding: const EdgeInsets.symmetric(horizontal: Space.md),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: left ? Alignment.centerLeft : Alignment.centerRight,
                end: left ? Alignment.centerRight : Alignment.centerLeft,
                colors: [p.canvas, p.canvas.withValues(alpha: 0)],
              ),
            ),
            child: MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                onTap: onTap,
                child: ClaySurface(
                  control: true,
                  width: 42,
                  height: 42,
                  depth: Depth.floating,
                  color: p.surfaceHigh,
                  borderRadius: Radii.rPill,
                  child: Center(child: Icon(icon, size: 24, color: p.textHigh)),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// En-tête de section sans rail — pour les grilles.
class SectionHeader extends StatelessWidget {
  const SectionHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.trailing,
    this.titleControl,
  });

  final String title;
  final String? subtitle;
  final Widget? trailing;

  /// Remplace le libellé du titre par un contrôle — un sélecteur de saison,
  /// par exemple.
  ///
  /// Il prend la place du mot, il ne s'y ajoute pas : sur une fiche, « Saison
  /// 2 » dit déjà qu'on regarde des épisodes, et empiler un titre au-dessus
  /// d'un sélecteur faisait deux lignes là où une suffit.
  final Widget? titleControl;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      // Un contrôle se centre sur la ligne ; un titre s'aligne sur sa
      // ligne de base, ce qui pose son sous-titre juste à côté.
      crossAxisAlignment: titleControl == null
          ? CrossAxisAlignment.end
          : CrossAxisAlignment.center,
      children: [
        titleControl ?? Text(title, style: theme.textTheme.headlineSmall),
        if (subtitle != null) ...[
          const SizedBox(width: Space.sm),
          Padding(
            padding: const EdgeInsets.only(bottom: 3),
            child: Text(subtitle!, style: theme.textTheme.bodySmall),
          ),
        ],
        const Spacer(),
        if (trailing != null) trailing!,
      ],
    );
  }
}
