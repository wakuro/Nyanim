import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import 'brand_mark.dart';

/// L'hôte conserve le défilement, y compris avec le clavier ouvert.
class NyanimLoading extends StatelessWidget {
  const NyanimLoading(this.label, {super.key, this.inline = false});

  final String label;
  final bool inline;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final message = Semantics(
      liveRegion: true,
      child: Text(
        label,
        textAlign: inline ? TextAlign.start : TextAlign.center,
        style: inline
            ? text.bodySmall?.copyWith(color: context.palette.textMid)
            : text.titleMedium,
      ),
    );
    if (inline) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        spacing: Space.xs,
        children: [
          const WaitingCat.brief(width: 32),
          Flexible(child: message),
        ],
      );
    }
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: Space.md,
        children: [const WaitingCat.brief(), message],
      ),
    );
  }
}

/// Deux respirations puis repos dans les listes et les pages. Le lecteur
/// garde le mouvement pendant le démarrage et la mise en mémoire tampon.
class WaitingCat extends StatefulWidget {
  const WaitingCat({super.key, this.width = 96}) : continuous = true;
  const WaitingCat.brief({super.key, this.width = 96}) : continuous = false;

  final double width;
  final bool continuous;

  @override
  State<WaitingCat> createState() => _WaitingCatState();
}

class _WaitingCatState extends State<WaitingCat>
    with SingleTickerProviderStateMixin {
  late final _breath = AnimationController(
    vsync: this,
    duration: Motion.breath,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _updateMotion();
  }

  @override
  void didUpdateWidget(WaitingCat oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.continuous != widget.continuous) {
      _breath.reset();
      _updateMotion();
    }
  }

  void _updateMotion() {
    if (Motion.reduced(context)) {
      _breath.reset();
    } else if (_breath.isDismissed) {
      _breath.repeat(reverse: true, count: widget.continuous ? null : 4);
    }
  }

  @override
  void dispose() {
    _breath.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: AnimatedBuilder(
      animation: _breath,
      child: BrandMark(width: widget.width),
      builder: (_, child) => Transform.scale(
        alignment: const Alignment(0, .25),
        scaleY: 1 + .075 * Curves.easeInOut.transform(_breath.value),
        child: child,
      ),
    ),
  );
}
