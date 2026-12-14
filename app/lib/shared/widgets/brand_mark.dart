import 'package:flutter/material.dart';

import '../../core/theme/app_palette.dart';
import '../../core/theme/desktop_icon.dart';

/// Le chat et l'étagère accompagnent le nom de l'application.
class BrandMark extends StatelessWidget {
  const BrandMark({super.key, required this.width, this.preview = false});

  final double width;
  final bool preview;

  @override
  Widget build(BuildContext context) {
    final fixed = preview
        ? null
        : context.dependOnInheritedWidgetOfExactType<IconTint>()?.palette;
    final palette = fixed == null
        ? context.palette
        : AppPalette.fromSeed(fixed.seed, context.palette.brightness);
    return Image.asset(
      'assets/branding/nyanim-mark.png',
      width: width,
      height: width * 2 / 3,
      fit: BoxFit.contain,
      color: palette.isDark ? palette.accentSoft : palette.brand,
      colorBlendMode: BlendMode.srcIn,
      excludeFromSemantics: true,
    );
  }
}
