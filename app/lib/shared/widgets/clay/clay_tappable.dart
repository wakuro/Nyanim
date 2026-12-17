import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';

/// Enveloppe d'interaction commune à tous les contrôles clay.
///
/// Centralise trois choses que chaque bouton refait mal sinon : le curseur
/// bureau, l'état de survol, et surtout **l'enfoncement** — un bouton en
/// pâte qui ne s'écrase pas au clic n'a aucune matière.
class ClayTappable extends StatefulWidget {
  const ClayTappable({
    super.key,
    required this.builder,
    this.onTap,
    this.onSecondaryTap,
    this.enabled = true,
    this.pressScale = 0.975,
    this.hoverLift = 2.0,
    this.focusNode,
    this.semanticLabel,
    this.cursor = SystemMouseCursors.click,
  });

  final Widget Function(BuildContext context, bool hovered, bool pressed)
  builder;
  final VoidCallback? onTap;
  final VoidCallback? onSecondaryTap;
  final bool enabled;

  /// Écrasement au clic. Très léger : au-delà de 4 % le bouton « saute ».
  final double pressScale;

  /// Remontée au survol, en pixels. C'est le signal de profondeur principal
  /// sur bureau, là où le mobile n'a que la couleur.
  final double hoverLift;
  final FocusNode? focusNode;
  final String? semanticLabel;
  final MouseCursor cursor;

  @override
  State<ClayTappable> createState() => _ClayTappableState();
}

class _ClayTappableState extends State<ClayTappable> {
  bool _hovered = false;
  bool _pressed = false;
  bool _focused = false;

  void _set(void Function() fn) {
    if (!mounted) return;
    setState(fn);
  }

  @override
  Widget build(BuildContext context) {
    final active = widget.enabled && widget.onTap != null;
    final reduceMotion = Motion.reduced(context);
    final p = context.palette;
    Widget content = widget.builder(context, _hovered, _pressed);
    if (_focused) {
      content = DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: Radii.rMd,
          boxShadow: [
            BoxShadow(color: p.accent.withValues(alpha: 0.55), spreadRadius: 2),
          ],
        ),
        child: content,
      );
    }
    // Une translation en pixels, indépendante de la hauteur de la carte.
    // Les tuiles sans élévation n'ont pas besoin d'un deuxième contrôleur.
    if (widget.hoverLift != 0) {
      content = TweenAnimationBuilder<double>(
        tween: Tween(
          end: reduceMotion || _pressed || !_hovered ? 0 : -widget.hoverLift,
        ),
        duration: reduceMotion ? Duration.zero : Motion.fast,
        curve: Motion.standard,
        builder: (_, dy, child) =>
            Transform.translate(offset: Offset(0, dy), child: child),
        child: content,
      );
    }

    return Semantics(
      button: true,
      enabled: active,
      label: widget.semanticLabel,
      child: FocusableActionDetector(
        enabled: active,
        focusNode: widget.focusNode,
        mouseCursor: active ? widget.cursor : SystemMouseCursors.basic,
        onShowHoverHighlight: (v) => _set(() => _hovered = v),
        onShowFocusHighlight: (v) => _set(() => _focused = v),
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              widget.onTap?.call();
              return null;
            },
          ),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: active ? widget.onTap : null,
          onSecondaryTap: widget.onSecondaryTap,
          onTapDown: active ? (_) => _set(() => _pressed = true) : null,
          onTapUp: active ? (_) => _set(() => _pressed = false) : null,
          onTapCancel: active ? () => _set(() => _pressed = false) : null,
          child: AnimatedScale(
            scale: _pressed && !reduceMotion ? widget.pressScale : 1.0,
            duration: reduceMotion
                ? Duration.zero
                : _pressed
                ? Motion.instant
                : Motion.fast,
            curve: _pressed ? Motion.press : Motion.standard,
            child: content,
          ),
        ),
      ),
    );
  }
}
