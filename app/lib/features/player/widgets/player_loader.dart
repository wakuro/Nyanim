import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/clay/clay_button.dart';
import '../../../shared/widgets/nyanim_loading.dart';

export '../../../shared/widgets/nyanim_loading.dart' show WaitingCat;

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
                  const WaitingCat(),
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
