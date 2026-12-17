import 'package:flutter/material.dart';

/// Palette de Nyanim, dérivée d'une graine par thème.
///
/// Tout le reste — fond, surfaces, texte, boutons — est la même teinte
/// assombrie ou éclaircie, avec une saturation qui décroît aux extrêmes pour
/// éviter l'effet « violet fluo » des dégradés monochromes naïfs. Changer
/// [seed] suffit à retendre l'application entière ; c'est le seul endroit où
/// la couleur de base du thème est définie.
@immutable
class AppPalette extends ThemeExtension<AppPalette> {
  const AppPalette({
    required this.brightness,
    required this.seed,
    required this.voidBg,
    required this.canvas,
    required this.surface,
    required this.surfaceRaised,
    required this.surfaceHigh,
    required this.surfaceSunken,
    required this.brandDeep,
    required this.brand,
    required this.brandBright,
    required this.accent,
    required this.accentSoft,
    required this.accentGlow,
    required this.onAccent,
    required this.textHigh,
    required this.textMid,
    required this.textLow,
    required this.hairline,
    required this.clayLight,
    required this.clayShadow,
    required this.swarmExcellent,
    required this.swarmGood,
    required this.swarmFair,
    required this.swarmPoor,
    required this.danger,
  });

  /// La graine de Prune, le thème par défaut.
  static const Color kSeed = Color(0xFF643E5B);

  /// Construit toute l'échelle à partir de la teinte de [seed].
  ///
  /// `sat` diminue vers les extrémités (fonds très sombres, boutons très
  /// clairs) : à luminosité 8 % ou 88 %, une saturation constante donnerait
  /// respectivement une bouillie aubergine et un rose bonbon.
  factory AppPalette.fromSeed(Color seed, Brightness brightness) {
    final hsl = HSLColor.fromColor(seed);
    final h = hsl.hue;
    final s = hsl.saturation;

    Color tone(double lightness, [double? saturation]) => HSLColor.fromAHSL(
      1,
      h,
      (saturation ?? s).clamp(0.0, 1.0),
      lightness.clamp(0.0, 1.0),
    ).toColor();

    if (brightness == Brightness.dark) {
      return AppPalette(
        brightness: brightness,
        seed: seed,
        voidBg: tone(0.045, s * 0.85),
        canvas: tone(0.078, s * 0.82),
        surface: tone(0.118, s * 0.80),
        surfaceRaised: tone(0.158, s * 0.80),
        surfaceHigh: tone(0.205, s * 0.84),
        surfaceSunken: tone(0.058, s * 0.86),
        brandDeep: tone(0.255),
        brand: seed,
        brandBright: tone(0.44, s * 1.20),
        accent: tone(0.66, s * 1.70),
        accentSoft: tone(0.815, s * 1.90),
        accentGlow: tone(0.905, s * 2.00),
        onAccent: tone(0.115, s * 1.25),
        textHigh: tone(0.965, s * 0.45),
        textMid: tone(0.745, s * 0.38),
        textLow: tone(0.59, s * 0.34),
        hairline: tone(0.30, s * 0.70),
        clayLight: tone(0.42, s * 0.75),
        clayShadow: tone(0.025, s * 1.10),
        swarmExcellent: const Color(0xFF7BE3A8),
        swarmGood: const Color(0xFFBFE07A),
        swarmFair: const Color(0xFFF0B461),
        swarmPoor: const Color(0xFFE8737F),
        danger: const Color(0xFFE8737F),
      );
    }

    // Brume : toutes les surfaces claires partagent la même saturation.
    final tint = (.10 + s * .23).clamp(.12, .22);
    Color surface(double lightness) => tone(lightness, tint);

    return AppPalette(
      brightness: brightness,
      seed: seed,
      voidBg: surface(0.750),
      canvas: surface(0.805),
      surface: surface(0.834),
      surfaceRaised: surface(0.860),
      surfaceHigh: surface(0.883),
      surfaceSunken: surface(0.773),
      brandDeep: tone(0.225),
      brand: seed,
      brandBright: tone(0.40, s * 1.10),
      accent: tone(0.45, s * 1.29),
      accentSoft: tone(0.695, s * 1.15),
      accentGlow: tone(0.815, s * 1.20),
      onAccent: tone(0.125, s * 0.90),
      textHigh: tone(0.138, s * 0.78),
      textMid: tone(0.277, s * 0.52),
      textLow: tone(0.290, s * 0.40),
      hairline: surface(0.695),
      clayLight: surface(0.895),
      clayShadow: surface(0.518),
      swarmExcellent: const Color(0xFF2E7D57),
      swarmGood: const Color(0xFF6C9B2F),
      swarmFair: const Color(0xFFC57A1B),
      swarmPoor: const Color(0xFFC0392F),
      // Lisible aussi au survol, quand le bouton se teinte de rouge.
      danger: const Color(0xFF861F18),
    );
  }

