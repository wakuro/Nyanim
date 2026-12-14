import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:anima/core/theme/app_theme.dart';
import 'package:anima/shared/widgets/media/media_rail.dart';

/// Le sélecteur de saison prend la place du titre, il ne s'y ajoute pas.
///
/// Il vivait auparavant dans une rangée à lui, au-dessus du mot « Épisodes » :
/// deux lignes pour dire une seule chose, alors que « Saison 2 » annonce
/// déjà qu'on regarde des épisodes.
void main() {
  Future<void> monter(WidgetTester tester, {Widget? controle}) {
    return tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: SectionHeader(
            title: 'Épisodes',
            titleControl: controle,
            subtitle: '12 disponibles',
          ),
        ),
      ),
    );
  }

  testWidgets('le contrôle remplace le libellé du titre', (tester) async {
    await monter(tester, controle: const Text('Saison 2'));

    expect(find.text('Saison 2'), findsOneWidget);
    // Le mot « Épisodes » ne doit pas cohabiter avec le sélecteur : c'est
    // exactement la répétition qu'on supprime.
    expect(find.text('Épisodes'), findsNothing);
    // Le sous-titre, lui, garde sa place.
    expect(find.text('12 disponibles'), findsOneWidget);
  });

  testWidgets('sans contrôle, le titre reste affiché', (tester) async {
    // Une œuvre à saison unique n'a rien à sélectionner : elle garde le mot.
    await monter(tester);

    expect(find.text('Épisodes'), findsOneWidget);
    expect(find.text('12 disponibles'), findsOneWidget);
  });
}
