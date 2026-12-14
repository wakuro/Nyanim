import 'package:anima/core/theme/app_theme.dart';
import 'package:anima/shared/widgets/nyanim_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Une commande ne fait annoncer son nom qu’une fois', (tester) async {
    await tester.pumpWidget(MaterialApp(theme: AppTheme.dark(),home: Scaffold(body:NyanimState(title:'Chargement interrompu', message:'La fiche est indisponible.', action:'Réessayer', onAction:(){}))));
    expect(tester.getSemantics(find.text('Réessayer')),isSemantics(label:'Réessayer',isButton:true,hasTapAction:true));
  });
  testWidgets(
    'Une action longue reste lisible et activable au clavier à 200 %',
    (tester) async {
      var pressed = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: MediaQuery(
              data: const MediaQueryData(
                textScaler: TextScaler.linear(2),
                disableAnimations: true,
              ),
              child: Center(
                child: SizedBox(
                  width: 256,
                  child: NyanimState(
                    title: 'Ma liste',
                    message: 'Aucun titre.',
                    mascot: true,
                    action: 'Explorer le catalogue',
                    onAction: () => pressed++,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      final paragraph = tester.renderObject<RenderParagraph>(
        find.text('Explorer le catalogue'),
      );
      expect(paragraph.didExceedMaxLines, isFalse);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(pressed, 1);
    },
  );
}
