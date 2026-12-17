import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import 'artwork_scope.dart';

/// Image distante avec un vide **teinté**, pas gris.
///
/// Sur une grille de trente affiches, quelques cases encore vides en gris
/// standard cassent l'ambiance de toute la page ; dans la teinte de l'œuvre,
/// elles passent pour une intention.
///
/// L'image est décodée **à la taille où elle est montrée**, jamais à la
/// sienne. Sans ce plafond, une affiche TMDB de 2000×3000 occupe 22,9 Mo en
/// mémoire, et un bandeau de 3840×2160 en occupe 31,6 — quelle que soit la
/// case de 46 px où on la peint. Une page d'accueil qui en aligne quarante
/// demandait ainsi près d'un gigaoctet de bitmaps, plus le travail du GPU
/// pour les réduire à chaque image affichée.
class SmartImage extends StatelessWidget {
  const SmartImage({
    super.key,
    required this.url,
    this.fit = BoxFit.cover,
    this.tone,
    this.placeholderColor,
    this.alignment = Alignment.center,
    this.fallbackIcon = Icons.movie_outlined,
    this.onRetry,
    this.onError,
    this.largeurDecodage,
    this.backdrop = false,
  });

  final String? url;
  final bool backdrop;
  final BoxFit fit;
  final Color? tone;

  /// Fond uni de chargement et d’erreur, à la place du dégradé par défaut.
  final Color? placeholderColor;
  final Alignment alignment;
  final IconData fallbackIcon;

  /// La vignette parente peut relancer une image qui a échoué, sans
  /// recharger les autres affiches déjà visibles.
  final VoidCallback? onRetry;
  final ValueChanged<String>? onError;

  /// Largeur de décodage imposée, en **points**, quand la contrainte reçue
  /// n'est pas fiable.
  ///
  /// Un seul cas le justifie : une taille animée. L'affiche du simulcast
  /// passe de 74 à 92 points au survol, et la contrainte change alors à
  /// chaque image — donc la cible de décodage aussi. `CachedNetworkImage`
  /// relance sa résolution à chaque nouvelle valeur et réaffiche son
  /// placeholder entre deux décodages : l'image disparaît puis revient
  /// pendant le zoom.
  ///
  /// L'appelant fixe donc la cible à sa taille maximale, une fois pour
  /// toutes. Corriger cela dans le calcul général — en arrondissant toutes
  /// les images à un palier — coûtait 60 % de largeur sur une vignette de
  /// planning de 40 points, soit deux fois et demie sa mémoire, sur une page
  /// qui en aligne quarante. Le défaut était local, le remède l'est aussi.
  final double? largeurDecodage;

  /// Plafond des vignettes, en pixels physiques.
  static const _plafond = 1600;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final base = tone ?? p.surfaceRaised;
    final url = ArtworkScope.url(context, this.url);

