import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/brand_mark.dart';
import '../../../shared/widgets/clay/clay_button.dart';

/// Avant la première image, seule l'étape réelle est annoncée.
class PlayerLoader extends StatelessWidget {
  const PlayerLoader({
    super.key,
    required this.title,
    required this.message,
    required this.onCancel,
  });

  final String title;
  final String message;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final text = Theme.of(context).textTheme;
    return ColoredBox(
      color: p.voidBg,
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(Space.md),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const RepaintBoundary(child: WaitingCat()),
                  const SizedBox(height: Space.lg),
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      title,
                      style: text.titleMedium,
                      textAlign: TextAlign.center,
                    ),
                  ),
                  const SizedBox(height: Space.xs),
                  Text(
                    message,
                    textAlign: TextAlign.center,
                    style: text.bodyMedium?.copyWith(color: p.textMid),
                  ),
                  const SizedBox(height: Space.lg),
                  ClayButton(
                    label: 'Annuler et revenir',
                    wrapLabel: true,
                    icon: Icons.arrow_back_rounded,
                    onPressed: onCancel,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Le chat respire doucement, l'étagère reste ancrée.
class WaitingCat extends StatefulWidget {
  const WaitingCat({super.key, this.width = 96});
  final double width;

  @override
  State<WaitingCat> createState() => _WaitingCatState();
}

class _WaitingCatState extends State<WaitingCat>
    with SingleTickerProviderStateMixin {
  late final _breath = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1450),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context) ||
        MediaQuery.accessibleNavigationOf(context)) {
      _breath.reset();
    } else if (!_breath.isAnimating) {
      _breath.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _breath.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _breath,
    child: BrandMark(width: widget.width),
    builder: (_, child) => Transform.scale(
      alignment: const Alignment(0, .25),
      scaleY: 1 + .075 * Curves.easeInOut.transform(_breath.value),
      child: child,
    ),
  );
}
