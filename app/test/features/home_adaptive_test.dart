import 'dart:async';

import 'package:anima/core/di/providers.dart';
import 'package:anima/core/result.dart';
import 'package:anima/core/theme/app_theme.dart';
import 'package:anima/data/remote/api_client.dart';
import 'package:anima/data/sources/local_catalog.dart';
import 'package:anima/domain/entities/anime.dart';
import 'package:anima/domain/entities/continue_watching.dart';
import 'package:anima/domain/entities/user_anime_state.dart';
import 'package:anima/domain/repositories/sync_repository.dart';
import 'package:anima/domain/repositories/catalog_repository.dart';
import 'package:anima/features/catalog/catalog_controller.dart';
import 'package:anima/features/catalog/menus/anime_menu.dart';
import 'package:anima/features/catalog/widgets/library_action.dart';
import 'package:anima/features/home/home_controller.dart';
import 'package:anima/features/home/home_screen.dart';
import 'package:anima/features/home/widgets/hero_carousel.dart';
import 'package:anima/features/home/widgets/continue_watching_rail.dart';
import 'package:anima/features/search/browse_index.dart';
import 'package:anima/shared/widgets/app_shell.dart';
import 'package:anima/shared/widgets/media/poster_card.dart';
import 'package:anima/shared/widgets/media/smart_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Repository extends Mock implements HomeRepository {}

class _Local extends Mock implements LocalCatalog {}

class _Catalog extends Mock implements CatalogRepository {}

class _Session extends Mock implements AccountSession {}

AnimeCard premium(
  String id, {
  bool? uhd = true,
  int minutes = 24,
  double? score = 9.1,
  String? logo = 'demo://logo',
  String synopsis = 'Une île.',
}) => AnimeCard(
  id: id,
  canonicalTitle: 'Titre $id',
  kind: 'tv',
  status: 'finished',
  bannerImageUrl: 'demo://$id',
  bannerUhd: uhd,
  logoImageUrl: logo,
  durationMinutes: minutes,
  averageScore: score,
  synopsis: synopsis,
);

const cards = [
  AnimeCard(
    id: 'a',
    canonicalTitle: 'Le voyage au-delà des nuages',
    kind: 'tv',
    status: 'finished',
    genres: ['Aventure', 'Fantastique'],
    synopsis: 'Une invitation à découvrir les îles au-delà des nuages.',
    coverImageUrl: 'https://art.invalid/affiche',
  ),
  AnimeCard(
    id: 'b',
    canonicalTitle: 'Clair de lune',
    kind: 'film',
    status: 'finished',
    bannerImageUrl: 'https://art.invalid/bandeau',
    synopsis: 'Une nuit au bord de la mer.',
  ),
];

Future<void> mount(
  WidgetTester t,
  Widget child, {
  Size size = const Size(1400, 900),
  double scale = 1,
  bool reduced = false,
  bool light = false,
  bool withShell = false,
  List<Override> overrides = const [],
}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final theme = light ? AppTheme.light() : AppTheme.dark();
  Widget builder(BuildContext context, Widget? child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(
      textScaler: TextScaler.linear(scale),
      disableAnimations: reduced,
    ),
    child: child!,
  );
  final router = child is HomeScreen ? _homeRouter(withShell: withShell) : null;
  if (router != null) addTearDown(router.dispose);
  await t.pumpWidget(
    ProviderScope(
      overrides: [
        animeStateProvider.overrideWith((ref, id) => Stream.value(null)),
        menuStatesProvider.overrideWith((_) => Stream.value({})),
        ...overrides,
      ],
      child: router != null
          ? MaterialApp.router(
              routerConfig: router,
              theme: theme,
              builder: builder,
            )
          : MaterialApp(
              theme: theme,
              builder: builder,
              home: Scaffold(body: child),
            ),
    ),
  );
  await t.pumpAndSettle();
}

