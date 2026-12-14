import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/theme/appearance_controller.dart';
import '../../core/theme/desktop_icon.dart';
import '../../shared/widgets/brand_mark.dart';

class AppearanceOptions extends StatelessWidget {
  const AppearanceOptions({
    super.key,
    required this.appearance,
    required this.onMode,
    required this.onColor,
    required this.onIcon,
  });

  final Appearance appearance;
  final ValueChanged<ThemeMode> onMode;
  final ValueChanged<ColorPalette> onColor;
  final ValueChanged<ColorPalette?> onIcon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final icon = appearance.iconPalette ?? appearance.palette;
    final automatic = appearance.iconPalette == null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Mode d’affichage', style: theme.textTheme.titleSmall),
        const SizedBox(height: Space.xs),
        Wrap(
          spacing: Space.xs,
          runSpacing: Space.xs,
          children: [
            for (final (mode, label, icon) in const [
              (ThemeMode.system, 'Système', Icons.brightness_auto_outlined),
              (ThemeMode.light, 'Clair', Icons.light_mode_outlined),
              (ThemeMode.dark, 'Sombre', Icons.dark_mode_outlined),
            ])
              ChoiceChip(
                avatar: Icon(
                  appearance.mode == mode ? Icons.check_rounded : icon,
                  size: 18,
                ),
                showCheckmark: false,
                label: Text(label),
                selected: appearance.mode == mode,
                visualDensity: VisualDensity.standard,
                onSelected: (_) => onMode(mode),
              ),
          ],
        ),
        const SizedBox(height: Space.lg),
        Text('Palette de couleurs', style: theme.textTheme.titleSmall),
        const SizedBox(height: Space.sm),
        LayoutBuilder(
          builder: (context, constraints) {
            final minWidth = 68 + MediaQuery.textScalerOf(context).scale(66);
            const gap = Space.sm;
            final columns = [4, 2, 1].firstWhere(
              (n) =>
                  n == 1 ||
                  n * minWidth + (n - 1) * gap <= constraints.maxWidth,
            );
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                for (final option in ColorPalette.values)
                  SizedBox(
                    width:
                        (constraints.maxWidth - (columns - 1) * gap) / columns,
                    child: _PaletteOption(
                      option: option,
                      selected: appearance.palette == option,
                      onPressed: () => onColor(option),
                    ),
                  ),
              ],
            );
          },
        ),
        const Divider(height: Space.xl),
        Row(
          children: [
            IconArtwork(
              style: iconStyle(appearance, theme.brightness),
              size: 76,
            ),
            const SizedBox(width: Space.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Icône de Nyanim', style: theme.textTheme.titleSmall),
                  const SizedBox(height: Space.xxs),
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      '${automatic ? 'Automatique' : 'Couleur fixe'} : ${icon.label}',
                      style: theme.textTheme.bodyMedium,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: Space.xs),
        Wrap(
          spacing: Space.xs,
          runSpacing: Space.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            ChoiceChip(
              label: const Text('Suivre le thème'),
              selected: automatic,
              onSelected: (_) => onIcon(null),
              visualDensity: VisualDensity.standard,
            ),
            for (final option in ColorPalette.values)
              Semantics(
                selected: appearance.iconPalette == option,
                inMutuallyExclusiveGroup: true,
                child: IconButton(
                  tooltip: 'Icône : ${option.label}',
                  style: IconButton.styleFrom(
                    minimumSize: const Size.square(48),
                    shape: const RoundedRectangleBorder(
                      borderRadius: Radii.rSm,
                    ),
                    padding: EdgeInsets.zero,
                    visualDensity: VisualDensity.standard,
                    side: appearance.iconPalette == option
                        ? BorderSide(color: context.palette.textHigh, width: 2)
                        : null,
                  ),
                  onPressed: () => onIcon(option),
                  icon: IconArtwork(style: (option, Brightness.dark), size: 46),
                ),
              ),
          ],
        ),
        const SizedBox(height: Space.xs),
        Text(
          switch (theme.platform) {
            TargetPlatform.macOS =>
              'Le Dock affiche cette icône tant que Nyanim est ouvert.',
            TargetPlatform.windows => 'La fenêtre utilise cette icône. Un raccourci épinglé peut conserver l’icône d’origine.',
            _ => 'Ce choix personnalise le chat dans l’application sur cet appareil.',
          },
          style: theme.textTheme.bodySmall?.copyWith(
            color: context.palette.textMid,
          ),
        ),
      ],
    );
  }
}

class _PaletteOption extends StatelessWidget {
  const _PaletteOption({
    required this.option,
    required this.selected,
    required this.onPressed,
  });
  final ColorPalette option;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = context.palette;
    final sample = AppPalette.fromSeed(option.seed, p.brightness);
    final outline = sample.isDark ? sample.accentSoft : sample.brand;
    return Semantics(
      selected: selected,
      inMutuallyExclusiveGroup: true,
      child: OutlinedButton(
        onPressed: onPressed,
        style:
            OutlinedButton.styleFrom(
              // En densité bureau, Flutter soustrait 8 px à la marge verticale.
              visualDensity: VisualDensity.standard,
              padding: const EdgeInsets.all(Space.xs),
              foregroundColor: p.textHigh,
              backgroundColor: selected ? sample.surfaceHigh : p.surfaceRaised,
              shape: const RoundedRectangleBorder(borderRadius: Radii.rMd),
            ).copyWith(
              side: WidgetStateProperty.resolveWith((states) {
                if (states.contains(WidgetState.focused)) {
                  return BorderSide(color: p.textHigh, width: 3);
                }
                return BorderSide(
                  color: selected || states.contains(WidgetState.hovered)
                      ? outline
                      : p.hairline,
                  width: selected ? 2 : 1,
                );
              }),
            ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              constraints: const BoxConstraints(minHeight: 76),
              decoration: BoxDecoration(
                borderRadius: Radii.rSm,
                gradient: LinearGradient(
                  colors: [
                    sample.canvas,
                    sample.isDark ? sample.brandDeep : sample.accentSoft,
                  ],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
              ),
              padding: const EdgeInsets.all(Space.xs),
              child: Row(
                children: [
                  Flexible(
                    child: Theme(
                      data: theme.copyWith(extensions: [sample]),
                      child: const BrandMark(width: 54, preview: true),
                    ),
                  ),
                  const Spacer(),
                  for (final color in [
                    sample.brand,
                    sample.accent,
                    sample.accentSoft,
                  ])
                    Container(
                      width: 14,
                      height: 14,
                      margin: const EdgeInsets.only(left: Space.xxs),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: color,
                        border: Border.all(
                          color: sample.textHigh.withValues(alpha: .24),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                Space.xs,
                Space.sm,
                Space.xs,
                Space.xxs,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      option.label,
                      style: theme.textTheme.titleSmall,
                    ),
                  ),
                  Icon(
                    selected
                        ? Icons.check_circle_rounded
                        : Icons.circle_outlined,
                    size: 20,
                    color: selected ? outline : p.textMid,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
