import 'package:anima/core/theme/app_theme.dart';
import 'package:anima/shared/widgets/clay/clay_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Les deux ombres restent près du bouton, même au premier plan', (
    t,
  ) async {
    for (final theme in [AppTheme.light(), AppTheme.dark()]) {
      await t.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Scaffold(
            body: Column(
              children: [
                ClayButton(
                  label: 'Explorer',
                  variant: ClayVariant.primary,
                  onPressed: () {},
                ),
                ClayIconButton(icon: Icons.add, onPressed: () {}),
              ],
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      for (final type in [ClayButton, ClayIconButton]) {
        final surfaces = t.widgetList<DecoratedBox>(
          find.descendant(
            of: find.byType(type),
            matching: find.byType(DecoratedBox),
          ),
        );
        final shadows = surfaces
            .map((s) => s.decoration)
            .whereType<BoxDecoration>()
            .expand((d) => d.boxShadow ?? const <BoxShadow>[]);
        expect(shadows, hasLength(2));
        for (final shadow in shadows) {
          expect(shadow.offset.dx, inInclusiveRange(-1, 2));
          expect(shadow.offset.dy, inInclusiveRange(-2, 3));
          expect(shadow.blurRadius, greaterThan(0));
        }
      }
    }
  });
}
