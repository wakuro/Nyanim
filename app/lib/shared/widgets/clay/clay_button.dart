import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import 'clay_surface.dart';
import 'clay_tappable.dart';

/// Hiérarchie des actions. Une seule [ClayVariant.primary] par écran :
/// le ton très clair du bouton principal ne fonctionne que s'il est rare.
enum ClayVariant {
  /// Fond très clair (`accentSoft`), texte prune sombre. « Lire ».
  primary,

  /// Action principale sur un panneau clair teinté de la marque.
  brand,

  /// Pâte teintée dans le fond. Action secondaire courante.
  soft,

  /// Sans relief au repos, se matérialise au survol. Actions tertiaires.
  ghost,

  /// Verre teinté par-dessus une image (carrousel, lecteur).
  overlay,

  /// Destructif.
  danger,
}

class ClayButton extends StatelessWidget {
  const ClayButton({
    super.key,
    required this.label,
    this.onPressed,
    this.icon,
    this.variant = ClayVariant.soft,
    this.expand = false,
    this.dense = false,
    this.wrapLabel = false,
    this.tooltip,
  });

  final String label;
  final bool wrapLabel;
  final VoidCallback? onPressed;
  final IconData? icon;
  final ClayVariant variant;

  /// Occupe toute la largeur disponible (formulaires, panneaux étroits).
  final bool expand;
  final bool dense;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final enabled = onPressed != null;

    final button = ClayTappable(
      onTap: onPressed,
      enabled: enabled,
      semanticLabel: label,
      builder: (context, hovered, pressed) {
        final spec = _spec(p, variant, hovered: hovered, enabled: enabled);

        return ClaySurface(
          control: true,
          relief: pressed
              ? ClayRelief.inset
              : (variant == ClayVariant.ghost && !hovered
                    ? ClayRelief.flat
                    : ClayRelief.raised),
          depth: variant == ClayVariant.primary ? Depth.floating : Depth.raised,
          color: spec.background,
          glow: spec.glow,
          glowStrength: hovered && enabled ? 0.5 : 0.0,
          intensity: enabled ? 1.0 : 0.45,
          borderRadius: dense ? Radii.rSm : Radii.rMd,
          border: variant == ClayVariant.overlay
              ? Border.all(color: p.clayLight.withValues(alpha: 0.18))
              : null,
          padding: EdgeInsets.symmetric(
            horizontal: dense ? Space.sm : Space.lg,
            vertical: dense ? Space.xs : Space.sm + 2,
          ),
          child: Row(
            mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (icon != null) ...[
                Icon(icon, size: dense ? 16 : 19, color: spec.foreground),
                SizedBox(width: dense ? Space.xxs + 2 : Space.xs),
              ],
              Flexible(
                child: ExcludeSemantics(
                  child: Text(
                    label,
                    overflow: wrapLabel
                        ? TextOverflow.visible
                        : TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style:
                        (dense
                                ? Theme.of(context).textTheme.labelMedium
                                : Theme.of(context).textTheme.labelLarge)
                            ?.copyWith(color: spec.foreground),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );

    final sized = expand
        ? SizedBox(width: double.infinity, child: button)
        : button;
    return tooltip == null ? sized : Tooltip(message: tooltip!, child: sized);
  }
}

/// Bouton icône seule — même matière, forme circulaire.
class ClayIconButton extends StatelessWidget {
  const ClayIconButton({
    super.key,
    required this.icon,
    this.onPressed,
    this.variant = ClayVariant.soft,
    this.size = 44,
    this.iconSize,
    this.tooltip,
    this.active = false,
  });

  final IconData icon;
  final VoidCallback? onPressed;
  final ClayVariant variant;
  final double size;
  final double? iconSize;
  final String? tooltip;

  /// État « enclenché » (piste audio choisie, filtre actif) : le bouton reste
  /// creusé, ce qui se lit sans couleur supplémentaire.
  final bool active;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final enabled = onPressed != null;

    final button = ClayTappable(
      onTap: onPressed,
      enabled: enabled,
      semanticLabel: tooltip,
      builder: (context, hovered, pressed) {
        final spec = _spec(p, variant, hovered: hovered, enabled: enabled);
        return ClaySurface(
          control: true,
          width: size,
          height: size,
          relief: pressed || active
              ? ClayRelief.inset
              : (variant == ClayVariant.ghost && !hovered
                    ? ClayRelief.flat
                    : ClayRelief.raised),
          depth: Depth.raised,
          color: active ? p.brandDeep : spec.background,
          borderRadius: BorderRadius.circular(size),
          intensity: enabled ? 1.0 : 0.45,
          border: variant == ClayVariant.overlay
              ? Border.all(color: p.clayLight.withValues(alpha: 0.18))
              : null,
          child: Center(
            child: Icon(
              icon,
              size: iconSize ?? size * 0.42,
              color: active ? p.accentSoft : spec.foreground,
            ),
          ),
        );
      },
    );

    return tooltip == null ? button : Tooltip(message: tooltip!, child: button);
  }
}

class _ButtonSpec {
  const _ButtonSpec(this.background, this.foreground, this.glow);
  final Color background;
  final Color foreground;
  final Color? glow;
}

_ButtonSpec _spec(
  AppPalette p,
  ClayVariant variant, {
  required bool hovered,
  required bool enabled,
}) {
  return switch (variant) {
    ClayVariant.primary => _ButtonSpec(
      hovered ? p.accentGlow : p.accentSoft,
      p.onAccent,
      p.accent,
    ),
    ClayVariant.brand => _ButtonSpec(
      hovered ? p.brandDeep : p.brand,
      Colors.white,
      p.brand,
    ),
    ClayVariant.soft => _ButtonSpec(
      hovered ? p.surfaceHigh : p.surfaceRaised,
      enabled ? p.textHigh : p.textLow,
      null,
    ),
    ClayVariant.ghost => _ButtonSpec(
      hovered ? p.surfaceRaised : p.surface,
      enabled ? p.textMid : p.textLow,
      null,
    ),
    ClayVariant.overlay => _ButtonSpec(
      p.voidBg.withValues(alpha: hovered ? 0.62 : 0.42),
      p.textHigh,
      null,
    ),
    ClayVariant.danger => _ButtonSpec(
      hovered ? p.danger.withValues(alpha: 0.22) : p.surfaceRaised,
      p.danger,
      null,
    ),
  };
}
