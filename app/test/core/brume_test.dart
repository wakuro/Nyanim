import 'package:anima/core/theme/app_theme.dart';
import 'package:anima/core/theme/appearance_controller.dart';
import 'package:anima/shared/widgets/clay/clay_button.dart';
import 'package:anima/shared/widgets/clay/clay_field.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// Couleurs de fond du thème clair avant Brume.
const _anciensFonds = {
  ColorPalette.plum: Color(0xFFF1EAEF),
  ColorPalette.ocean: Color(0xFFE7EFF4),
  ColorPalette.sage: Color(0xFFEAF0EC),
  ColorPalette.amber: Color(0xFFF6EDE4),
  ColorPalette.iris: Color(0xFFEBE8F2),
  ColorPalette.coral: Color(0xFFF3E7E8),
  ColorPalette.lagoon: Color(0xFFE6F4F3),
  ColorPalette.slate: Color(0xFFEBECEF),
};

void _verifierContraste(Color fond, Color texte) {
  expect(
    (fond.computeLuminance() + .05) / (texte.computeLuminance() + .05),
    greaterThanOrEqualTo(4.5),
    reason: 'Contraste de $texte sur $fond',
  );
}

List<Color> _degrade(WidgetTester t, Type composant) {
  final boites = t.widgetList<DecoratedBox>(
    find.descendant(
      of: find.byType(composant),
      matching: find.byType(DecoratedBox),
    ),
  );
  return boites
      .map((b) => b.decoration)
      .whereType<BoxDecoration>()
      .map((d) => d.gradient)
      .whereType<LinearGradient>()
      .single
      .colors;
}

void main() {
  for (final palette in ColorPalette.values) {
    testWidgets('Brume ${palette.label} : erreurs et actions destructives', (
      t,
    ) async {
      final theme = AppTheme.light(seed: palette.seed);
      final p = theme.extension<AppPalette>()!;
      await t.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Scaffold(
            backgroundColor: p.surfaceHigh,
            body: Center(
              child: ClayButton(
                label: 'Restaurer',
                variant: ClayVariant.danger,
                onPressed: () {},
              ),
            ),
          ),
        ),
      );
      for (final fond in [p.canvas, p.surface, p.surfaceRaised]) {
        _verifierContraste(fond, theme.colorScheme.error);
      }
      void verifierBouton() {
        final texte = t.widget<Text>(find.text('Restaurer')).style!.color!;
        for (final fond in _degrade(t, ClayButton)) {
          _verifierContraste(Color.alphaBlend(fond, p.surfaceHigh), texte);
        }
      }

      verifierBouton();
      final souris = await t.createGesture(kind: PointerDeviceKind.mouse);
      await souris.addPointer();
      addTearDown(souris.removePointer);
      await souris.moveTo(t.getCenter(find.text('Restaurer')));
      await t.pumpAndSettle();
      verifierBouton();
    });
    test(
      'Brume ${palette.label} : luminance du fond et ordre des surfaces',
      () {
        final p = AppPalette.fromSeed(palette.seed, Brightness.light);
        final avant = _anciensFonds[palette]!.computeLuminance();
        expect(
          1 - p.canvas.computeLuminance() / avant,
          inInclusiveRange(.25, .31),
        );

        final surfaces = [
          p.voidBg,
          p.surfaceSunken,
          p.canvas,
          p.surface,
          p.surfaceRaised,
          p.surfaceHigh,
        ];
        for (var i = 1; i < surfaces.length; i++) {
          expect(
            surfaces[i].computeLuminance(),
            greaterThan(surfaces[i - 1].computeLuminance()),
          );
        }
      },
    );

    testWidgets(
      'Brume ${palette.label} : contraste de la page, du champ et du bouton primaire',
      (t) async {
        final theme = AppTheme.light(seed: palette.seed);
        final p = theme.extension<AppPalette>()!;
        await t.pumpWidget(
          MaterialApp(
            theme: theme,
            home: Scaffold(
              body: Column(
                children: [
                  const ClayTextField(hintText: 'Rechercher'),
                  ClayButton(
                    label: 'Explorer',
                    variant: ClayVariant.primary,
                    onPressed: () {},
                  ),
                ],
              ),
            ),
          ),
        );

        final champ = _degrade(t, ClayTextField);
        for (final fond in [theme.scaffoldBackgroundColor, ...champ]) {
          for (final texte in [p.textHigh, p.textMid, p.textLow]) {
            _verifierContraste(fond, texte);
          }
        }
        final libelle = t.widget<Text>(find.text('Explorer'));
        final bouton = _degrade(t, ClayButton);
        for (final fond in bouton) {
          _verifierContraste(fond, libelle.style!.color!);
        }

        // Tolérance d'arrondi lors du passage en RVB sur 8 bits.
        double lumiere(Color c) => HSLColor.fromColor(c).lightness;
        expect(
          lumiere(bouton.first) - lumiere(p.accentSoft),
          closeTo(.013, .002),
        );
        expect(lumiere(champ.last) - lumiere(champ.first), closeTo(.022, .002));
      },
    );
  }
}
