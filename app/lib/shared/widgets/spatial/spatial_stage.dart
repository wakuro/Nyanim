import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';

/// Scène spatiale : suit le pointeur et diffuse sa position normalisée
/// (-1..1 sur chaque axe) aux [ParallaxLayer] qu'elle contient.
///
/// La position transite par un [ValueNotifier] et non par `setState` : sur
/// bureau le pointeur émet des dizaines d'événements par seconde, et
/// reconstruire tout le carrousel à chaque micro-déplacement coûterait les
/// 60 ips que le parallaxe est censé mettre en valeur.
class SpatialStage extends StatefulWidget {
  const SpatialStage({
    super.key,
    required this.child,
    this.enabled = true,
    this.amplitude = 16,
  });

  final Widget child;
  final bool enabled;

  /// Amplitude maximale, en pixels, du plan le plus mobile.
  final double amplitude;

  static _StageScope? _of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_StageScope>();

  @override
  State<SpatialStage> createState() => _SpatialStageState();
}

class _SpatialStageState extends State<SpatialStage> {
  final ValueNotifier<Offset> _pointer = ValueNotifier(Offset.zero);

  @override
  void dispose() {
    _pointer.dispose();
    super.dispose();
  }

  void _update(PointerEvent event, Size size) {
    if (!widget.enabled || size.isEmpty) return;
    _pointer.value = Offset(
      (event.localPosition.dx / size.width - 0.5) * 2,
      (event.localPosition.dy / size.height - 0.5) * 2,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled || MediaQuery.disableAnimationsOf(context)) {
      return widget.child;
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        return MouseRegion(
          onHover: (e) => _update(e, size),
          onExit: (_) => _pointer.value = Offset.zero,
          child: _StageScope(
            pointer: _pointer,
            amplitude: widget.amplitude,
            child: widget.child,
          ),
        );
      },
    );
  }
}

class _StageScope extends InheritedWidget {
  const _StageScope({
    required this.pointer,
    required this.amplitude,
    required super.child,
  });

  final ValueNotifier<Offset> pointer;
  final double amplitude;

  @override
  bool updateShouldNotify(_StageScope old) =>
      old.pointer != pointer || old.amplitude != amplitude;
}

/// Un plan de la scène. Se décale du pointeur proportionnellement à sa
/// profondeur : le décor bouge à peine, les éléments proches suivent.
///
/// Hors d'une [SpatialStage], le widget est un simple passe-plat — aucun
/// écran ne dépend du parallaxe pour être utilisable.
class ParallaxLayer extends StatelessWidget {
  const ParallaxLayer({
    super.key,
    required this.child,
    this.depth = Depth.content,

    /// Inverse le sens : le fond glisse à contresens du pointeur, ce qui
    /// creuse davantage la scène qu'un décalage uniforme.
    this.invert = false,
  });

  final Widget child;
  final Depth depth;
  final bool invert;

  @override
  Widget build(BuildContext context) {
    final scope = SpatialStage._of(context);
    if (scope == null) return child;

    final sign = invert ? -1.0 : 1.0;

    return ValueListenableBuilder<Offset>(
      valueListenable: scope.pointer,
      builder: (context, pointer, child) {
        // Une seule translation, en pixels. Il y en avait deux : un
        // `AnimatedSlide` dont l'offset est une *fraction* de la taille de
        // l'enfant, nourri d'un décalage en pixels divisé par 100. Sur un
        // bandeau de 1400 px, ce « pour cent » valait une trentaine de
        // pixels — quinze fois le déplacement voulu, assez pour que l'image
        // sorte de son cadre.
        final shift = pointer * scope.amplitude * depth.parallax * sign;
        return TweenAnimationBuilder<Offset>(
          tween: Tween(begin: Offset.zero, end: shift),
          duration: Motion.base,
          curve: Motion.standard,
          builder: (context, value, child) =>
              Transform.translate(offset: value, child: child),
          child: child,
        );
      },
      child: child,
    );
  }
}

/// Inclinaison 3D au survol — l'affiche s'oriente vers le pointeur.
///
/// Réglée très bas (6° au maximum) : au-delà, l'effet devient un gadget de
/// démo et rend le texte des vignettes illisible.
class TiltCard extends StatefulWidget {
  const TiltCard({
    super.key,
    required this.child,
    this.maxTilt = 0.055,
    this.scale = 1.035,
    this.enabled = true,
  });

  final Widget child;
  final double maxTilt;
  final double scale;
  final bool enabled;

  @override
  State<TiltCard> createState() => _TiltCardState();
}

double _s(double scale, double t) => 1 + (scale - 1) * t;

class _TiltCardState extends State<TiltCard> {
  /// La position du pointeur passe par un `ValueNotifier`, jamais par
  /// `setState` — même raison que dans [SpatialStage], mais la faute coûtait
  /// ici bien plus cher : un `setState` par événement de survol reconstruit
  /// toute la vignette (image, pastilles, ombres floutées, découpe) à la
  /// cadence du pointeur, pour un effet qui ne touche qu'une matrice de
  /// transformation. Sur un rail d'affiches, promener la souris suffisait à
  /// saturer la machine.
  final ValueNotifier<Offset> _local = ValueNotifier(Offset.zero);
  bool _hovered = false;

  @override
  void dispose() {
    _local.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled || MediaQuery.disableAnimationsOf(context)) {
      return widget.child;
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        return MouseRegion(
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) {
            _local.value = Offset.zero;
            setState(() => _hovered = false);
          },
          onHover: (e) {
            if (size.isEmpty) return;
            _local.value = Offset(
              (e.localPosition.dx / size.width - 0.5) * 2,
              (e.localPosition.dy / size.height - 0.5) * 2,
            );
          },
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: _hovered ? 1 : 0),
            duration: Motion.fast,
            curve: Motion.standard,
            builder: (context, t, child) => ValueListenableBuilder<Offset>(
              valueListenable: _local,
              child: child,
              builder: (context, local, child) {
                final matrix = Matrix4.identity()
                  ..setEntry(3, 2, 0.0012)
                  ..rotateX(-local.dy * widget.maxTilt * t)
                  ..rotateY(local.dx * widget.maxTilt * t)
                  ..scaleByDouble(
                    _s(widget.scale, t),
                    _s(widget.scale, t),
                    1.0,
                    1.0,
                  );
                return Transform(
                  alignment: Alignment.center,
                  transform: matrix,
                  child: child,
                );
              },
            ),
            child: widget.child,
          ),
        );
      },
    );
  }
}