  final Brightness brightness;
  final Color seed;

  /// Le noir de la scène — utilisé derrière le lecteur et le carrousel.
  final Color voidBg;

  /// Le fond de page.
  final Color canvas;

  /// Le plan par défaut d'un bloc de contenu.
  final Color surface;

  /// Un bloc qui « sort » du fond (carte, tuile).
  final Color surfaceRaised;

  /// Le plan le plus proche : panneau flottant, menu.
  final Color surfaceHigh;

  /// Un creux : piste de curseur, champ de saisie, zone évidée.
  final Color surfaceSunken;

  final Color brandDeep;
  final Color brand;
  final Color brandBright;

  /// Ton vif, réservé aux états actifs et aux accents fins.
  final Color accent;

  /// Le ton **très clair** des boutons primaires — le contraste voulu
  /// contre les fonds profonds.
  final Color accentSoft;

  /// Encore plus clair : halos, survol d'un bouton primaire.
  final Color accentGlow;

  /// Ce qui s'écrit sur [accentSoft] : un prune très sombre, jamais du noir.
  final Color onAccent;

  final Color textHigh;
  final Color textMid;
  final Color textLow;

  /// Filet de séparation — presque invisible, jamais une bordure franche.
  final Color hairline;

  /// La lumière du claymorphisme (haut-gauche).
  final Color clayLight;

  /// Son ombre (bas-droite).
  final Color clayShadow;

  final Color swarmExcellent;
  final Color swarmGood;
  final Color swarmFair;
  final Color swarmPoor;
  final Color danger;

  bool get isDark => brightness == Brightness.dark;

  /// La teinte plus lumineuse des petites commandes de la galerie.
  Color get galleryAccent => !isDark
      ? brandDeep
      : seed == kSeed
      ? const Color(0xffffc5dc)
      : accentSoft;

  RadialGradient get galleryLight => RadialGradient(
    center: const Alignment(0, -.56),
    radius: .72,
    transform: const _GalleryEllipse(),
    colors: [
      Color.lerp(
        canvas,
        isDark ? Color.lerp(brand, textMid, .12) : surfaceHigh,
        .8,
      )!,
      Color.lerp(canvas, isDark ? brand : surfaceHigh, .28)!,
      canvas,
    ],
    stops: const [0, .56, 1],
  );

  Color swarm(String health) => switch (health) {
    'excellent' => swarmExcellent,
    'good' => swarmGood,
    'fair' => swarmFair,
    _ => swarmPoor,
  };

  /// Ramène une couleur d'œuvre (`color_hex` d'AniList) dans la teinte de
  /// l'application : on garde sa personnalité, on lui impose notre
  /// luminosité, sinon un anime orange fait exploser la page.
  Color harmonize(Color other, {double strength = 0.55}) {
    final a = HSLColor.fromColor(other);
    final b = HSLColor.fromColor(seed);
    return HSLColor.fromAHSL(
      1,
      _lerpHue(a.hue, b.hue, 1 - strength),
      (a.saturation * 0.5 + b.saturation * 0.5).clamp(0.15, 0.65),
      isDark ? 0.42 : 0.55,
    ).toColor();
  }

  static double _lerpHue(double from, double to, double t) {
    var delta = (to - from) % 360;
    if (delta > 180) delta -= 360;
    return (from + delta * t) % 360;
  }

  @override
  AppPalette copyWith({Brightness? brightness, Color? seed}) =>
      AppPalette.fromSeed(seed ?? this.seed, brightness ?? this.brightness);

  @override
  AppPalette lerp(ThemeExtension<AppPalette>? other, double t) {
    if (other is! AppPalette) return this;
    return t < 0.5 ? this : other;
  }
}

class _GalleryEllipse extends GradientTransform {
  const _GalleryEllipse();

  @override
  Matrix4 transform(Rect bounds, {TextDirection? textDirection}) {
    final center = const Alignment(0, -.56).withinRect(bounds);
    return Matrix4.identity()
      ..translateByDouble(center.dx, center.dy, 0, 1)
      ..scaleByDouble(
        bounds.width / bounds.shortestSide,
        bounds.height / bounds.shortestSide,
        1,
        1,
      )
      ..translateByDouble(-center.dx, -center.dy, 0, 1);
  }
}

extension PaletteOf on BuildContext {
  /// Raccourci lu partout dans l'interface : `context.palette.accentSoft`.
  AppPalette get palette =>
      Theme.of(this).extension<AppPalette>() ??
      AppPalette.fromSeed(AppPalette.kSeed, Theme.of(this).brightness);
}
