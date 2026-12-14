import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';

/// Comment la matière est éclairée.
///
/// La lumière de Nyanim vient toujours du **haut-gauche**. Toute la crédibilité
/// du claymorphisme tient à cette convention : deux widgets éclairés de deux
/// côtés différents sur le même écran, et la profondeur s'effondre.
enum ClayRelief {
  /// Le bloc sort du fond. Défaut des cartes et des boutons au repos.
  raised,

  /// Aucun relief : la surface est au même niveau que son fond. Sert aux
  /// grandes zones (la carte d'un rail entier n'a pas à sortir de la page).
  flat,

  /// Le bloc est creusé dans le fond : piste de curseur, champ de saisie,
  /// bouton enfoncé.
  inset,
}

/// La primitive de tout le design system.
///
/// Un seul widget produit les trois états de matière ; les composants de plus
/// haut niveau (bouton, puce, panneau) ne font que le paramétrer. On évite
/// ainsi la dérive classique où chaque écran réinvente ses propres ombres.
class ClaySurface extends StatelessWidget {
  const ClaySurface({
    super.key,
    this.child,
    this.color,
    this.relief = ClayRelief.raised,
    this.depth = Depth.raised,
    this.borderRadius = Radii.rMd,
    this.padding,
    this.width,
    this.height,
    this.glow,
    this.glowStrength = 0.0,
    this.intensity = 1.0,
    this.control = false,
    this.clipBehavior = Clip.none,
    this.border,
  });

  final Widget? child;

  /// Par défaut [AppPalette.surfaceRaised] — la couleur d'un bloc en relief.
  final Color? color;
  final ClayRelief relief;

  /// Plan de profondeur : pilote l'échelle des ombres (`Depth.shadowScale`).
  final Depth depth;
  final BorderRadius borderRadius;
  final EdgeInsetsGeometry? padding;
  final double? width;
  final double? height;

  /// Halo coloré projeté autour du bloc — réservé aux éléments actifs
  /// (bouton primaire survolé, source en cours de lecture).
  final Color? glow;
  final double glowStrength;

  /// Atténue tout le relief d'un coup, sans changer les couleurs. Utilisé
  /// pour désaturer un contrôle désactivé.
  final double intensity;

  /// Un bouton reste près de son support, même au premier plan.
  final bool control;
  final Clip clipBehavior;
  final BoxBorder? border;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final base = color ?? p.surfaceRaised;
    final scale = depth.shadowScale * intensity;

    final decoration = BoxDecoration(
      borderRadius: borderRadius,
      border: border,
      gradient: _fill(base, p),
      boxShadow: relief == ClayRelief.raised ? _outerShadows(p, scale) : null,
    );

    Widget content = Container(
      width: width,
      height: height,
      padding: padding,
      decoration: decoration,
      clipBehavior: clipBehavior,
      child: child,
    );

    if (relief == ClayRelief.inset) {
      content = CustomPaint(
        foregroundPainter: _InnerShadowPainter(
          borderRadius: borderRadius,
          shadow: p.clayShadow.withValues(alpha: 0.55 * intensity),
          light: p.clayLight.withValues(
            alpha: (p.isDark ? 0.10 : 0.85) * intensity,
          ),
          blur: 10 * intensity,
          offset: 4 * intensity,
        ),
        child: content,
      );
    }

    if (glow != null && glowStrength > 0) {
      content = DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: borderRadius,
          boxShadow: [
            BoxShadow(
              color: glow!.withValues(alpha: 0.42 * glowStrength),
              blurRadius: 46 * glowStrength,
              spreadRadius: -6,
              offset: control ? const Offset(0, 3) : const Offset(0, 10),
            ),
          ],
        ),
        child: content,
      );
    }

    return content;
  }

  /// Le dégradé qui donne son volume à la pâte : plus clair du côté de la
  /// lumière, plus sombre à l'opposé — inversé quand la forme est creusée.
  Gradient _fill(Color base, AppPalette p) {
    final lift = p.isDark ? 0.035 : 0.013;
    final drop = p.isDark ? 0.028 : 0.022;
    final lighter = _shift(base, lift);
    final darker = _shift(base, -drop);

    return switch (relief) {
      ClayRelief.raised => LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [lighter, base, darker],
        stops: const [0.0, 0.55, 1.0],
      ),
      ClayRelief.inset => LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [darker, base],
      ),
      ClayRelief.flat => LinearGradient(colors: [base, base]),
    };
  }

  List<BoxShadow> _outerShadows(AppPalette p, double scale) {
    if (scale <= 0) return const [];
    if (control) {
      final strength = scale.clamp(0.0, 1.0);
      return [
        BoxShadow(
          color: p.clayShadow.withValues(
            alpha: (p.isDark ? .38 : .20) * strength,
          ),
          blurRadius: 10 * strength,
          spreadRadius: -2,
          offset: const Offset(2, 3) * strength,
        ),
        BoxShadow(
          color: p.clayLight.withValues(
            alpha: (p.isDark ? .08 : .52) * strength,
          ),
          blurRadius: 8 * strength,
          spreadRadius: -2,
          offset: const Offset(-1, -2) * strength,
        ),
      ];
    }
    return [
      // L'ombre portée, du côté opposé à la lumière.
      BoxShadow(
        color: p.clayShadow.withValues(
          alpha: (p.isDark ? 0.55 : 0.28) * scale.clamp(0, 1.4),
        ),
        blurRadius: 26 * scale,
        spreadRadius: -2,
        offset: Offset(7 * scale, 9 * scale),
      ),
      // Le reflet, côté lumière : c'est lui qui fait la « pâte », pas l'ombre.
      BoxShadow(
        color: p.clayLight.withValues(
          alpha: (p.isDark ? 0.11 : 0.85) * scale.clamp(0, 1.2),
        ),
        blurRadius: 20 * scale,
        spreadRadius: -4,
        offset: Offset(-6 * scale, -7 * scale),
      ),
    ];
  }

  static Color _shift(Color c, double amount) {
    final hsl = HSLColor.fromColor(c);
    return hsl
        .withLightness((hsl.lightness + amount).clamp(0.0, 1.0))
        .toColor();
  }
}

/// Ombre **interne** : Flutter n'a pas d'équivalent de `inset box-shadow`, on
/// la peint donc à la main en floutant le complément du rectangle arrondi.
class _InnerShadowPainter extends CustomPainter {
  const _InnerShadowPainter({
    required this.borderRadius,
    required this.shadow,
    required this.light,
    required this.blur,
    required this.offset,
  });

  final BorderRadius borderRadius;
  final Color shadow;
  final Color light;
  final double blur;
  final double offset;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final rrect = borderRadius.toRRect(rect);

    canvas.save();
    canvas.clipRRect(rrect);

    void band(Color color, Offset shift) {
      final outer = Path()..addRect(rect.inflate(size.longestSide));
      final inner = Path()..addRRect(rrect.shift(shift));
      final ring = Path.combine(PathOperation.difference, outer, inner);
      canvas.drawPath(
        ring,
        Paint()
          ..color = color
          ..maskFilter = ui.MaskFilter.blur(ui.BlurStyle.normal, blur),
      );
    }

    // Creux : le haut-gauche reçoit l'ombre, le bas-droite le reflet.
    band(shadow, Offset(offset, offset));
    band(light, Offset(-offset, -offset));

    canvas.restore();
  }

  @override
  bool shouldRepaint(_InnerShadowPainter old) =>
      old.shadow != shadow ||
      old.light != light ||
      old.blur != blur ||
      old.offset != offset ||
      old.borderRadius != borderRadius;
}
