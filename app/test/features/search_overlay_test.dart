import 'dart:async';

import 'package:anima/core/di/providers.dart';
import 'package:anima/core/result.dart';
import 'package:anima/core/theme/app_theme.dart';
import 'package:anima/core/theme/appearance_controller.dart';
import 'package:anima/data/sources/local_catalog.dart';
import 'package:anima/domain/entities/anime.dart';
import 'package:anima/domain/repositories/catalog_repository.dart';
import 'package:anima/features/browse/browse_screen.dart';
import 'package:anima/features/home/home_controller.dart';
import 'package:anima/features/search/search_overlay.dart';
import 'package:anima/features/search/search_result_tile.dart';
import 'package:anima/shared/widgets/brand_mark.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';

class _Depot extends Mock implements CatalogRepository {}

class _LocalDepot extends Mock implements LocalCatalog {}

final _liste = find.byWidgetPredicate(
  (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
);

const _serie = SearchHit(title: 'Nana', animeId: 'nana', year: 2006);
const _film = SearchHit(
  title: 'Nana le film',
  tmdbId: 7,
  mediaType: 'movie',
  kind: 'movie',
);
const _fiche = AnimeCard(
  id: 'film',
  canonicalTitle: 'Nana le film',
  kind: 'movie',
  status: 'finished',
);
const _cache = AnimeCard(
  id: 'titans',
  canonicalTitle: 'Attack on Titan',
  titleFr: 'L’Attaque des Titans',
  titleRomaji: 'Shingeki no Kyojin',
  kind: 'tv',
  status: 'finished',
);

Future<FocusNode> _ouvrir(
  WidgetTester tester,
  CatalogRepository depot, {
  bool compact = false,
  bool reduire = false,
  ColorPalette palette = ColorPalette.plum,
  List<AnimeCard> cache = const [],
  Stream<Map<String, AnimeCard>> Function()? readCache,
}) async {
  if (compact) {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 540);
    tester.view.viewInsets = const FakeViewPadding(bottom: 280);
    addTearDown(tester.view.reset);
  }
  final origine = FocusNode();
  addTearDown(origine.dispose);
  final router = GoRouter(
    routes: [
      GoRoute(
        path: '/',
        builder: (context, _) => Scaffold(
          body: TextButton(
            autofocus: true,
            focusNode: origine,
            onPressed: () => showSearchOverlay(context),
            child: const Text('Rechercher'),
          ),
        ),
      ),
      GoRoute(
        path: '/catalog/:id',
        builder: (_, state) =>
            Scaffold(body: Text('Fiche ${state.pathParameters['id']}')),
      ),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        continueWatchingProvider.overrideWith((_) => Stream.value([])),
        catalogRepositoryProvider.overrideWithValue(depot),
        browseIndexProvider.overrideWith(
          (_) =>
              readCache?.call() ??
              Stream.value({for (final card in cache) card.id: card}),
        ),
      ],
      child: MaterialApp.router(
        routerConfig: router,
        theme: compact
            ? AppTheme.light(seed: palette.seed)
            : AppTheme.dark(seed: palette.seed),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(compact ? 2 : 1),
            disableAnimations: reduire,
          ),
          child: child!,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('Rechercher'));
  await tester.pumpAndSettle();
  return origine;
}

Future<void> _chercher(WidgetTester tester, String texte) async {
  await tester.enterText(find.byType(TextField), texte);
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pumpAndSettle();
}

