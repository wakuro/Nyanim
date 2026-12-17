/// La bibliothèque est un outil : ses filtres doivent dire vrai.
///
/// Le piège de cet écran est le décompte. Un menu « En cours 12 » qui
/// compte des séries alors qu'on est dans l'onglet Films annonce des œuvres
/// qu'on ne verra jamais — et l'on croit à un bug de filtre là où c'est le
/// chiffre qui ment.
library;

import 'package:anima/core/theme/app_theme.dart';
import 'package:anima/domain/entities/anime.dart';
import 'package:anima/domain/entities/user_anime_state.dart';
import 'package:anima/features/catalog/menus/anime_menu.dart';
import 'package:anima/features/library/library_screen.dart';
import 'package:anima/features/home/home_controller.dart';
import 'package:anima/features/profile/profile_screen.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

AnimeCard _card(String id, String titre, String kind) =>
    AnimeCard(id: id, canonicalTitle: titre, kind: kind, status: 'finished');

UserAnimeState _etat(String id, WatchStatus statut, {bool favori = false}) =>
    UserAnimeState(
      animeId: id,
      status: statut,
      totalWatchTimeSeconds: 0,
      episodesWatched: 3,
      isFavorite: favori,
      updatedAt: DateTime(2026, 9, 4),
    );

/// Deux séries, un film. De quoi distinguer un onglet d'un statut.
final _catalogue = {
  'a': _card('a', 'Alpha', 'tv'),
  'b': _card('b', 'Bravo', 'tv'),
  'c': const AnimeCard(
    id: 'c',
    canonicalTitle: 'Le Château ambulant',
    titleRomaji: 'Hauru no Ugoku Shiro',
    titleFr: 'Charlie',
    kind: 'movie',
    status: 'finished',
  ),
};

final _etats = [
  _etat('a', WatchStatus.watching),
  _etat('b', WatchStatus.completed, favori: true),
  _etat('c', WatchStatus.watching),
];

