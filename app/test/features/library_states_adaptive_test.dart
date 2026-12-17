import 'package:anima/core/theme/app_theme.dart';
import 'package:anima/domain/entities/anime.dart';
import 'package:anima/domain/entities/user_anime_state.dart';
import 'package:anima/features/library/library_screen.dart';
import 'package:anima/features/catalog/menus/anime_menu.dart';
import 'package:anima/features/home/home_controller.dart';
import 'package:anima/features/search/browse_index.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

const _card = AnimeCard(
  id: 'a',
  canonicalTitle: 'Alpha',
  kind: 'tv',
  status: 'finished',
);
final _state = UserAnimeState(
  animeId: 'a',
  status: WatchStatus.watching,
  episodesWatched: 3,
  totalWatchTimeSeconds: 0,
  isFavorite: false,
  updatedAt: DateTime(2026),
);

Future<ProviderContainer> _open(
  WidgetTester t, {
  required Stream<List<UserAnimeState>> Function() states,
  Stream<Map<String, AnimeCard>> Function()? cards,
  bool narrow = false,
  Size size = const Size(1440, 1200),
  List<Override> overrides = const [],
}) async {
  t.view.physicalSize = narrow ? const Size(320, 640) : size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final container = ProviderContainer(
    overrides: [
      libraryProvider.overrideWith((ref) => states()),
      continueWatchingProvider.overrideWith((_) => Stream.value([])),
      menuStatesProvider.overrideWith((_) => Stream.value({})),
      browseIndexProvider.overrideWith((_) => Stream.value(const {})),
      libraryCardsProvider.overrideWith(
        (ref) => cards?.call() ?? Stream.value({'a': _card}),
      ),
      libraryMetadataProvider.overrideWith((ref) async {}),
      ...overrides,
    ],
  );
  addTearDown(container.dispose);
  final router = GoRouter(
    initialLocation: '/library',
    routes: [
      GoRoute(
        path: '/library',
        builder: (_, __) => const Scaffold(body: LibraryScreen()),
      ),
      GoRoute(
        path: '/browse',
        builder: (_, __) => const Text('Catalogue ouvert'),
      ),
      GoRoute(
        path: '/catalog/:id',
        builder: (_, state) => Text('Fiche ${state.pathParameters['id']}'),
      ),
    ],
  );
  addTearDown(router.dispose);
  await t.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(
        theme: AppTheme.dark(),
        routerConfig: router,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(narrow ? 2 : 1)),
          child: child!,
        ),
      ),
    ),
  );
  await t.pumpAndSettle();
  return container;
}