    Widget placeholder({bool failed = false}) => DecoratedBox(
      decoration: BoxDecoration(
        color: placeholderColor,
        gradient: placeholderColor != null
            ? null
            : LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [base.withValues(alpha: 0.55), p.surface],
              ),
      ),
      child: failed
          ? Center(
              child: Icon(
                fallbackIcon,
                color: p.textLow.withValues(alpha: 0.6),
              ),
            )
          : const SizedBox.expand(),
    );

    if (url == null || url.isEmpty) return placeholder(failed: true);
    if (url.startsWith('assets/welcome/')) {
      return Image.asset(
        url,
        fit: fit,
        alignment: alignment,
        excludeFromSemantics: true,
        errorBuilder: (_, _, _) => placeholder(failed: true),
      );
    }
    // Les bandeaux de démonstration sont des aplats, sans fichier à télécharger.
    if (url.startsWith('demo://')) return placeholder();

    return LayoutBuilder(
      builder: (context, constraints) {
        // La densité de l'écran fait partie du calcul : sur un Retina, une
        // case de 150 points demande bien 300 pixels, et s'arrêter à 150
        // rendrait l'affiche floue.
        final densite = MediaQuery.devicePixelRatioOf(context);
        final largeur = backdrop
            ? _largeurFond(constraints, densite)
            : _cible(largeurDecodage ?? constraints.maxWidth, densite);
        final hauteur = _cible(constraints.maxHeight, densite);
        // TMDB fournit une miniature CDN : pas de deuxième téléchargement
        // de l'original, ni de transformation des URL personnelles du NAS.
        final original = url.replaceFirst(_cdnSize, _original);
        final target = backdrop ? original : _miniature(original, largeur);
        final preview =
            target.startsWith(_original) && (backdrop || (largeur ?? 0) > 780)
            ? target.replaceFirst('/original/', backdrop ? '/w780/' : '/w342/')
            : null;
        Widget lowRes({bool failed = false}) => preview == null
            ? placeholder(failed: failed)
            : CachedNetworkImage(
                imageUrl: preview,
                fit: fit,
                alignment: alignment,
                fadeInDuration: Duration.zero,
                fadeOutDuration: Duration.zero,
                placeholder: (_, __) => placeholder(),
                errorWidget: (_, __, ___) => placeholder(failed: failed),
              );

        return CachedNetworkImage(
          imageUrl: target,
          errorListener: onError == null
              ? null
              : (_) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (context.mounted) onError!(url);
                  });
                },
          fit: fit,
          alignment: alignment,
          // L’aperçu disparaît dès la première trame décodée. Un fondu
          // d’entrée seul expose alors le fond pendant une ou plusieurs trames.
          fadeInDuration: Duration.zero,
          fadeOutDuration: Duration.zero,
          // L'une des deux dimensions suffit à borner le décodage ; les
          // donner toutes les deux déformerait le rapport de l'image.
          memCacheWidth: largeur,
          memCacheHeight: !backdrop && largeur == null ? hauteur : null,
          // Le fichier gardé sur disque est réduit lui aussi : sans cela,
          // chaque lancement redécode l'original depuis le cache, et le
          // problème se reposerait entier au démarrage suivant.
          maxWidthDiskCache: backdrop ? 3840 : largeur ?? _plafond,
          placeholder: (_, __) => lowRes(),
          errorWidget: (_, __, ___) => onRetry == null
              ? lowRes(failed: true)
              : ColoredBox(
                  color: base,
                  child: Center(
                    child: IconButton(
                      tooltip: 'Réessayer de charger l’affiche',
                      icon: const Icon(Icons.refresh_rounded),
                      onPressed: onRetry,
                    ),
                  ),
                ),
        );
      },
    );
  }

  static const _original = 'https://image.tmdb.org/t/p/original/';
  static final _cdnSize = RegExp(r'^https://image\.tmdb\.org/t/p/w\d+/');

  // Demander au CDN le palier supérieur à la largeur physique, même si le
  // catalogue fournissait un ancien aperçu. Les autres hôtes sont inchangés.
  static String _miniature(String url, int? width) {
    if (width == null || !url.startsWith(_original)) {
      return url;
    }
    for (final size in const [92, 154, 185, 342, 500, 780]) {
      if (width <= size) return url.replaceFirst('/original/', '/w$size/');
    }
    return url;
  }

  // Pour couvrir une fenêtre étroite, la hauteur peut imposer plus de pixels
  // que la largeur. Les paliers évitent un décodage à chaque pixel de resize.
  static int _largeurFond(BoxConstraints constraints, double density) {
    final size =
        math.max(constraints.maxWidth, constraints.maxHeight * 16 / 9) *
        density;
    return const [
      960,
      1280,
      1920,
      2560,
      3072,
      3840,
    ].firstWhere((width) => width >= size, orElse: () => 3840);
  }

  /// Taille de décodage pour une contrainte donnée, ou ``null`` si elle
  /// n'est pas exploitable.
  ///
  /// Une contrainte infinie ne dit rien de la place réellement occupée :
  /// mieux vaut alors le plafond général qu'un chiffre inventé.
  static int? _cible(double contrainte, double densite) {
    if (!contrainte.isFinite || contrainte <= 0) return null;
    return math.min((contrainte * densite).round(), _plafond);
  }
}
