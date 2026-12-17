import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import 'clay_surface.dart';

/// Barre de progression fine, creusée dans son fond.
///
/// Utilisée sous les affiches de « Continuer à regarder » : elle doit se
/// lire d'un coup d'œil à 3 px de haut, donc pas d'ombre portée ici, juste
/// le creux et le remplissage clair.
class ClayProgressBar extends StatelessWidget {
  const ClayProgressBar({
    super.key,
    required this.value,
    this.height = 5,
    this.color,
    this.trackColor,
    this.radius,
  });

  /// Entre 0 et 1.
  final double value;
  final double height;
  final Color? color;
  final Color? trackColor;
  final BorderRadius? radius;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final r = radius ?? BorderRadius.circular(height);

    return ClaySurface(
      relief: ClayRelief.flat,
      depth: Depth.background,
      // Un rail clair, et non `surfaceSunken` : celui-ci vaut 5,8 % de
      // luminosité, peint sur des tuiles déjà sombres. La barre existait donc
      // bien sous chaque vignette entamée — elle était simplement noire sur
      // noir, et rien ne disait d'un coup d'œil où l'on en était.
      color: trackColor ?? p.textLow.withValues(alpha: 0.22),
      borderRadius: r,
      height: height,
      clipBehavior: Clip.antiAlias,
      child: Align(
        alignment: Alignment.centerLeft,
        child: FractionallySizedBox(
          widthFactor: value.clamp(0.0, 1.0),
          // `heightFactor` autant que `widthFactor` : l'enfant est un
          // `DecoratedBox` sans enfant, donc sans hauteur propre. Posé dans
          // un `Align`, il recevait des contraintes lâches et se réduisait à
          // zéro pixel — le remplissage était bien calculé, bien coloré, et
          // haut de rien. C'est la leçon déjà tirée sur la barre du lecteur,
          // jamais reportée ici.
          heightFactor: 1,
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: r,
              gradient: LinearGradient(
                colors: [p.accent, color ?? p.accentSoft],
              ),
              boxShadow: [
                BoxShadow(
                  color: (color ?? p.accentSoft).withValues(alpha: 0.45),
                  blurRadius: 10,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Barre de lecture du lecteur.
///
/// Affiche **trois** informations superposées, et c'est délibéré : la
/// position lue, ce qui est déjà téléchargé, et le reste. En pair-à-pair le
/// tampon n'avance pas linéairement — masquer cette information donnerait
/// l'impression d'un lecteur qui gèle sans raison.
class ClayScrubBar extends StatefulWidget {
  const ClayScrubBar({
    super.key,
    required this.position,
    required this.duration,
    required this.onSeek,
    this.buffered = 0,
    this.height = 8,
  });

  /// Repères pour mesurer le rail, le remplissage et le centre de la poignée.
  static const railKey = Key('clay-scrub-rail');
  static const elapsedKey = Key('clay-scrub-elapsed');
  static const thumbKey = Key('clay-scrub-thumb');

  final Duration position;
  final Duration duration;
  final ValueChanged<Duration> onSeek;

  /// Fraction téléchargée, 0 à 1.
  final double buffered;
  final double height;

  @override
  State<ClayScrubBar> createState() => _ClayScrubBarState();
}

class _ClayScrubBarState extends State<ClayScrubBar> {
  static const _thumbSize = 14.0;

  double? _dragFraction;
  bool _hovered = false;
  double _hoverFraction = 0;

  double get _fraction {
    if (_dragFraction != null) return _dragFraction!;
    final total = widget.duration.inMilliseconds;
    if (total <= 0) return 0;
    return (widget.position.inMilliseconds / total).clamp(0.0, 1.0);
  }

  void _emit(double fraction) {
    widget.onSeek(
      Duration(
        milliseconds: (widget.duration.inMilliseconds * fraction).round(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final expanded = _hovered || _dragFraction != null;
    final duration = Motion.duration(context, Motion.fast);

    return LayoutBuilder(
      builder: (context, constraints) {
        double toFraction(Offset local) =>
            (local.dx / constraints.maxWidth).clamp(0.0, 1.0);

        return MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          onHover: (e) =>
              setState(() => _hoverFraction = toFraction(e.localPosition)),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (d) => _emit(toFraction(d.localPosition)),
            onHorizontalDragStart: (d) =>
                setState(() => _dragFraction = toFraction(d.localPosition)),
            onHorizontalDragUpdate: (d) =>
                setState(() => _dragFraction = toFraction(d.localPosition)),
            onHorizontalDragEnd: (_) {
              if (_dragFraction != null) _emit(_dragFraction!);
              setState(() => _dragFraction = null);
            },
            child: SizedBox(
              height: widget.height * 3,
              child: Stack(
                alignment: Alignment.center,
                // Aux extrémités, la moitié de la poignée dépasse du rail.
                clipBehavior: Clip.none,
                children: [
                  // Repère de survol : où l'on atterrira en cliquant.
                  if (expanded)
                    Positioned(
                      left: constraints.maxWidth * _hoverFraction - 1,
                      child: Container(
                        width: 2,
                        height: widget.height * 2.2,
                        color: p.textLow.withValues(alpha: 0.5),
                      ),
                    ),
                  // Largeur imposée : sans elle, le rail se dimensionne sur
                  // son contenu et rétrécit donc avec la progression.
                  AnimatedContainer(
                    key: ClayScrubBar.railKey,
                    duration: duration,
                    width: constraints.maxWidth,
                    height: expanded ? widget.height * 1.4 : widget.height,
                    decoration: BoxDecoration(
                      // Un rail clair, et non `voidBg` : celui-ci vaut 4,5 %
                      // de luminosité, peint par-dessus une vidéo noire. Au
                      // départ d'un épisode — position nulle, tampon nul,
                      // poignée rétractée hors survol — la barre entière
                      // disparaissait alors dans le fond, et l'on croyait le
                      // lecteur dépourvu de barre de progression.
                      color: p.textLow.withValues(alpha: 0.22),
                      borderRadius: BorderRadius.circular(widget.height),
                    ),
                    clipBehavior: Clip.antiAlias,
                    // `Positioned.fill` donne à chaque remplissage une
                    // contrainte serrée : posé librement dans la pile, il
                    // n'aurait aucune hauteur imposée et se réduirait à
                    // rien. `centerLeft` l'ancre au départ de la barre,
                    // l'alignement par défaut étant le centre.
                    child: Stack(
                      children: [
                        // Ce que l'essaim a déjà livré.
                        Positioned.fill(
                          child: FractionallySizedBox(
                            alignment: Alignment.centerLeft,
                            widthFactor: widget.buffered.clamp(0.0, 1.0),
                            child: ColoredBox(
                              // Relevé en même temps que le rail : à 0,32 sur
                              // un rail à 0,22, les deux niveaux ne se
                              // distinguaient plus.
                              color: p.textLow.withValues(alpha: 0.5),
                            ),
                          ),
                        ),
                        Positioned.fill(
                          child: FractionallySizedBox(
                            alignment: Alignment.centerLeft,
                            widthFactor: _fraction,
                            child: DecoratedBox(
                              key: ClayScrubBar.elapsedKey,
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  colors: [p.accent, p.accentGlow],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Positioned(
                    left: constraints.maxWidth * _fraction - _thumbSize / 2,
                    child: AnimatedScale(
                      duration: duration,
                      scale: expanded ? 1 : 0,
                      child: Container(
                        key: ClayScrubBar.thumbKey,
                        width: _thumbSize,
                        height: _thumbSize,
                        decoration: BoxDecoration(
                          color: p.accentGlow,
                          shape: BoxShape.circle,
                          boxShadow: [
                            BoxShadow(
                              color: p.accent.withValues(alpha: 0.7),
                              blurRadius: 14,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

String formatDuration(Duration d) {
  final h = d.inHours;
  final m = d.inMinutes.remainder(60).toString().padLeft(h > 0 ? 2 : 1, '0');
  final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  return h > 0 ? '$h:$m:$s' : '$m:$s';
}