Future<void> _poser(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1366, 1000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        libraryProvider.overrideWith((ref) => Stream.value(_etats)),
        menuStatesProvider.overrideWith((_) => Stream.value({})),
        libraryCardsProvider.overrideWith((ref) => Stream.value(_catalogue)),
        libraryMetadataProvider.overrideWith((_) async {}),
      ],
      child: MaterialApp(
        theme: AppTheme.dark(),
        home: const Scaffold(body: LibraryScreen()),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  for (final (shortcut, titles) in [
    ('FAVORIS', ['Bravo']),
    ('FILMS', ['Charlie']),
    ('SÉRIES', ['Alpha', 'Bravo']),
    ('À VOIR', <String>[]),
  ]) {
    testWidgets(
      'Le raccourci $shortcut du profil remplace les anciens critères',
      (t) async {
        t.view.physicalSize = const Size(1140, 980);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        final router = GoRouter(
          routes: [
            GoRoute(
              path: '/',
              builder: (_, _) => const Scaffold(body: ProfileScreen()),
            ),
            GoRoute(
              path: '/library',
              builder: (_, _) => const Scaffold(body: LibraryScreen()),
            ),
          ],
        );
        addTearDown(router.dispose);
        await t.pumpWidget(
          ProviderScope(
            overrides: [
              libraryProvider.overrideWith((_) => Stream.value(_etats)),
              menuStatesProvider.overrideWith((_) => Stream.value({})),
              libraryCardsProvider.overrideWith(
                (_) => Stream.value(_catalogue),
              ),
              librarySearchProvider.overrideWith((_) => 'Charlie'),
              libraryFilterProvider.overrideWith((_) => WatchStatus.dropped),
              libraryMetadataProvider.overrideWith((_) async {}),
              currentUserProvider.overrideWith(
                (_) async => {'display_name': 'Lou'},
              ),
              continueWatchingProvider.overrideWith((_) => Stream.value([])),
            ],
            child: MaterialApp.router(
              theme: AppTheme.light(),
              routerConfig: router,
            ),
          ),
        );
        await t.pumpAndSettle();
        await t.ensureVisible(find.text(shortcut));
        await t.tap(find.text(shortcut));
        await t.pumpAndSettle();
        for (final title in ['Alpha', 'Bravo', 'Charlie']) {
          expect(
            find.text(title),
            titles.contains(title) ? findsOneWidget : findsNothing,
          );
        }
        expect(
          t.widget<TextField>(find.byType(TextField)).controller!.text,
          isEmpty,
        );
        expect(
          find.text(switch (titles.length) {
            0 => 'Critères actifs : À voir.',
            1 => '1 résultat',
            _ => '${titles.length} résultats',
          }),
          findsOneWidget,
        );
        expect(find.text('3 titres'), findsOneWidget);
      },
    );
  }
  testWidgets('les trois œuvres sont là, séries et film distingués', (
    tester,
  ) async {
    await _poser(tester);

    expect(find.text('Alpha'), findsOneWidget);
    expect(find.text('Charlie'), findsOneWidget);
    expect(find.text('Ma bibliothèque'), findsOneWidget);
    expect(find.text('3 titres'), findsOneWidget);
    expect(find.text('Dans ma bibliothèque'), findsOneWidget);
    expect(find.text('Effacer les filtres'), findsNothing);
    expect(
      tester.getCenter(find.text('Ajouter')).dy,
      closeTo(tester.getCenter(find.text('Ma bibliothèque')).dy, 4),
    );
    expect(
      tester.getCenter(find.text('Tout')).dy,
      closeTo(tester.getCenter(find.text('Tous les statuts')).dy, 4),
    );
  });

  testWidgets('l\'onglet Films ne garde que les films', (tester) async {
    await _poser(tester);

    await tester.tap(find.text('Films'));
    await tester.pumpAndSettle();

    expect(find.text('Charlie'), findsOneWidget);
    expect(find.text('Alpha'), findsNothing);
    expect(find.text('1 résultat'), findsOneWidget);
    await tester.tap(find.text('Tout'));
    await tester.pumpAndSettle();
    expect(find.text('Alpha'), findsOneWidget);
    expect(find.text('Effacer les filtres'), findsNothing);
  });

  testWidgets('les décomptes de statut suivent l\'onglet ouvert', (
    tester,
  ) async {
    await _poser(tester);

    void expectCount(String status, int count) {
      final item = find.ancestor(
        of: find.text(status),
        matching: find.bySubtype<PopupMenuItem>(),
      );
      expect(
        find.descendant(of: item, matching: find.text('$count')),
        findsOneWidget,
      );
    }

    await tester.tap(find.text('Tous les statuts'));
    await tester.pumpAndSettle();
    expectCount('En cours', 2);
    expectCount('Terminé', 1);
    await tester.tap(find.text('Tous les statuts').last);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Films'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Tous les statuts'));
    await tester.pumpAndSettle();
    expectCount('En cours', 1);
    expectCount('Terminé', 0);
  });

  testWidgets('le menu filtre par statut puis revient à tous les statuts', (
    tester,
  ) async {
    await _poser(tester);

    await tester.tap(find.text('Tous les statuts'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.bySubtype<PopupMenuItem>(),
        matching: find.text('Terminé'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Bravo'), findsOneWidget);
    expect(find.text('Alpha'), findsNothing);

    expect(find.text('1 résultat'), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byTooltip('Filtrer par statut'),
        matching: find.text('Terminé'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tous les statuts'));
    await tester.pumpAndSettle();
    expect(find.text('Alpha'), findsOneWidget);
    expect(find.text('Effacer les filtres'), findsNothing);
  });

  testWidgets('la recherche porte sur le titre affiché', (tester) async {
    await _poser(tester);

    await tester.enterText(find.byType(TextField), 'brav');
    await tester.pumpAndSettle();

    expect(find.text('Bravo'), findsOneWidget);
    expect(find.text('Alpha'), findsNothing);
    expect(find.text('1 résultat'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Effacer les filtres')).dy,
      lessThan(tester.getTopLeft(find.text('Bravo')).dy),
    );
  });

  testWidgets(
    'les variantes du titre respectent les filtres même après effacement',
    (tester) async {
      await _poser(tester);
      for (final query in [
        'chateau-ambulant',
        'hauru',
        'shrio',
        'CHÂTEAU',
        'cha\u0302teau',
      ]) {
        await tester.enterText(find.byType(TextField), query);
        await tester.pumpAndSettle();
        expect(find.text('Charlie'), findsOneWidget, reason: query);
        expect(find.text('Alpha'), findsNothing);
      }
      await tester.tap(find.text('Films'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Effacer la recherche'));
      await tester.pumpAndSettle();
      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.controller!.text, isEmpty);
      expect(field.focusNode!.hasFocus, isTrue);
      expect(find.text('1 résultat'), findsOneWidget);
    },
  );

  testWidgets('ne présente pas une bibliothèque vide avant la lecture locale', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          libraryProvider.overrideWith((ref) => const Stream.empty()),
          currentUserProvider.overrideWith((ref) async => {}),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const Scaffold(body: LibraryScreen()),
        ),
      ),
    );

    expect(
      find.bySemanticsLabel('Chargement de la bibliothèque'),
      findsOneWidget,
    );
    expect(find.text('Chargement de la bibliothèque'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });
}