void main() {
  late _Depot depot;
  setUp(() {
    depot = _Depot();
    when(() => depot.search(any()))
        .thenAnswer((_) async => const Result.ok([]));
    when(() => depot.searchEverywhere('Nana'))
        .thenAnswer((_) async => const Result.ok([_serie, _film]));
  });

  testWidgets('la fiche reste ouvrable pendant la recherche VOSTFR', (t) async {
    final local = _LocalDepot();
    const card = AnimeCard(
      id: 'anilist:115230',
      canonicalTitle: 'Kami no Tou',
      titleEnglish: 'Tower of God',
      kind: 'tv',
      status: 'finished',
    );
    final done = Completer<Result<List<SearchHit>, AppFailure>>();
    when(() => local.searchEverywhere('Tower of God'))
        .thenAnswer((_) => done.future);
    when(() => local.watchSearchPage('Tower of God'))
        .thenAnswer((_) => Stream.value((cards: [card], pending: {card.id})));
    await _ouvrir(t, local);
    await _chercher(t, 'Tower of God');
    expect(
      find.textContaining('VOSTFR en cours de vérification'),
      findsOneWidget,
    );
    await t.tap(find.text('Kami no Tou'));
    await t.pumpAndSettle();
    expect(find.text('Fiche ${card.id}'), findsOneWidget);
    done.complete(const Result.ok([]));
    await t.pumpAndSettle();
  });

  testWidgets(
    'Le catalogue encore en vol reste signalé après les premiers résultats',
    (t) async {
      final catalog = Completer<Result<List<AnimeCard>, AppFailure>>();
      when(() => depot.search('Nana')).thenAnswer((_) => catalog.future);
      await _ouvrir(t, depot);
      await _chercher(t, 'Nana');
      expect(find.text('Nana le film').hitTestable(), findsOneWidget);
      expect(find.text('Recherche en cours…'), findsOneWidget);
      catalog.complete(const Result.ok([]));
      await t.pumpAndSettle();
      expect(find.text('Recherche en cours…'), findsNothing);
    },
  );

  testWidgets(
    'téléphone : une lettre affiche déjà le cache sans lancer le réseau',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(390, 844);
      t.view.viewInsets = const FakeViewPadding(bottom: 320);
      addTearDown(t.view.reset);
      await _ouvrir(t, depot, cache: [_fiche]);
      await t.enterText(find.byType(TextField), 'N');
      await t.pump();
      expect(find.text(_fiche.displayTitle).hitTestable(), findsOneWidget);
      expect(find.text('Recherche en cours…'), findsNothing);
      await t.pump(const Duration(milliseconds: 300));
      verifyNever(() => depot.search(any()));
      verifyNever(() => depot.searchEverywhere(any()));
      await t.tap(find.text(_fiche.displayTitle));
      await t.pumpAndSettle();
      expect(find.text('Fiche film'), findsOneWidget);
    },
  );

  testWidgets(
    'catalogue dès 120 ms puis TMDB, réouverture dès la première image',
    (t) async {
      final remote = Completer<Result<List<SearchHit>, AppFailure>>();
      when(() => depot.searchEverywhere('Nana'))
          .thenAnswer((_) => remote.future);
      when(() => depot.search('Nana'))
          .thenAnswer((_) async => const Result.ok([_fiche]));
      await _ouvrir(t, depot);
      await t.enterText(find.byType(TextField), 'Nana');
      await t.pump(const Duration(milliseconds: 120));
      await t.pump();
      expect(find.text('Nana le film'), findsOneWidget);
      verify(() => depot.searchEverywhere('Nana')).called(1);
      remote.complete(const Result.ok([_serie]));
      await t.pumpAndSettle();
      expect(find.byType(SearchResultTile), findsNWidgets(2));
      await t.enterText(find.byType(TextField), 'N');
      await t.pump();
      await t.enterText(find.byType(TextField), 'Nana');
      await t.pump();
      expect(find.byType(SearchResultTile), findsNWidgets(2));
      await t.pump(const Duration(milliseconds: 300));
      verifyNever(() => depot.searchEverywhere('Nana'));
    },
  );

  testWidgets('le catalogue reste accessible si la recherche étendue échoue', (
    t,
  ) async {
    when(() => depot.search('Nana'))
        .thenAnswer((_) async => const Result.ok([_fiche]));
    when(
      () => depot.searchEverywhere('Nana'),
    ).thenAnswer((_) async => Result.err(AppFailure.network('Indisponible')));
    await _ouvrir(t, depot);
    await _chercher(t, 'Nana');
    expect(find.text('Résultats du catalogue uniquement'), findsOneWidget);
    await t.tap(find.text('Nana le film'));
    await t.pumpAndSettle();
    expect(find.text('Fiche film'), findsOneWidget);
  });

  testWidgets('une variante connue du catalogue apparaît avant TMDB', (
    t,
  ) async {
    final remote = Completer<Result<List<SearchHit>, AppFailure>>();
    when(() => depot.searchEverywhere('SnK')).thenAnswer((_) => remote.future);
    when(() => depot.search('SnK'))
        .thenAnswer((_) async => const Result.ok([_cache]));
    await _ouvrir(t, depot);
    await t.enterText(find.byType(TextField), 'SnK');
    await t.pump(const Duration(milliseconds: 120));
    await t.pump();
    expect(find.text(_cache.displayTitle), findsOneWidget);
    remote.complete(const Result.ok([]));
    await t.pumpAndSettle();
    expect(find.text(_cache.displayTitle), findsOneWidget);
  });

  testWidgets('le menu contextuel ouvre la fiche et ferme la recherche', (
    t,
  ) async {
    await _ouvrir(t, depot);
    await _chercher(t, 'Nana');
    await t.longPress(find.text('Nana').last);
    await t.pumpAndSettle();
    await t.tap(find.text('Ouvrir la fiche'));
    await t.pumpAndSettle();
    expect(find.text('Fiche nana'), findsOneWidget);
    expect(find.byType(TextField, skipOffstage: false), findsNothing);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.text('Rechercher'), findsOneWidget);
  });

  testWidgets('le cache répond avant le serveur, y compris via un alias', (
    tester,
  ) async {
    final remote = Completer<Result<List<SearchHit>, AppFailure>>();
    when(() => depot.searchEverywhere('shingkei'))
        .thenAnswer((_) => remote.future);
    await _ouvrir(tester, depot, cache: [_cache], palette: ColorPalette.ocean);
    await tester.enterText(find.byType(TextField), 'shingkei');
    await tester.pump();
    verifyNever(() => depot.searchEverywhere('shingkei'));
    expect(find.text(_cache.displayTitle), findsOneWidget);
    expect(find.text(_cache.titleRomaji!), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 300));
    verify(() => depot.searchEverywhere('shingkei')).called(1);
    expect(find.text(_cache.displayTitle), findsOneWidget);
    remote.complete(
      const Result.ok([
        SearchHit(title: 'Shingeki no Kyojin', animeId: 'titans'),
        SearchHit(title: 'Un autre titre connu du serveur', animeId: 'autre'),
      ]),
    );
    await tester.pumpAndSettle();
    expect(find.text(_cache.displayTitle), findsOneWidget);
    expect(find.byType(SearchResultTile), findsNWidgets(2));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('Fiche titans'), findsOneWidget);
  });

  testWidgets('une réponse tardive ne remplace pas la saisie suivante', (
    tester,
  ) async {
    final remote = Completer<Result<List<SearchHit>, AppFailure>>();
    when(() => depot.searchEverywhere('Nana')).thenAnswer((_) => remote.future);
    when(() => depot.searchEverywhere('attack-on-titan'))
        .thenAnswer((_) async => const Result.ok([]));
    await _ouvrir(tester, depot, cache: [_cache]);
    await _chercher(tester, 'Nana');
    await _chercher(tester, 'attack-on-titan');
    remote.complete(const Result.ok([_film]));
    await tester.pumpAndSettle();
    expect(find.text('Nana le film'), findsNothing);
    expect(find.text(_cache.canonicalTitle), findsOneWidget);
    expect(find.text(_cache.displayTitle), findsOneWidget);
  });

  testWidgets('le classement distant préserve la ligne choisie au clavier', (
    tester,
  ) async {
    final remote = Completer<Result<List<SearchHit>, AppFailure>>();
    when(() => depot.searchEverywhere('nana')).thenAnswer((_) => remote.future);
    await _ouvrir(tester, depot, cache: [_fiche]);
    await _chercher(tester, 'nana');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    remote.complete(const Result.ok([_serie]));
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.text('Nana')).dy,
      lessThan(tester.getTopLeft(find.text('Nana le film')).dy),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('Fiche film'), findsOneWidget);
  });

  testWidgets(
    'un filtre vide permet de revenir à tous les formats sans retaper',
    (tester) async {
      when(() => depot.searchEverywhere('nana'))
          .thenAnswer((_) async => const Result.ok([_serie]));
      await _ouvrir(tester, depot);
      await _chercher(tester, 'nana');
      await tester.tap(find.text('Films'));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byType(SearchResultTile), findsNothing);
      await tester.tap(find.text('Voir tous les formats'));
      await tester.pumpAndSettle();
      expect(find.text('Nana'), findsOneWidget);
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(find.text('Fiche nana'), findsOneWidget);
    },
  );

  testWidgets('Films puis Entrée ouvre le film malgré un numéro TMDB commun', (
    tester,
  ) async {
    when(() => depot.searchEverywhere('Nana')).thenAnswer(
      (_) async =>
          const Result.ok([SearchHit(title: 'Nana', tmdbId: 7), _film]),
    );
    when(() => depot.importAnime(7, mediaType: 'movie'))
        .thenAnswer((_) async => const Result.ok(_fiche));
    await _ouvrir(tester, depot);
    await _chercher(tester, 'Nana');
    expect(find.byType(SearchResultTile), findsNWidgets(2));
    await tester.tap(find.text('Séries'));
    await tester.pumpAndSettle();
    expect(find.text('Nana le film'), findsNothing);
    await tester.tap(find.text('Films'));
    await tester.pumpAndSettle();
    expect(find.byType(SearchResultTile), findsOneWidget);
    expect(
      tester.getSemantics(find.text('Films')),
      isSemantics(
        label: 'Films',
        isSelected: true,
        isButton: true,
        hasTapAction: true,
      ),
    );
    expect(find.text('Nana le film'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('Fiche film'), findsOneWidget);
    verify(() => depot.searchEverywhere('Nana')).called(1);
  });

  testWidgets('le titre exact passe devant 24 titres partiels du cache', (
    tester,
  ) async {
    when(() => depot.searchEverywhere('nana')).thenAnswer(
      (_) async => const Result.ok([
        SearchHit(
          title: 'NÁNA',
          titleRomaji: 'Nana',
          tmdbId: 7,
          kind: 'movie',
          mediaType: 'movie',
        ),
      ]),
    );
    when(() => depot.importAnime(7, mediaType: 'movie'))
        .thenAnswer((_) async => const Result.ok(_fiche));
    await _ouvrir(
      tester,
      depot,
      cache: [
        for (var i = 1; i <= 24; i++)
          AnimeCard(
            id: '$i',
            canonicalTitle: 'Nana $i',
            kind: 'tv',
            status: 'finished',
          ),
      ],
    );
    await _chercher(tester, 'nana');
    expect(find.text('24 résultats'), findsOneWidget);
    expect(find.text('NÁNA'), findsOneWidget);
    expect(find.text('Nana'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('Fiche film'), findsOneWidget);
  });

  testWidgets('Tab puis Entrée sur Effacer ne sélectionne pas une fiche', (
    tester,
  ) async {
    await _ouvrir(tester, depot);
    await _chercher(tester, 'Nana');
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      isEmpty,
    );
  });

  testWidgets('un film en cache s’ouvre avant la réponse du serveur', (
    tester,
  ) async {
    final remote = Completer<Result<List<SearchHit>, AppFailure>>();
    when(() => depot.searchEverywhere('nana')).thenAnswer((_) => remote.future);
    await _ouvrir(
      tester,
      depot,
      cache: [_fiche],
      compact: true,
      palette: ColorPalette.amber,
    );
    await _chercher(tester, 'nana');
    final films = find.text('Films');
    await tester.ensureVisible(films);
    await tester.pumpAndSettle();
    await tester.tap(films);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(find.text('Nana le film').hitTestable(), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    remote.complete(const Result.ok([_serie]));
    await tester.pumpAndSettle();
    expect(find.text('Fiche film'), findsOneWidget);
  });

  testWidgets(
    'hors ligne : réessayer garde les résultats locaux et le filtre',
    (tester) async {
      var appels = 0;
      when(() => depot.searchEverywhere('nana')).thenAnswer(
        (_) async => ++appels == 1
            ? Result.err(AppFailure.unknown('500'))
            : const Result.ok([
                _serie,
                SearchHit(
                  title: 'Nana le film',
                  animeId: 'film',
                  kind: 'movie',
                  mediaType: 'movie',
                ),
              ]),
      );
      await _ouvrir(tester, depot, cache: [_fiche]);
      await _chercher(tester, 'nana');
      await tester.tap(find.text('Films'));
      await tester.pumpAndSettle();
      expect(find.text(_fiche.displayTitle), findsOneWidget);
      await tester.tap(find.text('Réessayer'));
      await tester.pumpAndSettle();
      expect(appels, 2);
      expect(find.text('Réessayer'), findsNothing);
      expect(find.text('Nana'), findsNothing);
      expect(find.text('nana'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('Fiche film'), findsOneWidget);
    },
  );

  testWidgets(
    'réessayer relit aussi le cache en panne si le serveur reste indisponible',
    (tester) async {
      var lectures = 0;
      when(
        () => depot.searchEverywhere('nana'),
      ).thenAnswer((_) async => Result.err(AppFailure.network('hors ligne')));
      await _ouvrir(
        tester,
        depot,
        readCache: () => ++lectures == 1
            ? Stream.error(StateError('cache'))
            : Stream.value({_fiche.id: _fiche}),
      );
      await _chercher(tester, 'nana');
      await tester.tap(find.text('Réessayer'));
      await tester.pumpAndSettle();
      expect(find.text(_fiche.displayTitle), findsOneWidget);
      expect(find.text('nana'), findsOneWidget);
      expect(lectures, 2);
    },
  );

  testWidgets(
    'effacer à 320 px et 200 % annule la recherche et rend le focus',
    (tester) async {
      final remote = Completer<Result<List<SearchHit>, AppFailure>>();
      when(() => depot.searchEverywhere('Nana'))
          .thenAnswer((_) => remote.future);
      await _ouvrir(
        tester,
        depot,
        compact: true,
        cache: [_fiche],
        palette: ColorPalette.sage,
      );
      await _chercher(tester, 'Nana');
      final clear = find.byTooltip('Effacer la recherche');
      await tester.ensureVisible(clear);
      await tester.pumpAndSettle();
      await tester.tap(clear);
      remote.complete(const Result.ok([_serie]));
      await tester.pumpAndSettle();
      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.controller!.text, isEmpty);
      expect(field.focusNode!.hasFocus, isTrue);
      expect(find.byType(SearchResultTile), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'aucun résultat : modifier conserve la saisie et redonne le focus',
    (tester) async {
      when(() => depot.searchEverywhere('Nana'))
          .thenAnswer((_) async => const Result.ok([]));
      final origine = await _ouvrir(tester, depot);
      await _chercher(tester, 'Nana');
      expect(find.text('Aucun résultat pour “Nana”'), findsOneWidget);
      expect(find.byType(BrandMark), findsOneWidget);
      final champ = tester.widget<TextField>(find.byType(TextField));
      champ.focusNode!.unfocus();
      await tester.pump();
      await tester.tap(find.text('Modifier la recherche'));
      await tester.pumpAndSettle();
      expect(champ.focusNode!.hasFocus, isTrue);
      expect(champ.controller!.text, 'Nana');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNothing);
      expect(origine.hasFocus, isTrue);
    },
  );

  testWidgets(
    'réessayer relance la requête sans attribuer la panne au réseau',
    (tester) async {
      var appels = 0;
      when(() => depot.searchEverywhere('Nana')).thenAnswer(
        (_) async => ++appels == 1
            ? Result.err(AppFailure.unknown('500'))
            : const Result.ok([_serie]),
      );
      await _ouvrir(tester, depot);
      await _chercher(tester, ' Nana ');
      expect(find.textContaining('hors-ligne'), findsNothing);
      expect(find.byType(BrandMark), findsNothing);
      expect(find.textContaining('Aucun résultat'), findsNothing);
      await tester.tap(find.text('Réessayer'));
      await tester.pumpAndSettle();
      expect(appels, 2);
      expect(find.text(' Nana '), findsOneWidget);
      expect(find.text('Nana'), findsOneWidget);
      expect(find.text('Réessayer'), findsNothing);
    },
  );

  testWidgets(
    'clavier : descendre, remonter puis ouvrir la fiche sélectionnée',
    (tester) async {
      await _ouvrir(tester, depot);
      await _chercher(tester, 'Nana');
      for (final touche in [
        LogicalKeyboardKey.arrowDown,
        LogicalKeyboardKey.arrowDown,
        LogicalKeyboardKey.arrowUp,
        LogicalKeyboardKey.enter,
      ]) {
        await tester.sendKeyEvent(touche);
        await tester.pumpAndSettle();
      }
      expect(find.text('Fiche nana'), findsOneWidget);
    },
  );

  testWidgets(
    'clavier virtuel et grand texte : action et résultats restent accessibles',
    (tester) async {
      when(() => depot.searchEverywhere('introuvable'))
          .thenAnswer((_) async => const Result.ok([]));
      await _ouvrir(tester, depot, compact: true);
      await _chercher(tester, 'introuvable');
      final modifier = find.text('Modifier la recherche');
      await tester.ensureVisible(modifier);
      await tester.pumpAndSettle();
      expect(tester.getRect(modifier).bottom, lessThanOrEqualTo(260));
      await tester.tap(modifier);
      await _chercher(tester, 'Nana');
      await tester.scrollUntilVisible(
        find.text('Nana le film'),
        80,
        scrollable: _liste,
      );
      await tester.pumpAndSettle();
      expect(
        tester.getRect(find.text('Nana le film')).bottom,
        lessThanOrEqualTo(260),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'réduction des animations : fermeture immédiate, sans glissement',
    (tester) async {
      await _ouvrir(tester, depot, reduire: true);
      expect(
        find.ancestor(
          of: find.byType(TextField),
          matching: find.byType(SlideTransition),
        ),
        findsNothing,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await tester.pump();
      expect(find.byType(TextField), findsNothing);
    },
  );

  testWidgets(
    'un double appui ne lance qu’un import et seule sa fiche s’ouvre',
    (tester) async {
      final import = Completer<Result<AnimeCard, AppFailure>>();
      when(() => depot.importAnime(7, mediaType: 'movie'))
          .thenAnswer((_) => import.future);
      await _ouvrir(tester, depot);
      await _chercher(tester, 'Nana');
      await tester.tap(find.text('Nana le film'));
      await tester.tap(find.text('Nana le film'));
      verify(() => depot.importAnime(7, mediaType: 'movie')).called(1);
      import.complete(const Result.ok(_fiche));
      await tester.pumpAndSettle();
      expect(find.text('Fiche film'), findsOneWidget);
    },
  );

  testWidgets(
    'une nouvelle frappe retire les résultats avant la temporisation et ignore l’import précédent',
    (tester) async {
      final import = Completer<Result<AnimeCard, AppFailure>>();
      when(() => depot.importAnime(7, mediaType: 'movie'))
          .thenAnswer((_) => import.future);
      await _ouvrir(tester, depot);
      await _chercher(tester, 'Nana');
      await tester.tap(find.text('Nana le film'));
      await tester.enterText(find.byType(TextField), 'N');
      await tester.pump();
      expect(find.text('Nana le film'), findsNothing);
      import.complete(const Result.ok(_fiche));
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsOneWidget);
      expect(find.text('Fiche film'), findsNothing);
      verifyNever(() => depot.searchEverywhere('N'));
    },
  );

  testWidgets('un import terminé pendant la fermeture ne navigue pas', (
    tester,
  ) async {
    final import = Completer<Result<AnimeCard, AppFailure>>();
    when(() => depot.importAnime(7, mediaType: 'movie'))
        .thenAnswer((_) => import.future);
    await _ouvrir(tester, depot);
    await _chercher(tester, 'Nana');
    await tester.tap(find.text('Nana le film'));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    import.complete(const Result.ok(_fiche));
    await tester.pumpAndSettle();
    expect(find.text('Rechercher'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets(
    'la même œuvre réactivée après une nouvelle saisie partage l’import en cours',
    (tester) async {
      final import = Completer<Result<AnimeCard, AppFailure>>();
      when(() => depot.importAnime(7, mediaType: 'movie'))
          .thenAnswer((_) => import.future);
      await _ouvrir(tester, depot);
      await _chercher(tester, 'Nana');
      await tester.tap(find.text('Nana le film'));
      await _chercher(tester, 'N');
      await _chercher(tester, 'Nana');
      await tester.tap(find.text('Nana le film'));
      verify(() => depot.importAnime(7, mediaType: 'movie')).called(1);
      import.complete(const Result.ok(_fiche));
      await tester.pumpAndSettle();
      expect(find.text('Fiche film'), findsOneWidget);
    },
  );

  testWidgets('un import en échec se relance depuis sa ligne', (tester) async {
    var appels = 0;
    when(() => depot.importAnime(7, mediaType: 'movie')).thenAnswer(
      (_) async => ++appels == 1
          ? Result.err(AppFailure.unknown('500'))
          : const Result.ok(_fiche),
    );
    await _ouvrir(tester, depot);
    await _chercher(tester, 'Nana');
    await tester.tap(find.text('Nana le film'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Réessayer'));
    await tester.pumpAndSettle();
    expect(find.text('Fiche film'), findsOneWidget);
  });

  testWidgets('le clavier atteint le dernier résultat et le ramène à l’écran', (
    tester,
  ) async {
    when(() => depot.searchEverywhere('Nana')).thenAnswer(
      (_) async => Result.ok([
        for (var i = 1; i <= 24; i++)
          SearchHit(title: 'Nana $i', animeId: '$i'),
      ]),
    );
    await _ouvrir(tester, depot, reduire: true);
    await _chercher(tester, 'Nana');
    for (var i = 0; i < 24; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
    }
    expect(find.text('Nana 24').hitTestable(), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('Fiche 24'), findsOneWidget);
  });

  testWidgets('après un défilement à la souris, ↓ montre le premier résultat', (
    tester,
  ) async {
    when(() => depot.searchEverywhere('Nana')).thenAnswer(
      (_) async => Result.ok([
        for (var i = 1; i <= 24; i++)
          SearchHit(title: 'Nana $i', animeId: '$i'),
      ]),
    );
    await _ouvrir(tester, depot);
    await _chercher(tester, 'Nana');
    await tester.drag(_liste, const Offset(0, -1200));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(find.text('Nana 1').hitTestable(), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets(
    'en paysage, la palette défile même quand le clavier laisse 100 px',
    (tester) async {
      await _ouvrir(tester, depot, compact: true);
      tester.view.physicalSize = const Size(640, 380);
      await _chercher(tester, 'Nana');
      expect(tester.takeException(), isNull);
      await tester.scrollUntilVisible(
        find.text('Nana le film'),
        60,
        scrollable: _liste,
      );
      await tester.pumpAndSettle();
      expect(find.text('Nana le film').hitTestable(), findsOneWidget);
    },
  );
}
