import 'package:flutter/material.dart';

/// Grille d'espacement — multiples de 4, la seule échelle autorisée.
///
/// Une interface « spatiale » ne tient que si les distances sont
/// prévisibles : c'est l'écart régulier entre les plans qui donne la
/// sensation de profondeur, pas l'ombre elle-même.
class Space {
  const Space._();

  static const double xxs = 4;
  static const double xs = 8;
  static const double sm = 12;
  static const double md = 16;
  static const double lg = 24;
  static const double xl = 32;
  static const double xxl = 48;
  static const double xxxl = 72;

  /// Marge latérale des pages bureau : le contenu ne colle jamais au bord.
  static const double gutter = 56;
}

/// Rayons. Le claymorphisme vit dans les grands rayons : en dessous de 14 px
/// la forme redevient une carte plate ordinaire.
class Radii {
  const Radii._();

  static const double xs = 10;
  static const double sm = 14;
  static const double md = 20;
  static const double lg = 28;
  static const double xl = 36;
  static const double pill = 999;

  static const BorderRadius rXs = BorderRadius.all(Radius.circular(xs));
  static const BorderRadius rSm = BorderRadius.all(Radius.circular(sm));
  static const BorderRadius rMd = BorderRadius.all(Radius.circular(md));
  static const BorderRadius rLg = BorderRadius.all(Radius.circular(lg));
  static const BorderRadius rXl = BorderRadius.all(Radius.circular(xl));
  static const BorderRadius rPill = BorderRadius.all(Radius.circular(pill));
}

/// Durées et courbes. Tout ce qui bouge dans Nyanim utilise ces valeurs :
/// une interface où chaque animation a sa propre durée paraît brouillonne
/// même quand chaque animation prise isolément est correcte.
class Motion {
  const Motion._();

  /// Retour tactile immédiat (enfoncement d'un bouton).
  static const Duration instant = Duration(milliseconds: 90);

  static bool reduced(BuildContext context) =>
      MediaQuery.disableAnimationsOf(context) ||
      MediaQuery.accessibleNavigationOf(context);

  static Duration duration(BuildContext context, Duration value) =>
      reduced(context) ? Duration.zero : value;

  static AnimationStyle dialog(BuildContext context) => reduced(context)
      ? AnimationStyle.noAnimation
      : const AnimationStyle(duration: instant, reverseDuration: instant);

  /// Survol, changement d'état d'un contrôle.
  static const Duration fast = Duration(milliseconds: 180);

  /// Transition de plan, ouverture d'un panneau.
  static const Duration base = Duration(milliseconds: 320);

  /// Mouvement de scène : carrousel, ouverture de fiche.
  static const Duration slow = Duration(milliseconds: 620);

  static const Duration breath = Duration(milliseconds: 1450);

  /// Rotation automatique du carrousel géant.
  static const Duration carousel = Duration(seconds: 9);

  /// Décélération douce, sans rebond : la matière « clay » est lourde.
  static const Curve standard = Curves.easeOutCubic;
  static const Curve emphasized = Cubic(0.2, 0.0, 0.0, 1.0);
  static const Curve press = Curves.easeOutQuad;
}

/// Les plans de profondeur de l'interface spatiale.
///
/// Chaque niveau correspond à une distance perçue par rapport au fond ; le
/// parallaxe et l'intensité des ombres en découlent, ils ne sont jamais
/// choisis à la main dans un widget.
enum Depth {
  /// Décor : image de fond, halo, grain. Bouge le moins.
  background,

  /// Contenu ordinaire : affiches, rails, texte.
  content,

  /// Éléments en relief : cartes survolées, boutons.
  raised,

  /// Panneaux flottants : sélecteur de source, menus.
  floating,

  /// Barre de navigation, superpositions du lecteur.
  overlay,
}

extension DepthGeometry on Depth {
  /// Facteur de parallaxe : 0 = fixe avec la page, 1 = suit le pointeur.
  double get parallax => switch (this) {
    Depth.background => 0.14,
    Depth.content => 0.34,
    Depth.raised => 0.55,
    Depth.floating => 0.78,
    Depth.overlay => 0.0,
  };

  /// Multiplicateur appliqué aux ombres « clay ».
  double get shadowScale => switch (this) {
    Depth.background => 0.0,
    Depth.content => 0.7,
    Depth.raised => 1.0,
    Depth.floating => 1.5,
    Depth.overlay => 1.9,
  };

  double get elevationZ => switch (this) {
    Depth.background => 0,
    Depth.content => 2,
    Depth.raised => 8,
    Depth.floating => 20,
    Depth.overlay => 32,
  };
}

/// Proportions d'image, imposées par les fournisseurs de métadonnées.
class MediaRatio {
  const MediaRatio._();

  /// Affiche AniList / TMDB.
  static const double poster = 2 / 3;

  /// Bandeau (backdrop) : ce que le carrousel géant utilise, jamais l'affiche.
  static const double backdrop = 16 / 9;

  /// Vignette d'épisode.
  static const double thumbnail = 16 / 9;
}
