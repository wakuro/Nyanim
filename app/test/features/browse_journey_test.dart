import 'dart:async';

import 'package:anima/core/di/providers.dart';
import 'package:anima/core/result.dart';
import 'package:anima/core/theme/app_theme.dart';
import 'package:anima/data/sources/local_catalog.dart';
import 'package:anima/domain/entities/anime.dart';
import 'package:anima/domain/repositories/catalog_repository.dart';
import 'package:anima/features/browse/browse_screen.dart';
import 'package:anima/features/catalog/catalog_controller.dart';
import 'package:anima/features/catalog/menus/anime_menu.dart';
import 'package:anima/features/home/home_controller.dart';
import 'package:anima/shared/widgets/clay/clay_progress.dart';
import 'package:anima/shared/widgets/media/poster_card.dart';
import 'package:anima/shared/widgets/media/smart_image.dart';
import 'package:anima/shared/widgets/nyanim_state.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';

class _Catalog extends Mock implements CatalogRepository {}

class _Viewing extends Mock implements Viewing {}

Stream<Map<String, AnimeCard>> _illustrated() => Stream.value({
  'a': const AnimeCard(
    id: 'a',
    canonicalTitle: 'Voyage',
    kind: 'tv',
    status: 'finished',
    genres: ['Adventure'],
    bannerImageUrl: 'demo://voyage',
    averageScore: 9,
  ),
  'b': _second,
  'c': const AnimeCard(
    id: 'c',
    canonicalTitle: 'Pluie',
    kind: 'film',
    status: 'finished',
    genres: ['Aventure', 'Action'],
    coverImageUrl: 'demo://pluie',
  ),
  'd': const AnimeCard(
    id: 'd',
    canonicalTitle: 'Vent',
    kind: 'tv',
    status: 'finished',
    genres: ['Action'],
    coverImageUrl: 'demo://vent',
  ),
});

const _genre = 'Action & aventure';
const _first = AnimeCard(
  id: 'a',
  canonicalTitle: 'Le voyage au-delà des nuages et des montagnes',
  kind: 'tv',
  status: 'finished',
  genres: [_genre],
  averageScore: 9,
);
const _second = AnimeCard(
  id: 'b',
  canonicalTitle: 'Lune',
  kind: 'movie',
  status: 'finished',
);