GoRouter _homeRouter({bool withShell = false}) => GoRouter(
  initialLocation: '/home',
  routes: [
    ShellRoute(
      builder: (_, state, child) =>
          withShell ? AppShell(child: child) : Scaffold(body: child),
      routes: [
        GoRoute(path: '/home', builder: (_, state) => const HomeScreen()),
        GoRoute(
          path: '/home/category/:key',
          builder: (_, state) =>
              CategoryScreen(initial: state.extra! as HomeSection),
        ),
        GoRoute(
          path: '/catalog/:id',
          builder: (_, state) => const Scaffold(body: Text('Fiche')),
        ),
      ],
    ),
  ],
);
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  const galleryCards = [
    AnimeCard(
      id: 'f',
      canonicalTitle: 'Frieren',
      kind: 'tv',
      status: 'finished',
      episodeCount: 28,
      genres: ['Animation', 'Adventure'],
      coverImageUrl: 'demo://f',
    ),
    AnimeCard(
      id: 's',
      canonicalTitle: 'Suzume',
      kind: 'movie',
      status: 'finished',
      durationMinutes: 122,
      coverImageUrl: 'demo://s',
      bannerImageUrl: 'demo://fond',
    ),
    AnimeCard(
      id: 'y',
      canonicalTitle: 'Your Name.',
      kind: 'movie',
      status: 'finished',
      coverImageUrl: 'demo://y',
    ),
  ];
  Finder cover(String id) =>
      find.byWidgetPredicate((w) => w is SmartImage && w.url == 'demo://$id');
  testWidgets(
    'Galerie : affiche, balayage, choix et actualisation restent synchronisés',
    (t) async {
      final items = ValueNotifier(galleryCards);
      addTearDown(items.dispose);
      String? played, opened;
      await mount(
        t,
        ListView(
          children: [
            ValueListenableBuilder(
              valueListenable: items,
              builder: (_, value, _) => HeroCarousel(
                items: value,
                onPlay: (c) => played = c.id,
                onOpen: (c) => opened = c.id,
                interval: null,
              ),
            ),
          ],
        ),
        size: const Size(390, 844),
      );
      expect(t.getSize(cover('f')), const Size(220, 330));
      expect(cover('fond'), findsNothing);
      expect(find.textContaining('Aventure  ·  28 épisodes'), findsOneWidget);
      expect(t.getTopLeft(cover('s')).dx, lessThan(345));
      await t.drag(cover('f'), const Offset(-160, 0));
      await t.pumpAndSettle();
      expect(find.text('Suzume'), findsOneWidget);
      expect(find.textContaining('2 h 02'), findsOneWidget);
      await t.tap(find.text('Lire'));
      await t.tap(cover('s'));
      expect([played, opened], ['s', 's']);
      expect(t.widget<LibraryAction>(find.byType(LibraryAction)).animeId, 's');
      items.value = galleryCards.reversed.toList()..removeAt(0);
      await t.pumpAndSettle();
      expect(find.text('Suzume'), findsOneWidget);
      expect(cover('f'), findsOneWidget);
      await t.tapAt(const Offset(350, 220));
      await t.pumpAndSettle();
      expect(find.text('Frieren'), findsOneWidget);
      items.value = [galleryCards.first];
      await t.pumpAndSettle();
      expect(find.byType(SmartImage), findsOneWidget);
      items.value = [];
      await t.pumpAndSettle();
      expect(find.byType(LibraryAction), findsNothing);
    },
  );

  testWidgets(
    'Galerie : le menu Ma liste garde la bonne œuvre pendant la rotation',
    (t) async {
      (String, WatchStatus)? saved;
      await mount(
        t,
        ListView(
          children: [
            HeroCarousel(
              items: galleryCards,
              onPlay: (_) {},
              onOpen: (_) {},
              interval: const Duration(seconds: 3),
            ),
          ],
        ),
        size: const Size(390, 844),
        overrides: [
          setWatchStatusProvider.overrideWithValue((id, status) async {
            saved = (id, status);
            return Result.ok(
              LibraryChange(
                UserAnimeState(
                  animeId: id,
                  status: status,
                  totalWatchTimeSeconds: 0,
                  episodesWatched: 0,
                  updatedAt: DateTime.utc(2026),
                ),
              ),
            );
          }),
        ],
      );
      await t.longPress(find.text('Ma liste'));
      await t.pumpAndSettle();
      expect(find.text('En cours'), findsOneWidget);
      await t.pump(const Duration(seconds: 4));
      await t.pumpAndSettle();
      expect(find.text('Frieren'), findsOneWidget);
      await t.tap(find.text('En cours'));
      await t.pumpAndSettle();
      expect(saved, ('f', WatchStatus.watching));
      await t.pump(const Duration(seconds: 4));
      await t.pumpAndSettle();
      expect(find.text('Suzume'), findsOneWidget);
    },
  );

  testWidgets(
    'Galerie : un changement de voisines annule le balayage en cours',
    (t) async {
      final items = ValueNotifier(galleryCards);
      addTearDown(items.dispose);
      await mount(
        t,
        ListView(
          children: [
            ValueListenableBuilder(
              valueListenable: items,
              builder: (_, value, _) => HeroCarousel(
                items: value,
                onPlay: (_) {},
                onOpen: (_) {},
                interval: null,
              ),
            ),
          ],
        ),
        size: const Size(390, 844),
      );
      final finger = await t.startGesture(t.getCenter(cover('f')));
      await finger.moveBy(const Offset(-35, 0));
      await finger.moveBy(const Offset(-80, 0));
      await t.pump();
      items.value = [galleryCards.first, galleryCards.last, galleryCards[1]];
      await t.pump();
      await finger.moveBy(const Offset(-50, 0));
      await finger.up();
      await t.pumpAndSettle();
      expect(t.widget<LibraryAction>(find.byType(LibraryAction)).animeId, 'f');
    },
  );

  testWidgets(
    'Galerie : Pour toi et sa grille suivent les exclusions et les sorties locales',
    (t) async {
      final stream = StreamController<List<HomeSection>>();
      addTearDown(stream.close);
      final catalog = [
        for (var i = 0; i < 10; i++)
          AnimeCard(
            id: '$i',
            canonicalTitle: 'Série $i',
            kind: 'tv',
            status: 'finished',
            coverImageUrl: 'demo://$i',
            genres: [i == 8 ? 'Aventure' : 'Comédie'],
          ),
      ];
      final taste = HeroTasteController(null, _Catalog());
      await taste.updateTaste(
        TasteSelection(loved: [galleryCards.first], disliked: [catalog[7]]),
      );
      void update(List<AnimeCard> items) => stream.add([
        HomeSection(
          key: 'top_month',
          title: 'Top',
          items: [...galleryCards, ...items, items.last],
        ),
      ]);
      update(catalog);
      await mount(
        t,
        const HomeScreen(),
        size: const Size(390, 844),
        overrides: [
          homeRepositoryProvider.overrideWithValue(_Repository()),
          homeRefreshProvider.overrideWith((_) async {}),
          warmHomeProvider.overrideWith((_, _) async => 1),
          continueWatchingProvider.overrideWith((_) => Stream.value([])),
          heroTasteProvider.overrideWith((_) => taste),
          homeSectionsProvider.overrideWith((_) => stream.stream),
        ],
      );
      expect(
        t.widget<HeroCarousel>(find.byType(HeroCarousel)).items,
        hasLength(6),
      );
      expect(find.text('Pour toi').hitTestable(), findsOneWidget);
      expect(t.getTopLeft(cover('8').last).dx, 20);
      await t.tap(find.text('Voir tout').first);
      await t.pumpAndSettle();
      expect(find.text('Série 8'), findsOneWidget);
      await t.scrollUntilVisible(
        find.text('Série 9'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await t.pumpAndSettle();
      expect(find.text('Série 7'), findsNothing);
      expect(find.text('Série 9').hitTestable(), findsOneWidget);
      update(catalog.take(8).toList());
      await t.pumpAndSettle();
      expect(find.text('Série 8'), findsNothing);
      await t.pageBack();
      await t.pumpAndSettle();
      expect(find.text('Frieren'), findsOneWidget);
      await t.drag(cover('f').first, const Offset(-160, 0));
      await t.pumpAndSettle();
      String current() =>
          t.widget<LibraryAction>(find.byType(LibraryAction)).animeId;
      expect(current(), 's');
      void reorder(List<AnimeCard> items) => stream.add([
        HomeSection(key: 'top_month', title: 'Top', items: items),
      ]);
      reorder([...catalog, ...galleryCards]);
      await t.pumpAndSettle();
      expect(
        current(),
        's',
        reason: 'la sélection reste disponible au-delà du sixième rang',
      );
      expect(
        t.widget<HeroCarousel>(find.byType(HeroCarousel)).items,
        hasLength(6),
      );
      expect(
        cover('s'),
        findsOneWidget,
        reason: 'pas de doublon dans Pour toi',
      );
      reorder(catalog);
      await t.pumpAndSettle();
      expect(current(), '0');
    },
  );

  testWidgets('Galerie : une affiche sans bandeau suffit sur téléphone', (
    t,
  ) async {
    await mount(
      t,
      const HomeScreen(),
      size: const Size(390, 844),
      overrides: [
        homeRepositoryProvider.overrideWithValue(_Repository()),
        catalogRepositoryProvider.overrideWithValue(_Catalog()),
        homeRefreshProvider.overrideWith((_) async {}),
        continueWatchingProvider.overrideWith((_) => Stream.value([])),
        heroTasteProvider.overrideWith(
          (_) => HeroTasteController(null, _Catalog()),
        ),
        homeSectionsProvider.overrideWith(
          (_) => Stream.value([
            HomeSection(
              key: 'for_you',
              title: 'Pour toi',
              items: [...galleryCards, premium('b')],
            ),
          ]),
        ),
      ],
    );
    expect(find.byType(HeroCarousel), findsOneWidget);
    expect(
      t.widget<HeroCarousel>(find.byType(HeroCarousel)).items.map((c) => c.id),
      ['f', 's', 'y'],
    );
    expect(t.getTopLeft(find.text('Pour toi')).dy, lessThan(700));
    expect(cover('f'), findsOneWidget, reason: 'pas de doublon dans le rail');
    expect(t.getSize(find.byType(PosterCard)).width, closeTo(114, 1));
    expect(find.text('FILM'), findsNothing);
    t.widget<SmartImage>(cover('f').first).onError!('demo://f');
    await t.pumpAndSettle();
    expect(
      t.widget<HeroCarousel>(find.byType(HeroCarousel)).items.map((c) => c.id),
      ['s', 'y'],
    );
    for (final id in ['s', 'y']) {
      t.widget<SmartImage>(cover(id).first).onError!('demo://$id');
      await t.pumpAndSettle();
    }
    expect(find.byType(HeroCarousel), findsNothing);
    expect(find.text('Pour toi').hitTestable(), findsOneWidget);
    ProviderScope.containerOf(
      t.element(find.byType(HomeScreen)),
      listen: false,
    ).invalidate(homeRefreshProvider);
    await t.pumpAndSettle();
    expect(
      find.byType(HeroCarousel),
      findsOneWidget,
      reason: 'nouvel essai après une actualisation réussie',
    );
  });

  testWidgets(
    'Galerie seule : une série unique reste accessible sans doublon',
    (t) async {
      await mount(
        t,
        const HomeScreen(),
        size: const Size(390, 844),
        overrides: [
          homeRepositoryProvider.overrideWithValue(_Repository()),
          homeRefreshProvider.overrideWith((_) async {}),
          continueWatchingProvider.overrideWith((_) => Stream.value([])),
          heroTasteProvider.overrideWith(
            (_) => HeroTasteController(null, _Catalog()),
          ),
          homeSectionsProvider.overrideWith(
            (_) => Stream.value([
              HomeSection(
                key: 'for_you',
                title: 'Pour toi',
                items: [galleryCards.first],
              ),
            ]),
          ),
        ],
      );
      expect(find.byType(HeroCarousel), findsOneWidget);
      expect(cover('f'), findsOneWidget);
      expect(find.text('Pour toi'), findsNothing);
    },
  );

  Future<void> mountGallery(WidgetTester t, Size size) async {
    // La police carrée du moteur de test double la largeur des métadonnées.
    await t.runAsync(
      () => (FontLoader(
        'Inter',
      )..addFont(rootBundle.load('assets/fonts/Inter.ttf'))).load(),
    );
    await mount(
      t,
      const HomeScreen(),
      size: size,
      withShell: true,
      overrides: [
        browseIndexProvider.overrideWith((_) => Stream.value({})),
        homeRepositoryProvider.overrideWithValue(_Repository()),
        catalogRepositoryProvider.overrideWithValue(_Catalog()),
        homeRefreshProvider.overrideWith((_) async {}),
        continueWatchingProvider.overrideWith((_) => Stream.value([])),
        heroTasteProvider.overrideWith(
          (_) => HeroTasteController(null, _Catalog()),
        ),
        homeSectionsProvider.overrideWith(
          (_) => Stream.value([
            HomeSection(
              key: 'for_you',
              title: 'Pour vous',
              items: [
                ...galleryCards,
                for (final id in ['4', '5', '6', 'rail'])
                  AnimeCard(
                    id: id,
                    canonicalTitle: 'Titre $id',
                    kind: 'tv',
                    status: 'finished',
                    coverImageUrl: 'demo://$id',
                  ),
              ],
            ),
          ]),
        ),
      ],
    );
  }

  testWidgets(
    'Galerie : le premier rail apparaît à 320 points avec encoche et onglets',
    (t) async {
      t.view.padding = const FakeViewPadding(top: 39, bottom: 24);
      await mountGallery(t, const Size(320, 640));
      final search = find.byTooltip('Rechercher');
      final profile = find.byTooltip('Profil local');
      final positions = [
        find.text('Nyanim'),
        search,
        profile,
      ].map(t.getRect).toList();
      expect(positions.first.top, greaterThan(39));
      expect(
        t.getTopLeft(cover('rail')).dy,
        lessThan(t.getTopLeft(find.text('Accueil')).dy - 30),
      );
      final feed = find.byType(CustomScrollView).first;
      final start = t.getTopLeft(cover('rail')).dy;
      await t.drag(feed, const Offset(0, -180));
      await t.pumpAndSettle();
      expect(t.getTopLeft(cover('rail')).dy, lessThan(start - 24));
      expect(
        t.getTopLeft(feed).dy,
        greaterThanOrEqualTo(positions.last.bottom),
      );
      expect([find.text('Nyanim'), search, profile].map(t.getRect), positions);
      expect(profile.hitTestable(), findsOneWidget);
      await t.tap(search);
      await t.pumpAndSettle();
      expect(find.byType(EditableText), findsOneWidget);
    },
  );

  testWidgets(
    'Galerie en paysage : les actions restent au-dessus des onglets',
    (t) async {
      t.view.padding = const FakeViewPadding(left: 44, right: 44, bottom: 21);
      await mountGallery(t, const Size(844, 390));
      final play = find.text('Lire');
      expect(play.hitTestable(), findsOneWidget);
      expect(
        t.getBottomLeft(play).dy,
        lessThan(t.getTopLeft(find.byIcon(Icons.home_rounded)).dy),
      );
      expect(
        t.getTopLeft(find.text('Frieren').first).dx,
        greaterThan(t.getTopRight(cover('f').first).dx),
      );
    },
  );

  testWidgets(
    'Galerie : rotation suspendue au toucher, défilement vertical libre',
    (t) async {
      await mount(
        t,
        ListView(
          children: [
            HeroCarousel(
              items: galleryCards,
              onPlay: (_) {},
              onOpen: (_) {},
              interval: const Duration(seconds: 3),
            ),
            const SizedBox(height: 1100),
          ],
        ),
        size: const Size(390, 844),
      );
      final finger = await t.startGesture(t.getCenter(cover('f')));
      await t.pump(const Duration(seconds: 4));
      expect(find.text('Frieren'), findsOneWidget);
      await finger.moveBy(const Offset(0, -50));
      await finger.moveBy(const Offset(0, -85));
      await finger.up();
      await t.pumpAndSettle();
      expect(t.getTopLeft(cover('f')).dy, lessThan(0));
      await t.pump(const Duration(seconds: 3));
      await t.pumpAndSettle();
      expect(find.text('Suzume'), findsOneWidget);
    },
  );
  testWidgets('Galerie : aucune rotation hors champ ou en arrière-plan', (
    t,
  ) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await mount(
      t,
      CustomScrollView(
        controller: scroll,
        slivers: [
          SliverToBoxAdapter(
            child: HeroCarousel(
              items: galleryCards,
              onPlay: (_) {},
              onOpen: (_) {},
              interval: const Duration(seconds: 3),
            ),
          ),
          const SliverToBoxAdapter(child: SizedBox(height: 1500)),
        ],
      ),
      size: const Size(390, 844),
    );
    scroll.jumpTo(700);
    await t.pumpAndSettle();
    await t.pump(const Duration(seconds: 4));
    scroll.jumpTo(0);
    await t.pumpAndSettle();
    expect(find.text('Frieren'), findsOneWidget);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await t.pump(const Duration(seconds: 4));
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pumpAndSettle();
    expect(find.text('Frieren'), findsOneWidget);
    await t.pump(const Duration(seconds: 3));
    await t.pumpAndSettle();
    expect(find.text('Suzume'), findsOneWidget);
  });
  testWidgets('veille légère chaque minute même sans écran accueil', (
    tester,
  ) async {
    final repo = _Local();
    when(repo.refreshHome).thenAnswer((_) async => const Result.ok([]));
    final pending = Completer<void>();
    when(repo.refreshReleases).thenAnswer((_) => pending.future);
    final container = ProviderContainer(
      overrides: [homeRepositoryProvider.overrideWithValue(repo)],
    );
    container.read(releaseUpdatesProvider);
    await tester.pump();
    await tester.pump(const Duration(minutes: 1));
    await tester.pump(const Duration(minutes: 1));
    verify(repo.refreshReleases).called(1);
    pending.complete();
    await tester.pump();
    await tester.pump(const Duration(minutes: 1));
    verify(repo.refreshReleases).called(1);
    verify(repo.refreshHome).called(1);
    container.dispose();
    await tester.pump(const Duration(minutes: 1));
    verifyNever(repo.refreshReleases);
  });
  testWidgets(
    'la session surveille les sorties fenêtre masquée, sans requêtes concurrentes',
    (tester) async {
      final repo = _Repository();
      final gate = Completer<void>();
      var calls = 0;
      when(repo.refreshHome).thenAnswer((_) async {
        calls++;
        if (calls == 2) await gate.future;
        return const Result.ok([]);
      });
      final container = ProviderContainer(
        overrides: [homeRepositoryProvider.overrideWithValue(repo)],
      );
      container.read(releaseUpdatesProvider);
      await tester.pump();
      expect(calls, 1);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump(const Duration(minutes: 5));
      expect(calls, 2);
      await tester.pump(const Duration(minutes: 5));
      expect(calls, 2);
      gate.complete();
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(calls, 3);
      container.dispose();
      await tester.pump(const Duration(minutes: 5));
      expect(calls, 3);
    },
  );
  testWidgets(
    'la grille conserve la position entre fiche, catégorie et accueil',
    (t) async {
      final router = _homeRouter();
      addTearDown(router.dispose);
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            homeRepositoryProvider.overrideWithValue(_Repository()),
            catalogRepositoryProvider.overrideWithValue(_Catalog()),
            menuStatesProvider.overrideWith((_) => Stream.value({})),
            homeRefreshProvider.overrideWith((_) async {}),
            heroItemsProvider.overrideWith((_) => []),
            continueWatchingProvider.overrideWith((_) => Stream.value([])),
            homeSectionsProvider.overrideWith(
              (_) => Stream.value([
                HomeSection(
                  key: 'movies',
                  title: 'Films',
                  items: [for (var i = 1; i <= 30; i++) premium('$i')],
                ),
              ]),
            ),
          ],
          child: MaterialApp.router(
            routerConfig: router,
            theme: AppTheme.light(),
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.text('Voir tout'));
      await t.pumpAndSettle();
      expect(router.state.uri.path, '/home/category/movies');
      await t.drag(find.byType(CustomScrollView).first, const Offset(0, -510));
      await t.pumpAndSettle();
      final tile = find.text('Titre 9');
      final y = t.getTopLeft(tile).dy;
      await t.tap(tile);
      await t.pumpAndSettle();
      expect(find.text('Fiche'), findsOneWidget);
      router.pop();
      await t.pumpAndSettle();
      expect(t.getTopLeft(tile).dy, y);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      expect(find.text('Voir tout'), findsOneWidget);
    },
  );
  testWidgets('voir tout attend la fin de grille, puis réessaie la même page', (
    t,
  ) async {
    final repo = _Local();
    final visible = StreamController<Map<String, AnimeCard>>();
    addTearDown(visible.close);
    visible.add({'11': premium('11')});
    when(() => repo.watchNextEpisodes()).thenAnswer((_) => Stream.value([]));
    var requests = 0;
    when(() => repo.categoryPage('top_month', 2)).thenAnswer((_) async {
      if (++requests == 1) throw const FormatException();
      return (items: [premium('11')], hasNext: false);
    });
    await mount(
      t,
      const HomeScreen(),
      size: const Size(390, 750),
      overrides: [
        homeRepositoryProvider.overrideWithValue(repo),
        catalogRepositoryProvider.overrideWithValue(_Catalog()),
        browseIndexProvider.overrideWith((_) => visible.stream),
        homeRefreshProvider.overrideWith((_) async {}),
        heroItemsProvider.overrideWith((_) => []),
        continueWatchingProvider.overrideWith((_) => Stream.value([])),
        homeSectionsProvider.overrideWith(
          (_) => Stream.value([
            HomeSection(
              key: 'top_month',
              title: 'Top',
              items: [for (var i = 1; i <= 10; i++) premium('$i')],
            ),
          ]),
        ),
      ],
    );
    await t.tap(find.text('Voir tout'));
    await t.pumpAndSettle();
    expect(requests, 0);
    await t.fling(
      find.byType(CustomScrollView).first,
      const Offset(0, -2000),
      2000,
    );
    await t.pumpAndSettle();
    expect(requests, 1);
    await t.tap(find.text('Réessayer'));
    await t.pumpAndSettle();
    expect(requests, 2);
    await t.drag(find.byType(CustomScrollView).first, const Offset(0, -500));
    await t.pumpAndSettle();
    expect(find.text('Titre 11'), findsOneWidget);
    visible.add({});
    await t.pumpAndSettle();
    expect(find.text('Titre 11'), findsNothing);
  });
  testWidgets(
    'À suivre, top et sorties : ordre, date, badge, et grille voir tout',
    (t) async {
      final item = ContinueWatchingItem(
        animeId: 'anilist:172463',
        episodeId: 'anilist:172463:s1:e11',
        thumbnailUrl: 'demo://episode',
        animeTitle: 'À découvrir',
        seasonNumber: 1,
        episodeNumber: 11,
        progressSeconds: 0,
        updatedAt: DateTime.now(),
      );
      await mount(
        t,
        const HomeScreen(),
        size: const Size(1300, 1900),
        overrides: [
          homeRefreshProvider.overrideWith((_) async {}),
          heroItemsProvider.overrideWith((_) => []),
          continueWatchingProvider.overrideWith((_) => Stream.value([])),
          nextEpisodesProvider.overrideWith((_) => Stream.value([item])),
          catalogRepositoryProvider.overrideWithValue(_Catalog()),
          broadcastNumberingProvider.overrideWith(
            (_, id) async => (season: 3, episode: 11, absolute: 58),
          ),
          homeSectionsProvider.overrideWith(
            (_) => Stream.value([
              const HomeSection(key: 'top_month', title: 'Top', items: cards),
              const HomeSection(
                key: 'current_season',
                title: 'Saison',
                items: cards,
              ),
              HomeSection(
                key: 'latest_episodes',
                title: 'Sorties',
                items: [cards.first],
                episodeNumbers: const {'a': 11},
                airedAt: {'a': DateTime(2026, 1, 1, 15, 30)},
              ),
            ]),
          ),
          homeRepositoryProvider.overrideWithValue(_Repository()),
        ],
      );
      expect(find.byType(ContinueCard), findsOneWidget);
      expect(find.text('NOUVEAU'), findsOneWidget);
      expect(find.text('S03 · É11'), findsOneWidget);
      expect(find.textContaining('15:30'), findsOneWidget);
      final y = [
        'À suivre',
        'Pour toi',
        'Top',
        'Sorties',
        'Saison',
      ].map((s) => t.getTopLeft(find.text(s)).dy).toList();
      expect(y, orderedEquals(y.toList()..sort()));
      expect(find.text('Voir tout'), findsNWidgets(5));
      await t.tap(find.text('Voir tout').at(3));
      await t.pumpAndSettle();
      expect(find.text('ÉP. 11'), findsOneWidget);
      await t.pageBack();
      await t.pumpAndSettle();
      expect(find.text('À suivre'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets('dernier ajout : validation au survol du bon épisode', (t) async {
    String? watched;
    await mount(
      t,
      const HomeScreen(),
      overrides: [
        homeRepositoryProvider.overrideWithValue(_Repository()),
        catalogRepositoryProvider.overrideWithValue(_Catalog()),
        homeRefreshProvider.overrideWith((_) async {}),
        heroItemsProvider.overrideWith((_) => []),
        continueWatchingProvider.overrideWith((_) => Stream.value([])),
        markEpisodeWatchedProvider.overrideWithValue((item) async {
          watched = item.episodeId;
        }),
        homeSectionsProvider.overrideWith(
          (_) => Stream.value([
            HomeSection(
              key: 'latest_episodes',
              title: 'Sorties',
              items: [premium('anilist:1')],
              episodeNumbers: const {'anilist:1': 11},
              airedAt: {'anilist:1': DateTime.now()},
            ),
          ]),
        ),
      ],
    );
    final mark = find.byTooltip('Marquer comme vu');
    expect(mark, findsNothing);
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    addTearDown(mouse.removePointer);
    await mouse.moveTo(
      t.getCenter(find.text('ÉP. 11')) + const Offset(-40, 80),
    );
    await t.pumpAndSettle();
    expect(mark, findsOneWidget);
    await t.tap(mark);
    await t.pump();
    expect(watched, 'anilist:1:s1:e11');
    watched = null;
    await mouse.moveTo(Offset.zero);
    t.view.physicalSize = const Size(390, 844);
    await t.pumpAndSettle();
    expect(mark, findsNothing);
    await t.longPress(find.text('ÉP. 11'));
    await t.pumpAndSettle();
    expect(find.text('Lire depuis le début').hitTestable(), findsOneWidget);
    await t.tap(find.text('Marquer comme vu'));
    await t.pumpAndSettle();
    expect(watched, 'anilist:1:s1:e11');
  });
  test('notes sur dix, corrections historiques et absence de vote', () {
    expect(ratingLabel(8.823), '8.8');
    expect(ratingLabel(88), '8.8');
    expect(ratingLabel(10), '10.0');
    for (final invalid in [0.0, null, double.nan, -1.0, 101.0]) {
      expect(ratingLabel(invalid), isNull);
    }
  });
  testWidgets(
    'le titre visible récupère son résumé sans précharger toute la rotation',
    (t) async {
      final catalog = _Catalog();
      const empty = AnimeCard(
        id: 'missing',
        canonicalTitle: 'Nouvelle série',
        kind: 'tv',
        status: 'finished',
        bannerImageUrl: 'demo://missing',
      );
      when(() => catalog.getAnime('missing')).thenAnswer(
        (_) async => const Result.ok(
          Anime(
            id: 'missing',
            canonicalTitle: 'Nouvelle série',
            kind: 'tv',
            status: 'finished',
            episodes: [],
            synopsis: 'Texte de la fiche.',
          ),
        ),
      );
      await mount(
        t,
        ListView(
          children: [
            HeroCarousel(
              items: [empty, ...cards],
              onPlay: (_) {},
              onOpen: (_) {},
            ),
          ],
        ),
        overrides: [
          catalogRepositoryProvider.overrideWithValue(catalog),
          accountSessionProvider.overrideWithValue(_Session()),
        ],
      );
      expect(find.text('Texte de la fiche.'), findsOneWidget);
      verify(() => catalog.getAnime('missing')).called(1);
      verifyNoMoreInteractions(catalog);
    },
  );
  test('un rejet enregistré résiste au retour tardif du profil et au redémarrage hors ligne', () async {
    SharedPreferences.setMockInitialValues({});
    final catalog = _Catalog();
    final pending = Completer<Result<TasteSelection, AppFailure>>();
    when(catalog.getTaste).thenAnswer((_) => pending.future);
    final controller = HeroTasteController('compte-a', catalog);
    await Future<void>.delayed(Duration.zero);
    await controller.updateTaste(TasteSelection(disliked: [cards.last]));
    pending.complete(const Result.ok(TasteSelection()));
    await Future<void>.delayed(Duration.zero);
    controller.dispose();
    when(catalog.getTaste)
        .thenAnswer((_) async => Result.err(AppFailure.network('hors ligne')));
    final container = ProviderContainer(
      overrides: [
        heroTasteProvider.overrideWith(
          (_) => HeroTasteController('compte-a', catalog),
        ),
      ],
    );
    addTearDown(container.dispose);
    container.read(heroTasteProvider);
    await Future<void>.delayed(Duration.zero);
    expect(container.read(heroTasteProvider)?.disliked, {'b'});
  });

  test(
    'les tendances filtrées s’affichent avant la réponse du profil distant',
    () async {
      SharedPreferences.setMockInitialValues({
        'hero.taste.compte-b': <String>['-b'],
      });
      final catalog = _Catalog();
      final pending = Completer<Result<TasteSelection, AppFailure>>();
      when(catalog.getTaste).thenAnswer((_) => pending.future);
      final container = ProviderContainer(
        overrides: [
          heroTasteProvider.overrideWith(
            (_) => HeroTasteController('compte-b', catalog),
          ),
          homeSectionsProvider.overrideWith(
            (_) => Stream.value([
              HomeSection(
                key: 'top_month',
                title: 'Top',
                items: [premium('a'), premium('b')],
              ),
            ]),
          ),
          continueWatchingProvider.overrideWith((_) => Stream.value([])),
        ],
      );
      addTearDown(container.dispose);
      await container.read(homeSectionsProvider.future);
      final visible = <List<String>>[];
      container.listen(
        heroItemsProvider,
        (_, items) => visible.add(items.map((card) => card.id).toList()),
        fireImmediately: true,
      );
      await Future<void>.delayed(Duration.zero);
      await container.pump();
      expect(visible.expand((ids) => ids), isNot(contains('b')));
      expect(visible.last, ['a']);
      pending.complete(Result.ok(TasteSelection(disliked: [cards.first])));
      await Future<void>.delayed(Duration.zero);
      await container.pump();
      expect(visible.last, ['b']);
    },
  );
  testWidgets('style A : texte sans contour et pagination dans les 70 %', (
    t,
  ) async {
    final summary = 'Un long voyage à travers les nuages. ' * 14;
    final card = AnimeCard(
      id: 'c',
      canonicalTitle: 'Nuages',
      kind: 'tv',
      status: 'finished',
      bannerImageUrl: 'demo://nuages',
      averageScore: 9.1,
      durationMinutes: 24,
      synopsis: summary,
    );
    await mount(
      t,
      ListView(
        children: [
          HeroCarousel(items: [card, ...cards], onPlay: (_) {}, onOpen: (_) {}),
        ],
      ),
      size: const Size(1440, 900),
    );
    final image = t.getRect(find.byType(SmartImage));
    expect(image.height, closeTo(630, 1));
    expect(find.textContaining('24 min'), findsOneWidget);
    expect(
      find.bySemanticsLabel(RegExp(r'Note : 9\.1 sur 10')),
      findsOneWidget,
    );
    final title = t.widget<Text>(find.text('Nuages')).style!;
    expect(title.shadows, isNull);
    expect(title.fontSize, closeTo(59, 1));
    expect(
      t.getRect(find.text(summary)).left - image.left,
      closeTo(image.width * .04, 1),
    );
    expect(
      t.getSize(find.text(summary)).width,
      lessThanOrEqualTo(image.width * .38 + 1),
    );
    expect(t.widget<Text>(find.text(summary)).style!.height, 1.52);
    expect(find.text('1 / 3'), findsNothing);
    expect(find.byTooltip('Choisir une œuvre, 1 sur 3'), findsOneWidget);
    expect(
      t.getRect(find.byTooltip('Œuvre suivante')).bottom,
      lessThanOrEqualTo(image.bottom),
    );
  });

  test('les tendances passent avant les suggestions hors classement', () async {
    SharedPreferences.setMockInitialValues({
      'local.taste.$guestDatabaseFile': ['-7'],
    });
    final top = List.generate(8, (i) => premium('$i'));
    final container = ProviderContainer(
      overrides: [
        catalogRepositoryProvider.overrideWithValue(_Catalog()),
        homeSectionsProvider.overrideWith(
          (_) => Stream.value([
            HomeSection(
              key: 'for_you',
              title: 'Pour vous',
              items: [cards.last, top[2]],
            ),
            HomeSection(key: 'top_month', title: 'Top', items: top),
          ]),
        ),
        continueWatchingProvider.overrideWith((_) => Stream.value([])),
      ],
    );
    addTearDown(container.dispose);
    await container.read(homeSectionsProvider.future);
    final restored = Completer<HeroTaste>();
    container.listen(heroTasteProvider, (_, taste) {
      if (taste != null && !restored.isCompleted) restored.complete(taste);
    }, fireImmediately: true);
    expect((await restored.future).disliked, {'7'});
    final ids = container.read(heroItemsProvider).map((c) => c.id).toList();
    expect(ids.first, '2');
    expect(ids.toSet(), {'0', '1', '2', '3', '4', '5'});
    expect(ids, hasLength(6));
  });

  test('le carrousel autonome privilégie le fond UHD puis utilise le meilleur repli', () {
    final ranked = rankHeroItems(
      [
        HomeSection(
          key: 'top_month',
          title: 'Top',
          items: [
            premium('anilist:1', uhd: false),
            premium('anilist:2', logo: null),
          ],
        ),
      ],
      loved: const {},
      disliked: const {},
      watching: const {},
    );
    expect(ranked.map((c) => c.id), ['anilist:2', 'anilist:1']);
  });
  test('ni les affiches ni les fonds de résolution inconnue ne complètent le carrousel', () {
    final top = List.generate(
      7,
      (i) => AnimeCard(
        id: '$i',
        canonicalTitle: 'Titre $i',
        kind: 'tv',
        status: 'finished',
        coverImageUrl: 'demo://affiche/$i',
      ),
    );
    final result = rankHeroItems(
      [
        HomeSection(
          key: 'top_month',
          title: 'Top',
          items: [
            ...top,
            cards.last,
            premium('hd', uhd: false),
            premium('?', uhd: null),
            premium('time', minutes: 0),
            premium('score', score: 0),
            premium('logo', logo: null),
            premium('synopsis', synopsis: ' '),
          ],
        ),
        HomeSection(key: 'for_you', title: 'Pour vous', items: [cards.last]),
      ],
      loved: const {},
      disliked: {'1'},
      watching: const {},
    );
    expect(result, isEmpty);
  });

  test('les rejets restent exclus même sans bandeau et la reprise départage le top', () {
    final other = premium('c');
    final sections = [
      HomeSection(
        key: 'top_month',
        title: 'Top',
        items: [premium('a'), other, premium('b')],
      ),
      HomeSection(key: 'current_season', title: 'Saison', items: cards),
    ];
    final result = rankHeroItems(
      sections,
      loved: const {},
      disliked: {'b'},
      watching: {'c'},
    );
    expect(result.map((c) => c.id), ['c', 'a']);
    expect(
      rankHeroItems(
        sections,
        loved: {'c'},
        disliked: {'b'},
        watching: const {},
      ).first.id,
      'c',
    );
    expect(
      rankHeroItems(
        sections,
        loved: const {},
        disliked: {'b'},
        watching: const {},
      ).first.id,
      'a',
    );
  });

  for (final size in [
    const Size(320, 640),
    const Size(360, 720),
    const Size(1440, 1000),
  ]) {
    testWidgets('cadrage des affiches et commandes à 200 % : $size', (t) async {
      String? played, opened, added, undone;
      await mount(
        t,
        ListView(
          children: [
            HeroCarousel(
              items: size.width < 600 ? galleryCards : cards,
              onPlay: (c) => played = c.id,
              onOpen: (c) => opened = c.id,
            ),
          ],
        ),
        size: size,
        scale: 2,
        reduced: true,
        light: size.width >= 1000,
        overrides: [
          addToLibraryProvider.overrideWithValue((id) async {
            added = id;
            return Result.ok(
              LibraryChange(
                UserAnimeState(
                  animeId: id,
                  status: WatchStatus.planToWatch,
                  totalWatchTimeSeconds: 0,
                  episodesWatched: 0,
                  updatedAt: DateTime.utc(2025),
                ),
                undo: () async {
                  undone = id;
                  return const Result.ok(Unit.value);
                },
              ),
            );
          }),
        ],
      );
      expect(t.takeException(), isNull);
      final phone = size.width < 600;
      final first = phone ? galleryCards.first : cards.first;
      final poster = find.byWidgetPredicate(
        (w) => w is SmartImage && w.url == first.coverImageUrl,
      );
      expect(
        t.widget<SmartImage>(poster).fit,
        phone ? BoxFit.cover : BoxFit.contain,
      );
      if (phone) {
        for (final image in t.widgetList<SmartImage>(find.byType(SmartImage))) {
          for (final source in [const Size(500, 700), const Size(400, 800)]) {
            const card = Size(220, 330);
            final fitted = applyBoxFit(image.fit, source, card);
            expect(fitted.destination, card);
            expect(fitted.source.aspectRatio, closeTo(card.aspectRatio, .001));
          }
        }
      }
      final rect = t.getRect(poster);
      expect(rect.width / rect.height, closeTo(2 / 3, .01));
      final title = t.getRect(find.text(first.displayTitle));
      if (size.width < 600) {
        expect(rect.bottom, lessThanOrEqualTo(title.top));
      } else {
        expect(rect.left, greaterThanOrEqualTo(title.right));
      }
      for (final control in [
        find.text('Lire'),
        if (phone) poster else find.byIcon(Icons.info_outline_rounded),
        find.text(phone ? 'Ma liste' : 'Ajouter à ma liste'),
      ]) {
        await t.ensureVisible(control);
        await t.pumpAndSettle();
        await t.tap(control);
        await t.pumpAndSettle();
      }
      expect([played, opened, added], List.filled(3, first.id));
      await t.tap(find.text('Annuler'));
      await t.pumpAndSettle();
      expect(undone, first.id);
      if (phone) {
        expect(find.text('Ma liste'), findsOneWidget);
        await t.ensureVisible(poster);
        await t.pumpAndSettle();
        await t.drag(poster, const Offset(-150, 0));
        await t.pumpAndSettle();
        expect(find.text('Suzume'), findsOneWidget);
        expect(cover('fond'), findsNothing);
        return;
      }
      expect(find.text('Ajouter à ma liste'), findsOneWidget);
      final next = find.byTooltip('Œuvre suivante');
      await t.ensureVisible(next);
      await t.pumpAndSettle();
      expect(t.getSize(next).shortestSide, greaterThanOrEqualTo(48));
      await t.tap(next);
      await t.pumpAndSettle();
      expect(find.text(cards.last.displayTitle), findsOneWidget);
      expect(t.widget<LibraryAction>(find.byType(LibraryAction)).animeId, 'b');
      final banner = find.byWidgetPredicate(
        (w) => w is SmartImage && w.url == cards.last.bannerImageUrl,
      );
      expect(banner, findsOneWidget);
      final image = t.getRect(banner);
      expect(t.widget<SmartImage>(banner).fit, BoxFit.cover);
      for (final element in [
        find.text(cards.last.displayTitle),
        find.text(cards.last.synopsis!),
        find.text('Lire'),
        find.byType(LibraryAction),
        find.byTooltip('Œuvre suivante'),
      ]) {
        final bounds = t.getRect(element);
        expect(
          image.intersect(bounds),
          bounds,
          reason: '$element sur la bannière',
        );
      }
      final menu = find.byTooltip('Choisir une œuvre, 2 sur 2');
      await t.ensureVisible(menu);
      await t.pumpAndSettle();
      await t.tap(menu);
      await t.pumpAndSettle();
      await t.tap(
        find.widgetWithText(
          CheckedPopupMenuItem<String>,
          cards.first.displayTitle,
        ),
      );
      await t.pumpAndSettle();
      expect(find.byTooltip('Choisir une œuvre, 1 sur 2'), findsOneWidget);
    });
  }

  testWidgets('cadence personnalisée puis navigation manuelle sans rotation', (
    t,
  ) async {
    final enabled = ValueNotifier(true);
    addTearDown(enabled.dispose);
    await mount(
      t,
      ValueListenableBuilder(
        valueListenable: enabled,
        builder: (_, active, _) => ListView(
          children: [
            HeroCarousel(
              items: cards,
              onPlay: (_) {},
              onOpen: (_) {},
              interval: active ? const Duration(seconds: 15) : null,
            ),
          ],
        ),
      ),
    );
    await t.pump(Motion.carousel);
    expect(find.text(cards.first.displayTitle), findsOneWidget);
    await t.pump(const Duration(seconds: 6));
    await t.pumpAndSettle();
    expect(find.text(cards.last.displayTitle), findsOneWidget);
    enabled.value = false;
    await t.pumpAndSettle();
    await t.pump(const Duration(seconds: 16));
    expect(find.text(cards.last.displayTitle), findsOneWidget);
    expect(find.byTooltip('Suspendre le défilement'), findsNothing);
    await t.tap(find.byTooltip('Œuvre suivante'));
    await t.pumpAndSettle();
    expect(find.text(cards.first.displayTitle), findsOneWidget);
  });

  testWidgets('rotation, pause clavier et mouvement réduit', (t) async {
    final hero = ListView(
      children: [HeroCarousel(items: cards, onPlay: (_) {}, onOpen: (_) {})],
    );
    await mount(t, hero);
    await t.pump(Motion.carousel);
    await t.pumpAndSettle();
    expect(find.text(cards.last.displayTitle), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.pumpAndSettle();
    await t.pump(Motion.carousel);
    expect(find.text(cards.last.displayTitle), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await t.pumpAndSettle();
    expect(find.text(cards.first.displayTitle), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await mount(t, hero, reduced: true);
    await t.pump(Motion.carousel * 2);
    expect(find.text(cards.first.displayTitle), findsOneWidget);
  });

  testWidgets('changer d’œuvre garde l’annulation liée au premier titre', (
    t,
  ) async {
    String? undone;
    await mount(
      t,
      ListView(
        children: [HeroCarousel(items: cards, onPlay: (_) {}, onOpen: (_) {})],
      ),
      reduced: true,
      overrides: [
        addToLibraryProvider.overrideWithValue(
          (id) async => Result.ok(
            LibraryChange(
              UserAnimeState(
                animeId: id,
                status: WatchStatus.planToWatch,
                totalWatchTimeSeconds: 0,
                episodesWatched: 0,
                updatedAt: DateTime.utc(2025),
              ),
              undo: () async {
                undone = id;
                return const Result.ok(Unit.value);
              },
            ),
          ),
        ),
      ],
    );
    await t.tap(find.text('Ajouter à ma liste'));
    await t.pumpAndSettle();
    expect(find.text('À voir'), findsOneWidget);
    await t.tap(find.byTooltip('Œuvre suivante'));
    await t.pumpAndSettle();
    expect(find.text(cards.last.displayTitle), findsOneWidget);
    expect(find.text('Ajouter à ma liste'), findsOneWidget);
    await t.tap(find.text('Annuler'));
    await t.pumpAndSettle();
    expect(undone, cards.first.id);
    expect(find.text(cards.last.displayTitle), findsOneWidget);
  });

  testWidgets(
    'reprendre au clavier, ouvrir la fiche et marquer vu au toucher',
    (t) async {
      final item = ContinueWatchingItem(
        animeId: 'a',
        episodeId: 'ep',
        animeTitle: 'Clair de lune',
        seasonNumber: 1,
        episodeNumber: 2,
        progressSeconds: 30,
        durationSeconds: 1400,
        updatedAt: DateTime.utc(2025),
      );
      final actions = <String>[];
      await mount(
        t,
        ListView(
          children: [
            ContinueWatchingRail(
              items: [item],
              onResume: (i) => actions.add('reprise:${i.episodeId}'),
              onOpenAnime: (i) => actions.add('fiche:${i.animeId}'),
              onMarkWatched: (i) => actions.add('vu:${i.episodeId}'),
            ),
          ],
        ),
        size: const Size(360, 720),
        overrides: [
          continueWatchingProvider.overrideWith((_) => Stream.value([item])),
        ],
      );
      await t.longPressAt(t.getCenter(find.byType(SmartImage)));
      await t.pumpAndSettle();
      final command = find.text('Marquer comme vu');
      for (final name in [
        'Reprendre',
        'Lire depuis le début',
        'Marquer comme vu',
      ]) {
        final row = find
            .ancestor(
              of: find.text(name),
              matching: find.byType(AnimatedContainer),
            )
            .first;
        expect(t.getSize(row).height, greaterThanOrEqualTo(48));
      }
      await t.tap(command);
      await t.pumpAndSettle();
      expect(actions, ['vu:ep']);
      actions.clear();
      final mark = find.byTooltip('Marquer comme vu');
      expect(mark, findsNothing);
      expect(find.byIcon(Icons.play_arrow_rounded), findsNothing);
      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(t.getCenter(find.byType(SmartImage)));
      await t.pumpAndSettle();
      expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);
      await mouse.moveTo(t.getCenter(mark));
      await t.pumpAndSettle();
      expect(t.getSize(mark).shortestSide, greaterThanOrEqualTo(48));
      await t.tap(mark);
      await mouse.moveTo(Offset.zero);
      await t.pumpAndSettle();
      expect(mark, findsNothing);
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pumpAndSettle();
      await t.tap(find.text(item.animeTitle));
      expect(actions, ['vu:ep', 'reprise:ep', 'fiche:a']);
    },
  );

  testWidgets(
    'premier chargement, erreur réseau, nouvel essai puis catalogue vide',
    (t) async {
      final repo = _Repository();
      final first = Completer<Result<List<HomeSection>, AppFailure>>();
      when(repo.refreshHome).thenAnswer((_) => first.future);
      when(repo.watchHomeSections).thenAnswer(
        (_) => Stream.value([
          const HomeSection(key: 'top_month', title: 'Top du mois'),
        ]),
      );
      when(repo.watchContinueWatching).thenAnswer((_) => Stream.value([]));
      await mount(
        t,
        const HomeScreen(),
        size: const Size(360, 540),
        scale: 2,
        overrides: [
          homeRepositoryProvider.overrideWithValue(repo),
          catalogRepositoryProvider.overrideWithValue(_Catalog()),
        ],
      );
      expect(find.text('Premier chargement du catalogue…'), findsOneWidget);
      expect(find.text('Réessayer'), findsNothing);
      first.complete(Result.err(AppFailure.network('Hors ligne')));
      await t.pumpAndSettle();
      expect(find.text('Catalogue indisponible'), findsOneWidget);
      when(repo.refreshHome).thenAnswer((_) async => const Result.ok([]));
      await t.ensureVisible(find.text('Réessayer'));
      await t.pumpAndSettle();
      await t.tap(find.text('Réessayer'));
      await t.pumpAndSettle();
      expect(find.text('Le catalogue est vide'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'le cache et la reprise restent accessibles hors ligne à 360 px',
    (t) async {
      var attempts = 0;
      final item = ContinueWatchingItem(
        animeId: 'a',
        episodeId: 'ep',
        animeTitle: cards.first.displayTitle,
        seasonNumber: 1,
        episodeNumber: 2,
        progressSeconds: 30,
        durationSeconds: 1400,
        updatedAt: DateTime.utc(2025),
      );
      await mount(
        t,
        const HomeScreen(),
        size: const Size(360, 720),
        scale: 2,
        reduced: true,
        overrides: [
          homeRepositoryProvider.overrideWithValue(_Repository()),
          catalogRepositoryProvider.overrideWithValue(_Catalog()),
          homeRefreshProvider.overrideWith((ref) async {
            if (++attempts == 1) throw AppFailure.network('Hors ligne');
          }),
          homeSectionsProvider.overrideWith(
            (ref) => Stream.value([
              const HomeSection(
                key: 'top_month',
                title: 'Les œuvres les plus regardées',
                items: cards,
              ),
            ]),
          ),
          continueWatchingProvider.overrideWith((ref) => Stream.value([item])),
        ],
      );
      await t.scrollUntilVisible(
        find.text('Réessayer'),
        150,
        scrollable: find.byType(Scrollable).first,
        maxScrolls: 12,
      );
      await t.pumpAndSettle();
      await t.tap(find.text('Réessayer'));
      await t.pumpAndSettle();
      expect(attempts, 2);
      expect(find.text('Réessayer'), findsNothing);
      await t.scrollUntilVisible(
        find.text('Continuer à regarder'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      await t.scrollUntilVisible(
        find.text('Les œuvres les plus regardées'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.text('Catalogue indisponible'), findsNothing);
    },
  );
}
