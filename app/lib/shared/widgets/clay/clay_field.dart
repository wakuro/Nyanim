import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import 'clay_surface.dart';

/// Champ de saisie creusé dans la page.
///
/// Le creux n'est pas décoratif : c'est le seul signal qui distingue « on
/// écrit ici » de « on clique ici » dans une interface où tout est en pâte.
class ClayTextField extends StatefulWidget {
  const ClayTextField({
    super.key,
    this.controller,
    this.hintText,
    this.label,
    this.icon,
    this.obscureText = false,
    this.onSubmitted,
    this.onChanged,
    this.autofocus = false,
    this.focusNode,
    this.errorText,
    this.keyboardType,
    this.autofillHints,
    this.textInputAction,
    this.autocorrect = true,
    this.enableSuggestions = true,
    this.trailing,
    this.maxLines = 1,
  });

  final TextEditingController? controller;
  final String? hintText;
  final String? label;
  final IconData? icon;
  final bool obscureText;
  final ValueChanged<String>? onSubmitted;
  final ValueChanged<String>? onChanged;
  final bool autofocus;
  final FocusNode? focusNode;
  final String? errorText;
  final TextInputType? keyboardType;
  final Iterable<String>? autofillHints;
  final TextInputAction? textInputAction;
  final bool autocorrect;
  final bool enableSuggestions;
  final Widget? trailing;

  /// Nombre de lignes du champ. Au-delà d'une, l'icône et le complément de
  /// droite se calent en haut : les centrer sur un champ de huit lignes les
  /// poserait au milieu du texte.
  final int maxLines;

  @override
  State<ClayTextField> createState() => _ClayTextFieldState();
}

class _ClayTextFieldState extends State<ClayTextField> {
  late final FocusNode _node = widget.focusNode ?? FocusNode();
  bool _focused = false;

  @override
  void initState() {
    super.initState();
    _node.addListener(_onFocus);
  }

  void _onFocus() {
    if (mounted) setState(() => _focused = _node.hasFocus);
  }

  @override
  void dispose() {
    _node.removeListener(_onFocus);
    if (widget.focusNode == null) _node.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final theme = Theme.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.label != null) ...[
          Padding(
            padding: const EdgeInsets.only(left: Space.xs, bottom: Space.xs),
            child: Text(
              widget.label!.toUpperCase(),
              style: theme.textTheme.labelSmall,
            ),
          ),
        ],
        AnimatedContainer(
          duration: Motion.duration(context, Motion.fast),
          curve: Motion.standard,
          decoration: BoxDecoration(
            borderRadius: Radii.rMd,
            boxShadow: _focused
                ? [
                    BoxShadow(
                      color: p.accent.withValues(alpha: 0.28),
                      blurRadius: 22,
                      spreadRadius: -4,
                    ),
                  ]
                : const [],
          ),
          child: ClaySurface(
            relief: ClayRelief.inset,
            depth: Depth.content,
            color: p.surfaceSunken,
            borderRadius: Radii.rMd,
            border: Border.all(
              color: widget.errorText != null
                  ? p.danger.withValues(alpha: 0.65)
                  : (_focused ? p.accent.withValues(alpha: 0.55) : p.hairline),
            ),
            padding: const EdgeInsets.symmetric(
              horizontal: Space.md,
              vertical: Space.sm,
            ),
            child: Row(
              crossAxisAlignment: widget.maxLines > 1
                  ? CrossAxisAlignment.start
                  : CrossAxisAlignment.center,
              children: [
                if (widget.icon != null) ...[
                  Icon(
                    widget.icon,
                    size: 18,
                    color: _focused ? theme.colorScheme.primary : p.textLow,
                  ),
                  const SizedBox(width: Space.sm),
                ],
                Expanded(
                  child: TextField(
                    controller: widget.controller,
                    focusNode: _node,
                    autofocus: widget.autofocus,
                    obscureText: widget.obscureText,
                    maxLines: widget.maxLines,
                    keyboardType: widget.keyboardType,
                    autofillHints: widget.autofillHints,
                    textInputAction: widget.textInputAction,
                    autocorrect: widget.autocorrect,
                    enableSuggestions: widget.enableSuggestions,
                    onSubmitted: widget.onSubmitted,
                    onChanged: widget.onChanged,
                    cursorColor: theme.colorScheme.primary,
                    cursorWidth: 2,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: p.textHigh,
                    ),
                    decoration: InputDecoration(
                      isDense: true,
                      border: InputBorder.none,
                      contentPadding: EdgeInsets.zero,
                      hintText: widget.hintText,
                      hintStyle: theme.textTheme.bodyMedium?.copyWith(
                        color: p.textLow,
                      ),
                    ),
                  ),
                ),
                if (widget.trailing != null) widget.trailing!,
              ],
            ),
          ),
        ),
        if (widget.errorText != null)
          Padding(
            padding: const EdgeInsets.only(left: Space.xs, top: Space.xs),
            child: Text(
              widget.errorText!,
              style: theme.textTheme.bodySmall?.copyWith(color: p.danger),
            ),
          ),
      ],
    );
  }
}
