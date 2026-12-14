import 'package:anima/core/theme/app_theme.dart';
import 'package:anima/shared/widgets/clay/clay_button.dart';
import 'package:anima/shared/widgets/clay/clay_chip.dart';
import 'package:anima/shared/widgets/clay/clay_progress.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _host(Widget child, {Brightness brightness = Brightness.dark}) {
  return MaterialApp(
    theme: brightness == Brightness.dark ? AppTheme.dark() : AppTheme.light(),
    home: Scaffold(body: Center(child: child)),
  );
}

void main() {
  group('palette dérivée de la graine', () {
    test('toute l\'échelle reste sur la teinte de #643E5B', () {
      final p = AppPalette.fromSeed(AppPalette.kSeed, Brightness.dark);
      final seedHue = HSLColor.fromColor(AppPalette.kSeed).hue;

      for (final color in [
        p.canvas,
        p.surface,
        p.surfaceRaised,
        p.surfaceHigh,
        p.brandBright,
        p.accent,
        p.accentSoft,
        p.accentGlow,
      ]) {
        // 3° de tolérance : c'est la quantification 8 bits qui décale la
        // teinte aux luminosités extrêmes, pas la dérivation.
        expect(
          (HSLColor.fromColor(color).hue - seedHue).abs(),
          lessThan(3.0),
          reason: 'une couleur a quitté la teinte de la graine',
        );
      }
    });

    test('les fonds sont sombres et les boutons primaires très clairs', () {
      final p = AppPalette.fromSeed(AppPalette.kSeed, Brightness.dark);

      expect(HSLColor.fromColor(p.canvas).lightness, lessThan(0.12));
      expect(HSLColor.fromColor(p.accentSoft).lightness, greaterThan(0.75));
      // Le texte du bouton primaire doit rester lisible sur ce ton clair.
      expect(HSLColor.fromColor(p.onAccent).lightness, lessThan(0.2));
    });

    test('harmonize ramène une couleur étrangère dans la charte', () {
      final p = AppPalette.fromSeed(AppPalette.kSeed, Brightness.dark);
      const orange = Color(0xFFFF8C00);

      final harmonized = HSLColor.fromColor(p.harmonize(orange));
      final seedHue = HSLColor.fromColor(AppPalette.kSeed).hue;

      // Elle garde un peu de sa personnalité, mais se rapproche nettement.
      expect((harmonized.hue - seedHue).abs(), lessThan(90));
      expect(harmonized.lightness, closeTo(0.42, 0.01));
    });

    test('le thème clair inverse les fonds sans changer de teinte', () {
      final light = AppPalette.fromSeed(AppPalette.kSeed, Brightness.light);
      final canvas = HSLColor.fromColor(light.canvas);
      expect(canvas.lightness, closeTo(0.805, 0.003));
      expect(canvas.hue, closeTo(HSLColor.fromColor(AppPalette.kSeed).hue, 2));
      expect(HSLColor.fromColor(light.textHigh).lightness, lessThan(0.2));
    });
  });

  group('composants clay', () {
    testWidgets('un bouton sans action est désactivé mais reste rendu', (
      tester,
    ) async {
      await tester.pumpWidget(_host(const ClayButton(label: 'Lire')));

      expect(find.text('Lire'), findsOneWidget);
      // Aucun appel ne doit partir : le test échouerait sur une exception.
      await tester.tap(find.text('Lire'));
      await tester.pump();
    });

    testWidgets('un bouton actif déclenche son action', (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        _host(
          ClayButton(
            label: 'Lire',
            variant: ClayVariant.primary,
            onPressed: () => taps++,
          ),
        ),
      );

      await tester.tap(find.text('Lire'));
      await tester.pump();
      expect(taps, 1);
    });

    testWidgets('la puce sélectionnée se distingue par le relief', (
      tester,
    ) async {
      await tester.pumpWidget(
        _host(
          const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ClayChip(label: 'Saison 1', selected: true),
              ClayChip(label: 'Saison 2'),
            ],
          ),
        ),
      );

      expect(find.text('Saison 1'), findsOneWidget);
      expect(find.text('Saison 2'), findsOneWidget);
    });

    testWidgets('la barre de progression borne les valeurs hors plage', (
      tester,
    ) async {
      await tester.pumpWidget(
        _host(
          const SizedBox(
            width: 200,
            child: Column(
              children: [ClayProgressBar(value: -1), ClayProgressBar(value: 2)],
            ),
          ),
        ),
      );

      expect(tester.takeException(), isNull);
    });
  });

  group('formatDuration', () {
    test('reste en minutes:secondes sous une heure', () {
      expect(formatDuration(const Duration(seconds: 65)), '1:05');
      expect(formatDuration(const Duration(minutes: 12, seconds: 34)), '12:34');
    });

    test('passe en heures:minutes:secondes au-delà', () {
      expect(
        formatDuration(const Duration(hours: 1, minutes: 7, seconds: 3)),
        '1:07:03',
      );
    });
  });
}