void main() {
  testWidgets(
    'Le filtre attend les fiches avant de conclure à une liste vide',
    (t) async {
      await _open(
        t,
        states: () => Stream.value([_state]),
        cards: () => const Stream.empty(),
        overrides: [
          libraryKindProvider.overrideWith((_) => LibraryKind.movies),
        ],
      );
      expect(find.text('Récupération des titres et affiches…'), findsOneWidget);
      expect(find.text('Aucun titre ne correspond'), findsNothing);
      await t.tap(find.text('Tout'));
      await t.pumpAndSettle();
      expect(find.text('Œuvre suivie'), findsOneWidget);
    },
  );

  testWidgets(
    'Un titre en pause reste accessible sans cocher un autre statut',
    (t) async {
      await _open(
        t,
        states: () =>
            Stream.value([_state.copyWith(status: WatchStatus.onHold)]),
        size: const Size(390, 844),
      );
      expect(find.text('Alpha'), findsOneWidget);
      await t.tap(find.text('En pause'));
      await t.pumpAndSettle();
      expect(find.text('En pause'), findsWidgets);
      await t.tap(find.text('En cours'));
      await t.pumpAndSettle();
      expect(find.text('Aucun titre ne correspond'), findsOneWidget);
    },
  );
  testWidgets('La première visite ne présente que la découverte', (t) async {
    await _open(t, states: () => Stream.value([]), narrow: true);
    expect(find.byType(TextField), findsNothing);
    expect(find.text('Films'), findsNothing);
    final explore = find.text('Explorer le catalogue');
    await t.ensureVisible(explore);
    await t.pumpAndSettle();
    await t.tap(explore);
    await t.pumpAndSettle();
    expect(find.text('Catalogue ouvert'), findsOneWidget);
  });

  testWidgets('Films sans aucun film décrit le critère même sans statut', (
    t,
  ) async {
    await _open(t, states: () => Stream.value([_state]));
    await t.tap(find.text('Films'));
    await t.pumpAndSettle();
    expect(find.text('Critères actifs : Films.'), findsOneWidget);
    expect(find.text('0 résultat'), findsNothing);
    expect(find.text('Effacer les filtres'), findsOneWidget);
    expect(find.text('Explorer le catalogue'), findsNothing);
  });

  testWidgets(
    'À 360 px, la recherche précède les onglets et + ouvre le catalogue',
    (t) async {
      await _open(
        t,
        states: () => Stream.value([_state]),
        size: const Size(360, 800),
      );
      await t.tap(find.byTooltip('Rechercher'));
      await t.pumpAndSettle();
      expect(find.text('1 titre'), findsOneWidget);
      expect(
        t.getTopLeft(find.byType(TextField)).dy,
        greaterThan(t.getBottomLeft(find.text('Recherche')).dy),
      );
      expect(
        t.getBottomLeft(find.text('Tout')).dy,
        lessThan(t.getTopLeft(find.text('Tous les statuts')).dy),
      );
      await t.tap(find.byTooltip('Ajouter'));
      await t.pumpAndSettle();
      expect(find.text('Catalogue ouvert'), findsOneWidget);
    },
  );

  testWidgets(
    'Au hasard respecte les résultats ; le retour et l’effacement gardent le tri',
    (t) async {
      final c = await _open(
        t,
        states: () => Stream.value([
          _state,
          UserAnimeState(
            animeId: 'b',
            status: WatchStatus.completed,
            episodesWatched: 1,
            totalWatchTimeSeconds: 0,
            updatedAt: DateTime(2026),
          ),
        ]),
        cards: () => Stream.value({
          'a': _card,
          'b': const AnimeCard(
            id: 'b',
            canonicalTitle: 'Bravo',
            kind: 'movie',
            status: 'finished',
          ),
        }),
      );
      await t.tap(find.text('Récents'));
      await t.pumpAndSettle();
      await t.tap(find.text('Titre'));
      await t.pumpAndSettle();
      await t.tap(find.text('Séries'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), 'Alph');
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('Au hasard'));
      await t.pumpAndSettle();
      expect(find.text('Fiche a'), findsOneWidget);
      t.element(find.text('Fiche a')).pop();
      await t.pumpAndSettle();
      expect(
        t.widget<TextField>(find.byType(TextField)).controller!.text,
        'Alph',
      );
      expect(c.read(libraryKindProvider), LibraryKind.series);
      await t.tap(find.text('Effacer les filtres'));
      await t.pumpAndSettle();
      expect(c.read(librarySortProvider), LibrarySort.title);
      expect(find.text('Bravo'), findsOneWidget);
      expect(find.text('Effacer les filtres'), findsNothing);
    },
  );

  testWidgets(
    'Un geste restaure les titres, le champ et les filtres mais garde le tri',
    (t) async {
      final c = await _open(
        t,
        states: () => Stream.value([_state]),
        overrides: [
          libraryKindProvider.overrideWith((_) => LibraryKind.movies),
          libraryFilterProvider.overrideWith((_) => WatchStatus.planToWatch),
          librarySortProvider.overrideWith((_) => LibrarySort.score),
          librarySearchProvider.overrideWith((_) => 'Lune'),
        ],
      );
      String field() =>
          t.widget<TextField>(find.byType(TextField)).controller!.text;
      expect(field(), 'Lune');
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is Text &&
              [
                'Films',
                'À voir',
                'Lune',
              ].every((s) => w.data?.contains(s) ?? false),
        ),
        findsOneWidget,
      );
      await t.tap(find.text('Effacer les filtres'));
      await t.pumpAndSettle();
      expect(field(), '');
      expect(c.read(libraryKindProvider), LibraryKind.all);
      expect(c.read(libraryFilterProvider), isNull);
      expect(c.read(librarySortProvider), LibrarySort.score);
      expect(find.text('Alpha'), findsOneWidget);
    },
  );

  testWidgets('La lecture locale en erreur se relance en un geste', (t) async {
    var attempts = 0;
    await _open(
      t,
      states: () => ++attempts == 1
          ? Stream.error(StateError('lecture'))
          : Stream.value([_state]),
    );
    expect(find.text('Explorer le catalogue'), findsNothing);
    await t.tap(find.text('Réessayer'));
    await t.pumpAndSettle();
    expect(find.text('Alpha'), findsOneWidget);
  });

  testWidgets('Entrée active le bouton de découverte au clavier', (t) async {
    await _open(t, states: () => Stream.value([]));
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(find.text('Catalogue ouvert'), findsOneWidget);
  });

  testWidgets(
    'Une grande police réserve la hauteur du texte, pas une deuxième affiche',
    (t) async {
      await _open(t, states: () => Stream.value([_state]), narrow: true);
      await t.tap(find.byTooltip('Rechercher'));
      await t.pumpAndSettle();
      await t.drag(find.byType(CustomScrollView), const Offset(0, -580));
      await t.pumpAndSettle();
      final grid = t.renderObject<RenderSliverGrid>(find.byType(SliverGrid));
      final width = grid.firstChild!.size.width;
      expect(grid.firstChild!.size.height, lessThan(width * 1.5 + 200));
    },
  );

  testWidgets(
    'Une panne du cache des fiches conserve la liste et permet de relire les affiches',
    (t) async {
      var attempts = 0;
      await _open(
        t,
        states: () => Stream.value([_state]),
        cards: () => ++attempts == 1
            ? Stream.error(StateError('cache'))
            : Stream.value({'a': _card}),
      );
      expect(find.text('Explorer le catalogue'), findsNothing);
      expect(find.text('Œuvre suivie'), findsOneWidget);
      await t.tap(find.text('Réessayer les titres et affiches'));
      await t.pumpAndSettle();
      expect(find.text('Alpha'), findsOneWidget);
    },
  );

  testWidgets(
    'À 320 et 200 %, les commandes restent accessibles et le tri utilisable',
    (t) async {
      final c = await _open(
        t,
        states: () => Stream.value([_state]),
        narrow: true,
      );
      await t.tap(find.byTooltip('Rechercher'));
      await t.pumpAndSettle();
      final films = find.text('Films');
      await t.ensureVisible(films);
      await t.pumpAndSettle();
      await t.tap(films);
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      final sort = find.text('Récents');
      await t.ensureVisible(sort);
      await t.pumpAndSettle();
      await t.tap(sort);
      await t.pumpAndSettle();
      await t.tap(find.text('Note personnelle'));
      await t.pumpAndSettle();
      expect(c.read(librarySortProvider), LibrarySort.score);
      expect(t.takeException(), isNull);
    },
  );
}
