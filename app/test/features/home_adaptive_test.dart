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
import 'package:anima/features/catalog/widgets/library_action.dart';
import 'package:anima/features/home/home_controller.dart';
import 'package:anima/features/home/home_screen.dart';
import 'package:anima/features/home/widgets/hero_carousel.dart';
import 'package:anima/features/home/widgets/continue_watching_rail.dart';
import 'package:anima/features/search/browse_index.dart';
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
  final router = child is HomeScreen ? _homeRouter() : null;
  if (router != null) addTearDown(router.dispose);
  await t.pumpWidget(
    ProviderScope(
      overrides: [
        animeStateProvider.overrideWith((ref, id) => Stream.value(null)),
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

GoRouter _homeRouter() => GoRouter(
  initialLocation: '/home',
  routes: [
    ShellRoute(
      builder: (_, state, child) => Scaffold(body: child),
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
        'Top',
        'Sorties',
        'Saison',
      ].map((s) => t.getTopLeft(find.text(s)).dy).toList();
      expect(y, orderedEquals(y.toList()..sort()));
      expect(find.text('Voir tout'), findsNWidgets(4));
      await t.tap(find.text('Voir tout').at(2));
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
    testWidgets('affiche entière et commandes à 200 % : $size', (t) async {
      String? played, opened, added, undone;
      await mount(
        t,
        ListView(
          children: [
            HeroCarousel(
              items: cards,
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
      final poster = find.byWidgetPredicate(
        (w) =>
            w is SmartImage &&
            w.url == cards.first.coverImageUrl &&
            w.fit == BoxFit.contain,
      );
      final rect = t.getRect(poster);
      expect(rect.width / rect.height, closeTo(2 / 3, .01));
      final title = t.getRect(find.text(cards.first.displayTitle));
      if (size.width < 600) {
        expect(rect.bottom, lessThanOrEqualTo(title.top));
      } else {
        expect(rect.left, greaterThanOrEqualTo(title.right));
      }
      for (final control in [
        find.text('Lire'),
        find.byIcon(Icons.info_outline_rounded),
        find.text('Ajouter à ma liste'),
      ]) {
        await t.ensureVisible(control);
        await t.pumpAndSettle();
        await t.tap(control);
        await t.pumpAndSettle();
      }
      expect([played, opened, added], ['a', 'a', 'a']);
      await t.tap(find.text('Annuler'));
      await t.pumpAndSettle();
      expect(undone, 'a');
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
      );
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
        overrides: [homeRepositoryProvider.overrideWithValue(repo)],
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
