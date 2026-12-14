import 'package:flutter/material.dart';

import 'app_palette.dart';
import 'clay_tokens.dart';

export 'app_palette.dart';
export 'clay_tokens.dart';

/// Thème de Nyanim.
///
/// La feuille de style ne fait que **traduire** [AppPalette] vers Material :
/// aucune couleur n'y est inventée. Les composants visuels réels (relief,
/// halo, profondeur) vivent dans `shared/widgets/clay` — Material ne sert
/// ici qu'à cadrer le texte, les icônes et les fenêtres modales.
class AppTheme {
  const AppTheme._();

  static ThemeData light({Color seed = AppPalette.kSeed}) =>
      _base(seed, Brightness.light);
  static ThemeData dark({Color seed = AppPalette.kSeed}) =>
      _base(seed, Brightness.dark);

  static ThemeData _base(Color seed, Brightness brightness) {
    final p = AppPalette.fromSeed(seed, brightness);

    final colorScheme = ColorScheme(
      brightness: brightness,
      primary: p.isDark ? p.accentSoft : p.brandDeep,
      onPrimary: p.isDark ? p.onAccent : p.surfaceHigh,
      primaryContainer: p.brand,
      onPrimaryContainer: p.isDark ? p.textHigh : p.surfaceHigh,
      secondary: p.accent,
      onSecondary: p.onAccent,
      secondaryContainer: p.brandDeep,
      onSecondaryContainer: p.isDark ? p.textHigh : p.surfaceHigh,
      tertiary: p.brandBright,
      onTertiary: p.textHigh,
      error: p.danger,
      onError: p.isDark ? p.voidBg : Colors.white,
      surface: p.surface,
      onSurface: p.textHigh,
      surfaceContainerLowest: p.voidBg,
      surfaceContainerLow: p.canvas,
      surfaceContainer: p.surface,
      surfaceContainerHigh: p.surfaceRaised,
      surfaceContainerHighest: p.surfaceHigh,
      onSurfaceVariant: p.textMid,
      outline: p.hairline,
      outlineVariant: p.hairline,
      shadow: p.clayShadow,
      scrim: p.voidBg,
      inverseSurface: p.textHigh,
      onInverseSurface: p.canvas,
      inversePrimary: p.brand,
    );

    final text = _textTheme(p);

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: colorScheme,
      extensions: [p],
      scaffoldBackgroundColor: p.canvas,
      canvasColor: p.canvas,
      fontFamily: 'Inter',
      textTheme: text,
      primaryTextTheme: text,
      splashFactory: NoSplash.splashFactory,
      highlightColor: Colors.transparent,
      hoverColor: p.accent.withValues(alpha: 0.06),
      dividerTheme: DividerThemeData(color: p.hairline, thickness: 1, space: 1),
      iconTheme: IconThemeData(color: p.textMid, size: 20),
      scrollbarTheme: ScrollbarThemeData(
        thickness: const WidgetStatePropertyAll(6),
        radius: const Radius.circular(Radii.pill),
        thumbColor: WidgetStatePropertyAll(p.textLow.withValues(alpha: 0.35)),
        trackColor: const WidgetStatePropertyAll(Colors.transparent),
      ),
      tooltipTheme: TooltipThemeData(
        waitDuration: const Duration(milliseconds: 420),
        padding: const EdgeInsets.symmetric(
          horizontal: Space.sm,
          vertical: Space.xs,
        ),
        decoration: BoxDecoration(
          color: p.surfaceHigh,
          borderRadius: Radii.rSm,
          border: Border.all(color: p.hairline),
          boxShadow: [
            BoxShadow(
              color: p.clayShadow.withValues(alpha: 0.45),
              blurRadius: 24,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        textStyle: text.labelMedium?.copyWith(color: p.textHigh),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: p.surfaceHigh,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(borderRadius: Radii.rLg),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: p.surfaceHigh,
        contentTextStyle: text.bodyMedium?.copyWith(color: p.textHigh),
        behavior: SnackBarBehavior.floating,
        shape: const RoundedRectangleBorder(borderRadius: Radii.rMd),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: colorScheme.primary,
        linearTrackColor: p.surfaceSunken,
        circularTrackColor: p.surfaceSunken,
      ),
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.macOS: FadeUpwardsPageTransitionsBuilder(),
          TargetPlatform.windows: FadeUpwardsPageTransitionsBuilder(),
          TargetPlatform.linux: FadeUpwardsPageTransitionsBuilder(),
        },
      ),
    );
  }

  /// Hiérarchie typographique resserrée : les grands titres perdent de
  /// l'interlettrage (un `displayLarge` par défaut « flotte » sur bureau),
  /// les libellés en gagnent pour rester lisibles en petit corps.
  static TextTheme _textTheme(AppPalette p) {
    return TextTheme(
      displayLarge: TextStyle(
        fontSize: 60,
        height: 1.02,
        fontWeight: FontWeight.w700,
        letterSpacing: -1.6,
        color: p.textHigh,
      ),
      displayMedium: TextStyle(
        fontSize: 44,
        height: 1.06,
        fontWeight: FontWeight.w700,
        letterSpacing: -1.1,
        color: p.textHigh,
      ),
      displaySmall: TextStyle(
        fontSize: 34,
        height: 1.1,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.7,
        color: p.textHigh,
      ),
      headlineMedium: TextStyle(
        fontSize: 26,
        height: 1.15,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.4,
        color: p.textHigh,
      ),
      headlineSmall: TextStyle(
        fontSize: 21,
        height: 1.2,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.25,
        color: p.textHigh,
      ),
      titleMedium: TextStyle(
        fontSize: 16,
        height: 1.3,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.1,
        color: p.textHigh,
      ),
      titleSmall: TextStyle(
        fontSize: 14,
        height: 1.35,
        fontWeight: FontWeight.w600,
        color: p.textHigh,
      ),
      bodyLarge: TextStyle(
        fontSize: 16,
        height: 1.55,
        fontWeight: FontWeight.w400,
        color: p.textMid,
      ),
      bodyMedium: TextStyle(
        fontSize: 14,
        height: 1.55,
        fontWeight: FontWeight.w400,
        color: p.textMid,
      ),
      bodySmall: TextStyle(
        fontSize: 12.5,
        height: 1.45,
        fontWeight: FontWeight.w400,
        color: p.textLow,
      ),
      labelLarge: TextStyle(
        fontSize: 14,
        height: 1.2,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.1,
        color: p.textHigh,
      ),
      labelMedium: TextStyle(
        fontSize: 12.5,
        height: 1.2,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.2,
        color: p.textMid,
      ),
      labelSmall: TextStyle(
        fontSize: 11,
        height: 1.2,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.9,
        color: p.textLow,
      ),
    );
  }
}
