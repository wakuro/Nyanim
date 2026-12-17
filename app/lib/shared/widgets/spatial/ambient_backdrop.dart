import 'dart:ui';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../media/artwork_scope.dart';

/// L'atmosphère de la page.
///
/// Trois couches, du fond vers l'avant : le bandeau de l'œuvre mise en avant,
/// très flouté et sombre ; deux halos colorés qui décollent le contenu du
/// fond ; enfin un voile dégradé qui garantit le contraste du texte.
///
/// C'est ce qui rend l'interface « spatiale » sans ajouter une seule ombre :
/// le contenu paraît flotter devant une profondeur réelle, et non posé sur
/// un aplat.
/// Largeur de décodage du fond ambiant, en pixels.
///
/// Indépendante de la taille de la fenêtre, et c'est voulu : l'image est
/// floutée puis réduite à 32 % d'opacité. Au-delà de quelques centaines de
/// pixels, chaque pixel supplémentaire est décodé, flouté, puis rendu
/// invisible.
const _largeurFond = 400;

class AmbientBackdrop extends StatelessWidget {
  const AmbientBackdrop({
    super.key,
    required this.child,
    this.imageUrl,
    this.tone,
    this.blur = 90,
    this.imageOpacity = 0.32,
  });

  final Widget child;

  /// Le **backdrop** de l'œuvre — jamais son affiche : une image 2:3 étirée
  /// en fond plein écran est immédiatement perceptible.
  final String? imageUrl;

  /// Couleur dominante de l'œuvre, déjà harmonisée par l'appelant.
  final Color? tone;
  final double blur;
  final double imageOpacity;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final accent = tone ?? p.brand;
    final imageUrl = ArtworkScope.url(context, this.imageUrl);

    return DecoratedBox(
      decoration: BoxDecoration(color: p.canvas),
      child: Stack(
        fit: StackFit.expand,
        children: [
          // `imageOpacity: 0` veut dire « pas de couche image » : l'accueil
          // s'en sert parce que son carrousel porte déjà le bandeau. On
          // n'instancie alors ni le téléchargement, ni le flou plein écran —
          // un `Opacity(0)` aurait laissé les deux en place pour rien.
          if (imageUrl != null && imageOpacity > 0)
            RepaintBoundary(
              child: AnimatedSwitcher(
                duration: Motion.duration(context, Motion.slow),
                switchInCurve: Motion.standard,
                child: ImageFiltered(
                  key: ValueKey(imageUrl),
                  imageFilter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
                  child: Opacity(
                    opacity: imageOpacity,
                    child: CachedNetworkImage(
                      imageUrl: imageUrl,
                      fadeInDuration: Motion.duration(context, Motion.fast),
                      fadeOutDuration: Duration.zero,
                      fit: BoxFit.cover,
                      alignment: Alignment.topCenter,
                      // Cette couche est floutée à sigma 90 : le détail
                      // qu'on paierait à décoder en 3840x2160 — 31,6 Mo —
                      // est précisément ce que le flou détruit. Quatre cents
                      // pixels donnent le même rendu pour un centième du
                      // coût, en mémoire comme en travail de flou.
                      memCacheWidth: _largeurFond,
                      maxWidthDiskCache: _largeurFond,
                      errorWidget: (_, __, ___) => const SizedBox.shrink(),
                    ),
                  ),
                ),
              ),
            ),
          RepaintBoundary(
            child: _Aurora(accent: accent, palette: p),
          ),
          // Le voile : sans lui, le texte de la page repose sur une image et
          // devient illisible dès qu'un backdrop clair arrive.
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  p.canvas.withValues(alpha: 0.10),
                  p.canvas.withValues(alpha: 0.55),
                  p.canvas.withValues(alpha: 0.92),
                  p.canvas,
                ],
                stops: const [0.0, 0.42, 0.72, 1.0],
              ),
            ),
          ),
          child,
        ],
      ),
    );
  }
}

/// Deux halos très diffus, dans la teinte de l'application. Ils remplacent
/// l'aplat de fond et donnent la sensation de volume à coût nul.
class _Aurora extends StatelessWidget {
  const _Aurora({required this.accent, required this.palette});

  final Color accent;
  final AppPalette palette;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        children: [
          Align(
            alignment: const Alignment(-0.85, -0.95),
            child: _Blob(color: accent.withValues(alpha: 0.30), size: 760),
          ),
          Align(
            alignment: const Alignment(1.1, -0.2),
            child: _Blob(
              color: palette.brandBright.withValues(alpha: 0.18),
              size: 620,
            ),
          ),
        ],
      ),
    );
  }
}

class _Blob extends StatelessWidget {
  const _Blob({required this.color, required this.size});

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: RadialGradient(
          colors: [color, color.withValues(alpha: 0)],
          stops: const [0.0, 1.0],
        ),
      ),
    );
  }
}