Future<GoRouter> _open(
  WidgetTester t, {
  String location = '/browse',
  Stream<Map<String, AnimeCard>> Function()? index,
  Future<void> Function()? refresh,
  bool narrow = false,
  Size? size,
  CatalogRepository? catalog,
  Map<String, Viewing> progress = const {},
}) async {
  t.view.physicalSize =
      size ?? (narrow ? const Size(320, 640) : const Size(1280, 960));
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final router = GoRouter(
    initialLocation: location,
    routes: [
      GoRoute(
        path: '/browse',
        builder: (_, state) => Scaffold(
          body: BrowseScreen(
            filter: state.uri.queryParameters['f'],
            genre: state.uri.queryParameters['g'],
          ),
        ),
      ),
      GoRoute(
        path: '/catalog/:id',
        builder: (_, state) => Text('Fiche ${state.pathParameters['id']}'),
      ),
    ],
  );
  addTearDown(router.dispose);
  await t.pumpWidget(
    ProviderScope(
      overrides: [
        if (catalog != null)
          catalogRepositoryProvider.overrideWithValue(catalog),
        menuStatesProvider.overrideWith((_) => Stream.value({})),
        viewingProvider.overrideWith((_) => Stream.value(progress)),
        browseIndexProvider.overrideWith(
          (_) => index?.call() ?? Stream.value({'a': _first, 'b': _second}),
        ),
        homeRefreshProvider.overrideWith(
          (_) => refresh?.call() ?? Future.value(),
        ),
        animeStateProvider.overrideWith((_, id) => Stream.value(null)),
        continueWatchingProvider.overrideWith((_) => Stream.value([])),
      ],
      child: MaterialApp.router(
        theme: narrow ? AppTheme.light() : AppTheme.dark(),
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
  return router;
}

void main() {
  testWidgets('la rangée conserve la progression et le menu par appui long', (
    t,
  ) async {
    final viewing = _Viewing();
    when(() => viewing.fraction(_second)).thenReturn(.45);
    await _open(
      t,
      size: const Size(390, 844),
      index: _illustrated,
      progress: {'b': viewing},
    );
    expect(t.widget<ClayProgressBar>(find.byType(ClayProgressBar)).value, .45);
    await t.longPress(find.text('Lune'));
    await t.pumpAndSettle();
    await t.tap(find.text('Ouvrir la fiche'));
    await t.pumpAndSettle();
    expect(find.text('Fiche b'), findsOneWidget);
  });

  testWidgets(
    'Explorer : Voir tout, formats et genres filtrent la grille du profil',
    (t) async {
      final router = await _open(
        t,
        size: const Size(390, 844),
        index: _illustrated,
      );
      expect(t.getTopLeft(find.text('Explorer')).dy, lessThan(24));
      expect(find.text('Films d’animation'), findsOneWidget);
      expect(find.text('Action'), findsOneWidget);
      expect(find.byType(PosterCard), findsNothing);
      await t.tap(find.text('Voir tout').first);
      await t.pumpAndSettle();
      expect(find.byType(PosterCard), findsNWidgets(2));
      expect(find.text('Lune'), findsOneWidget);
      await t.tap(find.text('Genres'));
      await t.pumpAndSettle();
      await t.tap(find.text('Aventure'));
      await t.pumpAndSettle();
      expect(router.state.uri.queryParameters['g'], 'Aventure');
      expect(find.byType(PosterCard), findsOneWidget);
      expect(find.text('Pluie'), findsOneWidget);
      await t.tap(find.text('Tout'));
      await t.pumpAndSettle();
      await t.tap(find.text('Aventure'));
      await t.pumpAndSettle();
      expect(find.byType(PosterCard), findsNWidgets(2));
      await t.tap(find.text('Voyage'));
      await t.pumpAndSettle();
      expect(find.text('Fiche a'), findsOneWidget);
    },
  );

  testWidgets('en paysage la recherche ouvre une fiche depuis l’index', (
    t,
  ) async {
    final catalog = _Catalog();
    when(() => catalog.search('Lune'))
        .thenAnswer((_) async => const Result.ok([]));
    when(() => catalog.searchEverywhere('Lune'))
        .thenAnswer((_) async => const Result.ok([]));
    await _open(
      t,
      size: const Size(844, 390),
      catalog: catalog,
      index: _illustrated,
    );
    await t.tap(find.text('Rechercher une œuvre'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(EditableText), 'Lune');
    await t.pump(const Duration(milliseconds: 200));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(InkWell, 'Lune').hitTestable());
    await t.pumpAndSettle();
    expect(find.text('Fiche b'), findsOneWidget);
  });

  testWidgets('filtres accessibles en Brume à 200 %', (t) async {
    await _open(t, narrow: true, index: _illustrated);
    await t.tap(find.byTooltip('Filtres'));
    await t.pumpAndSettle();
    await t.tap(find.text('Séries').last);
    await t.pumpAndSettle();
    expect(find.text('Voir tout'), findsNothing);
    expect(find.byKey(const ValueKey('a')), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('attend le cache puis relit un index en panne', (t) async {
    final cache = StreamController<Map<String, AnimeCard>>();
    addTearDown(cache.close);
    var reads = 0;
    await _open(
      t,
      index: () => ++reads == 1 ? cache.stream : Stream.value({'b': _second}),
    );
    expect(find.textContaining('chargement du catalogue'), findsOneWidget);
    expect(find.textContaining('0 œuvre'), findsNothing);
    cache.addError(StateError('lecture'));
    await t.pumpAndSettle();
    expect(find.byType(NyanimState), findsOneWidget);
    await t.tap(find.text('Réessayer'));
    await t.pumpAndSettle();
    expect(find.text('Lune'), findsOneWidget);
  });

  testWidgets('sans cache, le vide attend la réussite du rafraîchissement', (
    t,
  ) async {
    final network = Completer<void>();
    var calls = 0;
    await _open(
      t,
      narrow: true,
      index: () => Stream.value({}),
      refresh: () async {
        if (++calls == 1) await network.future;
      },
    );
    expect(find.text('Ouvrir la recherche'), findsNothing);
    network.completeError(StateError('réseau'));
    await t.pumpAndSettle();
    final retry = find.text('Réessayer');
    await t.ensureVisible(retry);
    await t.pumpAndSettle();
    await t.tap(retry);
    await t.pumpAndSettle();
    expect(calls, 2);
    expect(find.text('Ouvrir la recherche'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'Genres conserve la catégorie, encode & et permet de tout revoir',
    (t) async {
      final router = await _open(t, location: '/browse?f=genres');
      await t.tap(find.text(_genre));
      await t.pumpAndSettle();
      expect(router.state.uri.queryParameters, {'f': 'genres', 'g': _genre});
      expect(
        t.getSemantics(find.text(_genre)),
        isSemantics(label: _genre, isSelected: true, isButton: true),
      );
      expect(find.text(_first.displayTitle), findsOneWidget);
      expect(find.text('Lune'), findsNothing);
      await t.tap(find.text('Tous les genres'));
      await t.pumpAndSettle();
      expect(router.state.uri.toString(), '/browse?f=genres');
      expect(find.text('Lune'), findsOneWidget);
    },
  );

  testWidgets('un genre absent permet de revenir même sans genre en cache', (
    t,
  ) async {
    final router = await _open(
      t,
      location: '/browse?g=Polar',
      index: () => Stream.value({'b': _second}),
    );
    await t.tap(find.text('Tous les genres'));
    await t.pumpAndSettle();
    expect(router.state.uri.toString(), '/browse');
    expect(find.text('Lune'), findsOneWidget);
  });

  testWidgets('à 320 px et 200 %, affiche entière et légende hors ligne', (
    t,
  ) async {
    final network = Completer<void>();
    await _open(t, narrow: true, refresh: () => network.future);
    final title = find.text(_first.displayTitle);
    await t.scrollUntilVisible(title, 240);
    await t.pumpAndSettle();
    network.completeError(StateError('hors ligne'));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(find.text('Réessayer'), findsNothing);
    final poster = t.getRect(find.byType(SmartImage).first);
    expect(poster.width, greaterThan(240));
    expect(poster.width / poster.height, closeTo(2 / 3, .01));
    expect(t.getRect(title).top, greaterThanOrEqualTo(poster.bottom));
    await t.tap(title);
    await t.pumpAndSettle();
    expect(find.text('Fiche a'), findsOneWidget);
  });

  testWidgets('Tab puis Entrée ouvre la fiche sans déplacer l’affiche', (
    t,
  ) async {
    await _open(t, index: () => Stream.value({'b': _second}));
    final image = find.byType(SmartImage);
    final before = t.getRect(image);
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.pumpAndSettle();
    expect(t.getRect(image), before);
    expect(
      t.getSemantics(find.text('Lune')),
      isSemantics(isButton: true, isFocused: true, hasTapAction: true),
    );
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(find.text('Fiche b'), findsOneWidget);
  });

  testWidgets('le clic droit sur une affiche ouvre son menu', (t) async {
    await _open(t);
    final target = t.getCenter(find.byType(PosterCard).first);
    final click = await t.startGesture(target, buttons: kSecondaryButton);
    await click.up();
    await t.pumpAndSettle();
    await t.tap(find.text('Ouvrir la fiche'));
    await t.pumpAndSettle();
    expect(find.text('Fiche a'), findsOneWidget);
  });
}
