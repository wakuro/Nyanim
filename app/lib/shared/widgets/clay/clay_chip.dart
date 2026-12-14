import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import 'clay_surface.dart';
import 'clay_tappable.dart';

/// Puce sélectionnable — genres, saisons, filtres de bibliothèque.
///
/// La sélection est signalée par le **creux**, pas seulement par la couleur :
/// l'état reste lisible en niveaux de gris et pour un daltonien.
class ClayChip extends StatelessWidget {
  const ClayChip({
    super.key,
    required this.label,
    this.onTap,
    this.selected = false,
    this.icon,
    this.tone,
  });

  final String label;
  final VoidCallback? onTap;
  final bool selected;
  final IconData? icon;

  /// Teinte optionnelle (couleur de l'œuvre, santé du swarm).
  final Color? tone;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;

    return ClayTappable(
      onTap: onTap,
      enabled: onTap != null,
      hoverLift: 1.5,
      semanticLabel: label,
      builder: (context, hovered, pressed) => ClaySurface(
        control: true,
        relief: selected || pressed ? ClayRelief.inset : ClayRelief.raised,
        depth: Depth.content,
        color: selected ? p.brandDeep : (hovered ? p.surfaceHigh : p.surface),
        borderRadius: Radii.rPill,
        padding: const EdgeInsets.symmetric(
          horizontal: Space.md,
          vertical: Space.xs,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (tone != null) ...[
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(color: tone, shape: BoxShape.circle),
              ),
              const SizedBox(width: Space.xs),
            ],
            if (icon != null) ...[
              Icon(icon, size: 15, color: selected ? p.accentSoft : p.textMid),
              const SizedBox(width: Space.xxs + 2),
            ],
            Flexible(
              child: ExcludeSemantics(
                child: Text(
                  label,
                  style: Theme.of(context).textTheme.labelMedium
                      ?.copyWith(color: selected ? p.accentSoft : p.textMid),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Étiquette non cliquable : `1080p`, `VOSTFR`, `AV1`, `2024`.
///
/// Volontairement sans relief — une page de fiche en compte cinq à dix, les
/// mettre toutes en pâte transformerait la fiche en tas de galets.
class ClayBadge extends StatelessWidget {
  const ClayBadge({
    super.key,
    required this.label,
    this.tone,
    this.emphasized = false,
    this.onImage = false,
    this.icon,
  });

  final String label;
  final Color? tone;
  final bool emphasized;

  /// Pastille posée sur une illustration.
  ///
  /// Les fonds translucides des deux autres variantes laissent passer
  /// l'image : sur une affiche claire ou chargée, l'étiquette devient
  /// illisible. Ici le fond est franchement opaque et le texte prend la
  /// teinte pleine — le seul réglage qui tienne quelle que soit l'affiche.
  final bool onImage;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final c = !p.isDark && (tone == p.accentGlow || tone == p.accentSoft)
        ? p.brandDeep
        : tone ?? p.textMid;

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: Space.xs + 2,
        vertical: 3,
      ),
      decoration: BoxDecoration(
        color: onImage
            ? p.voidBg.withValues(alpha: 0.94)
            : emphasized
            ? c.withValues(alpha: 0.16)
            : p.surfaceSunken.withValues(alpha: 0.65),
        borderRadius: Radii.rXs,
        border: Border.all(
          color: onImage
              ? c.withValues(alpha: 0.60)
              : emphasized
              ? c.withValues(alpha: 0.38)
              : p.hairline,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: c),
            const SizedBox(width: 4),
          ],
          // Le libellé cède plutôt que de déborder : une pastille se glisse
          // souvent dans une rangée déjà chargée, à côté d'autres éléments de
          // largeur fixe, dans une cellule de grille qui rétrécit avec la
          // fenêtre.
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelSmall
                  ?.copyWith(color: c, letterSpacing: 0.5),
            ),
          ),
        ],
      ),
    );
  }
}

/// Pastille de santé du swarm.
///
/// Affichée partout où une source est proposée : en pair-à-pair, une release
/// impeccable sans pairs ne se lit pas, et l'utilisateur doit pouvoir en
/// juger avant de lancer la lecture (`app/README.md`, section lecteur).
class SwarmDot extends StatelessWidget {
  const SwarmDot({
    super.key,
    required this.health,
    required this.seeders,
    this.showCount = true,
  });

  final String health;
  final int seeders;
  final bool showCount;

  static String labelOf(String health) => switch (health) {
    'excellent' => 'Excellent',
    'good' => 'Bon',
    'fair' => 'Moyen',
    _ => 'Faible',
  };

  @override
  Widget build(BuildContext context) {
    final color = context.palette.swarm(health);

    return Tooltip(
      message: '${labelOf(health)} — $seeders pairs',
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(color: color.withValues(alpha: 0.5), blurRadius: 8),
              ],
            ),
          ),
          if (showCount) ...[
            const SizedBox(width: Space.xs),
            Text(
              '$seeders',
              style: Theme.of(context).textTheme.labelSmall
                  ?.copyWith(color: color, letterSpacing: 0),
            ),
          ],
        ],
      ),
    );
  }
}
