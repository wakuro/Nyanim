import 'dart:async';

import 'package:anima/core/di/providers.dart';
import 'package:anima/core/result.dart';
import 'package:anima/core/theme/app_theme.dart';
import 'package:anima/core/theme/appearance_controller.dart';
import 'package:anima/domain/repositories/auth_repository.dart';
import 'package:anima/domain/repositories/catalog_repository.dart';
import 'package:anima/domain/entities/simulcast_entry.dart';
import 'package:anima/domain/entities/user.dart';
import 'package:anima/domain/repositories/settings_repository.dart';
import 'package:anima/domain/entities/anime.dart';
import 'package:anima/features/search/browse_index.dart';
import 'package:anima/features/catalog/catalog_controller.dart';
import 'package:anima/features/catalog/menus/anime_menu.dart';
import 'package:anima/features/home/widgets/hero_carousel.dart';
import 'package:anima/features/settings/playback_settings_dialog.dart';
import 'package:anima/features/simulcast/simulcast_screen.dart';
import 'package:anima/features/sync/sync_scheduler.dart';
import 'package:anima/features/sync/sync_status.dart';
import 'package:anima/shared/widgets/app_shell.dart';
import 'package:anima/shared/widgets/brand_mark.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

class _Settings extends Fake implements SettingsRepository {
  int reads = 0;
  @override
  Future<Result<Preferences, AppFailure>> getPreferences() async {
    reads++;
    return const Result.ok(Preferences(preferredLangs: ['vf']));
  }
}

class _Catalog extends Fake implements CatalogRepository {
  int reads = 0;
  final pending = Completer<Result<List<SimulcastEntry>, AppFailure>>();

  @override
  Future<Result<List<SimulcastEntry>, AppFailure>> getSimulcast() {
    reads++;
    return pending.future;
  }
}

class _Poster extends OneFrameImageStreamCompleter {
  _Poster() : super(Completer<ImageInfo>().future);

  int listeners = 0;
  @override
  void addListener(ImageStreamListener listener) {
    listeners++;
    super.addListener(listener);
  }
}

class _Auth extends Fake implements AuthRepository {
  int logouts = 0;

  @override
  Future<Result<Unit, AppFailure>> logout() async {
    logouts++;
    return const Result.ok(Unit.value);
  }
}

class _Scheduler extends Fake implements SyncScheduler {
  final done = Completer<void>();
  int attempts = 0;

  @override
  Future<void> maintenant() {
    attempts++;
    return done.future;
  }
}

void main() {
  late _Auth auth;
  late StreamController<SyncStatus> sync;
  late GoRouter router;
  late _Scheduler scheduler;

  Future<void> shell(
    WidgetTester tester, {
    double width = 1440,
    double scale = 1,
    String location = '/browse?g=Science%20fiction',
    ThemeData? theme,
    Widget content = const SizedBox.shrink(),
    _Catalog? catalog,
    bool guest = false,
    Map<String, AnimeCard> Function()? localCards,
    List<Override> overrides = const [],
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, 720);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    auth = _Auth();
    scheduler = _Scheduler();
    sync = StreamController<SyncStatus>.broadcast();
    addTearDown(sync.close);
    router = GoRouter(
      initialLocation: location,
      routes: [
        ShellRoute(
          builder: (_, _, child) => AppShell(child: child),
          routes: [
            for (final path in [
              '/home',
              '/simulcast',
              '/browse',
              '/library',
              '/profile',
              '/catalog/:id',
              '/settings',
            ])
              GoRoute(
                path: path,
                builder: (_, _) => path == '/simulcast' && catalog != null
                    ? const SimulcastScreen()
                    : content,
              ),
          ],
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          localOnlyProvider.overrideWithValue(guest),
          authRepositoryProvider.overrideWithValue(auth),
          catalogRepositoryProvider.overrideWithValue(catalog ?? _Catalog()),
          syncSchedulerProvider.overrideWithValue(scheduler),
          syncStatusProvider.overrideWith((_) => sync.stream),
          menuStatesProvider.overrideWith((_) => Stream.value({})),
          browseIndexProvider.overrideWith(
            (_) => Stream.value(localCards?.call() ?? const {}),
          ),
          ...overrides,
        ],
        child: MaterialApp.router(
          routerConfig: router,
          theme: theme ?? AppTheme.dark(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'en invité, un clic sur l’avatar ouvre directement le profil local',
    (tester) async {
      await shell(tester, guest: true);
      await tester.tap(find.byIcon(Icons.person_rounded));
      await tester.pumpAndSettle();
      expect(router.state.uri.path, '/profile');
      expect(find.byType(MenuItemButton), findsNothing);
    },
  );

  Future<void> logout(WidgetTester tester) async {
    await tester.tap(find.byTooltip('Compte'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Se déconnecter'));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'un invité prépare la recherche dès l’accueil, avant la première frappe',
    (t) async {
      var reads = 0;
      await shell(
        t,
        width: 390,
        guest: true,
        location: '/home',
        localCards: () {
          reads++;
          return const {};
        },
      );
      expect(reads, 1);
      router.go('/library');
      await t.pumpAndSettle();
      expect(reads, 1);
    },
  );

  testWidgets(
    'sur téléphone en invité, le Planning réutilise le préchargement de l’accueil',
    (t) async {
      final catalog = _Catalog();
      await shell(
        t,
        width: 390,
        guest: true,
        location: '/home',
        catalog: catalog,
      );
      expect(catalog.reads, 1);
      catalog.pending.complete(
        Result.ok([
          SimulcastEntry(
            airsAt: DateTime.now(),
            anime: const AnimeCard(
              id: 'a',
              canonicalTitle: 'Sortie du jour',
              kind: 'tv',
              status: 'releasing',
            ),
          ),
        ]),
      );
      await t.pump();
      router.go('/simulcast');
      await t.pump();
      expect(find.text('Sortie du jour', skipOffstage: false), findsOneWidget);
      expect(catalog.reads, 1);
    },
  );

  testWidgets(
    'prépare Simulcast après connexion et partage la requête avec la grille, même après réouverture',
    (t) async {
      final catalog = _Catalog();
      await shell(
        t,
        catalog: catalog,
        overrides: [
          authStateProvider.overrideWithValue(true),
          settingsRepositoryProvider.overrideWithValue(_Settings()),
        ],
      );
      expect(catalog.reads, 1);
      router.go('/simulcast');
      await t.pumpAndSettle();
      expect(catalog.reads, 1);
      expect(find.text('Chargement du planning…'), findsOneWidget);
      catalog.pending.complete(
        Result.ok([
          SimulcastEntry(
            airsAt: DateTime.now(),
            anime: const AnimeCard(
              id: 'a',
              canonicalTitle: 'Série',
              kind: 'tv',
              status: 'releasing',
            ),
          ),
        ]),
      );
      await t.pumpAndSettle();
      expect(find.text('Série'), findsOneWidget);
      router.go('/catalog/a');
      await t.pumpAndSettle();
      expect(find.byType(SimulcastScreen, skipOffstage: false), findsNothing);
      router.go('/simulcast');
      await t.pump();
      // Au premier rendu, le Navigator mesure la nouvelle route hors scène.
      expect(find.byType(SimulcastScreen, skipOffstage: false), findsOneWidget);
      expect(find.text('Série', skipOffstage: false), findsOneWidget);
      expect(
        find.text('Chargement du planning…', skipOffstage: false),
        findsNothing,
      );
      await t.pumpAndSettle();
      expect(catalog.reads, 1);
    },
  );

  testWidgets(
    'précharge uniquement les premières affiches du jour dans le format de la grille',
    (t) async {
      final catalog = _Catalog();
      final now = DateTime.now();
      final posters = <int, _Poster>{};
      String url(int i) => 'https://test.invalid/$i.jpg';
      for (var i = 0; i <= 20; i++) {
        final key = await ResizeImage(
          CachedNetworkImageProvider(url(i), maxWidth: 92),
          width: 92,
        ).obtainKey(ImageConfiguration.empty);
        final poster = posters[i] = _Poster();
        imageCache.putIfAbsent(key, () => poster);
        addTearDown(() => imageCache.evict(key));
      }
      catalog.pending.complete(
        Result.ok([
          for (var i = 20; i >= 0; i--)
            SimulcastEntry(
              airsAt: DateTime(
                now.year,
                now.month,
                now.day + (i == 0 ? 1 : 0),
                i,
              ),
              anime: AnimeCard(
                id: '$i',
                canonicalTitle: 'Série $i',
                kind: 'tv',
                status: 'releasing',
                coverImageUrl: url(i),
              ),
            ),
        ]),
      );
      await shell(
        t,
        catalog: catalog,
        overrides: [
          authStateProvider.overrideWithValue(true),
          settingsRepositoryProvider.overrideWithValue(_Settings()),
        ],
      );
      expect(find.byType(SimulcastScreen), findsNothing);
      // Un premier abonnement par le cache lui-même, le second par le préchargement.
      final requested = posters.keys
          .where((i) => posters[i]!.listeners > 1)
          .toList();
      expect(requested.length, inInclusiveRange(2, 5));
      expect(requested, [for (var i = 1; i <= requested.length; i++) i]);
    },
  );

  testWidgets(
    'la navigation prépare les titres locaux avant la première recherche',
    (t) async {
      var reads = 0;
      await shell(
        t,
        overrides: [
          authStateProvider.overrideWithValue(true),
          settingsRepositoryProvider.overrideWithValue(_Settings()),
        ],
        localCards: () {
          reads++;
          return const {
            'a': AnimeCard(
              id: 'a',
              canonicalTitle: 'Pokémon',
              kind: 'tv',
              status: 'finished',
            ),
          };
        },
      );
      expect(reads, 1);
      await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.keyK);
      await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), 'poke');
      await t.pump();
      expect(find.text('Pokémon'), findsOneWidget);
      expect(reads, 1);
    },
  );

  testWidgets(
    'Lecture est prête au premier clic depuis la navigation connectée',
    (t) async {
      final settings = _Settings();
      await shell(
        t,
        overrides: [
          authStateProvider.overrideWithValue(true),
          settingsRepositoryProvider.overrideWithValue(settings),
        ],
        content: Builder(
          builder: (context) => Center(
            child: TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => const PlaybackSettingsDialog(),
              ),
              child: const Text('Lecture'),
            ),
          ),
        ),
      );
      expect(settings.reads, 1);
      await t.tap(find.text('Lecture'));
      await t.pump();
      expect(
        t.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'VF')).selected,
        isTrue,
      );
      expect(settings.reads, 1);
    },
  );

  testWidgets(
    'Genres reste sélectionné et les liens répondent à Tab, Entrée et Espace',
    (tester) async {
      await shell(tester);
      expect(
        tester.getSemantics(find.text('Genres')),
        isSemantics(
          label: 'Genres',
          isButton: true,
          isSelected: true,
          isFocusable: true,
          hasTapAction: true,
        ),
      );
      for (final key in [LogicalKeyboardKey.tab, LogicalKeyboardKey.tab]) {
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
      }
      expect(
        tester.getSemantics(find.text('Accueil')),
        isSemantics(isFocused: true, isSelected: false),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(router.state.uri.path, '/home');
      expect(
        tester.getSemantics(find.text('Accueil')),
        isSemantics(isFocused: true, isSelected: true),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(router.state.uri.path, '/simulcast');
      expect(
        tester.getSemantics(find.text('Simulcast')),
        isSemantics(isSelected: true),
      );
    },
  );

  testWidgets(
    'Tab sort du contenu et rejoint la barre du navigateur imbriqué',
    (tester) async {
      await shell(
        tester,
        content: Center(
          child: TextButton(onPressed: () {}, child: const Text('Contenu')),
        ),
      );
      for (var i = 0; i < 3; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
      }
      expect(
        tester.getSemantics(find.text('Accueil')),
        isSemantics(isFocused: true),
      );
    },
  );

  testWidgets(
    'à 360 px les quatre onglets restent au-dessus de la zone système',
    (tester) async {
      tester.view.padding = const FakeViewPadding(top: 39, bottom: 32);
      addTearDown(tester.view.resetPadding);
      await shell(tester, width: 360, location: '/home', guest: true);
      expect(
        find.descendant(
          of: find.byTooltip('Profil local'),
          matching: find.byIcon(Icons.person_rounded),
        ),
        findsOneWidget,
      );
      expect(tester.getTopLeft(find.text('Nyanim')).dy, greaterThan(39));
      for (final (label, route) in [
        ('Accueil', '/home'),
        ('Explorer', '/browse'),
        ('Planning', '/simulcast'),
        ('Bibliothèque', '/library'),
      ]) {
        final tab = find.text(label).hitTestable();
        expect(tester.getBottomLeft(tab).dy, inInclusiveRange(620, 688));
        await tester.tap(tab);
        await tester.pumpAndSettle();
        expect(router.state.uri.path, route);
      }
      expect(
        find.bySemanticsLabel('Navigation : Ma bibliothèque'),
        findsOneWidget,
      );
      expect(find.text('Ma bibliothèque'), findsNothing);
      expect(find.byTooltip('Navigation : Ma bibliothèque'), findsOneWidget);
      expect(find.text('Nyanim'), findsNothing);
      await tester.tap(find.text('Accueil'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Profil local'));
      await tester.pumpAndSettle();
      expect(router.state.uri.path, '/profile');
    },
  );

  testWidgets('Android revient aux onglets précédents puis à l’accueil', (
    t,
  ) async {
    await shell(t, width: 390, location: '/home', guest: true);
    for (final label in ['Explorer', 'Planning', 'Planning']) {
      await t.tap(find.text(label));
      await t.pumpAndSettle();
    }
    for (final path in ['/browse', '/home']) {
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(router.state.uri.path, path);
    }
    expect(router.canPop(), isFalse);
    expect(await router.routerDelegate.popRoute(), isFalse);
  });

  testWidgets('Android retrouve l’accueil depuis le profil et un lien direct', (
    t,
  ) async {
    await shell(t, width: 390, location: '/home', guest: true);
    await t.tap(find.byTooltip('Profil local'));
    await t.pumpAndSettle();
    expect(router.canPop(), isTrue);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(router.state.uri.path, '/home');
    router.go('/catalog/a');
    await t.pumpAndSettle();
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(router.state.uri.path, '/home');
  });

  testWidgets(
    'balayage des onglets dans les deux sens, sans boucle ni doublon',
    (t) async {
      await shell(t, width: 390, location: '/home', guest: true);
      for (final (dx, path) in [
        (170, '/home'),
        (-30, '/home'),
        (-170, '/browse'),
        (-170, '/simulcast'),
        (-170, '/library'),
        (-170, '/library'),
        (170, '/simulcast'),
        (170, '/browse'),
        (170, '/home'),
      ]) {
        await t.dragFrom(const Offset(195, 300), Offset(dx.toDouble(), 0));
        await t.pumpAndSettle();
        expect(router.state.uri.path, path);
      }
      expect(router.canPop(), isFalse);
    },
  );

  testWidgets(
    'la galerie, les rails et le défilement vertical gardent leurs gestes',
    (t) async {
      final rail = ScrollController();
      addTearDown(rail.dispose);
      await shell(
        t,
        width: 390,
        location: '/home',
        guest: true,
        overrides: [
          animeStateProvider.overrideWith((_, _) => Stream.value(null)),
        ],
        content: ListView(
          children: [
            HeroCarousel(
              interval: null,
              items: [
                for (final id in ['Aube', 'Été'])
                  AnimeCard(
                    id: id,
                    canonicalTitle: id,
                    kind: 'tv',
                    status: 'finished',
                  ),
              ],
              onOpen: (_) {},
              onPlay: (_) {},
            ),
            SizedBox(
              height: 80,
              child: ListView(
                controller: rail,
                scrollDirection: Axis.horizontal,
                children: const [SizedBox(width: 900)],
              ),
            ),
            const SizedBox(height: 600),
          ],
        ),
      );
      await t.dragFrom(const Offset(260, 180), const Offset(-170, 0));
      await t.pumpAndSettle();
      expect(find.text('Été'), findsOneWidget);
      expect(router.state.uri.path, '/home');
      await t.drag(find.byType(ListView).last, const Offset(-170, 0));
      await t.pumpAndSettle();
      expect(rail.offset, greaterThan(0));
      await t.dragFrom(const Offset(220, 400), const Offset(-20, -180));
      await t.pumpAndSettle();
      expect(router.state.uri.path, '/home');
    },
  );

  testWidgets('aucun balayage d’onglet sur bureau ou fiche', (t) async {
    await shell(t, location: '/browse');
    await t.dragFrom(const Offset(250, 300), const Offset(-180, 0));
    await t.pumpAndSettle();
    expect(router.state.uri.path, '/browse');
    t.view.physicalSize = const Size(390, 720);
    router.push<void>('/catalog/a');
    await t.pumpAndSettle();
    await t.dragFrom(const Offset(250, 300), const Offset(-180, 0));
    await t.pumpAndSettle();
    expect(router.state.uri.path, '/catalog/a');
  });

  testWidgets('la fiche portrait occupe aussi les zones des deux barres', (
    tester,
  ) async {
    tester.view.padding = const FakeViewPadding(top: 44, bottom: 30);
    addTearDown(tester.view.resetPadding);
    await shell(
      tester,
      width: 390,
      location: '/catalog/a',
      content: const ColoredBox(color: Colors.red, key: Key('cover')),
    );
    expect(find.text('Nyanim'), findsNothing);
    expect(find.text('Accueil'), findsNothing);
    expect(
      tester.getRect(find.byKey(const Key('cover'))),
      const Rect.fromLTWH(0, 0, 390, 720),
    );
  });

  testWidgets('à 480 px la bibliothèque est nommée sans troncature', (
    tester,
  ) async {
    await shell(tester, width: 480, location: '/library');
    expect(find.text('Bibliothèque'), findsOneWidget);
    expect(
      find.bySemanticsLabel('Navigation : Ma bibliothèque'),
      findsOneWidget,
    );
  });

  testWidgets('à 200 % les onglets gardent un espace entre les libellés', (
    tester,
  ) async {
    await shell(tester, width: 320, scale: 2, guest: true, location: '/home');
    final labels = ['Accueil', 'Explorer', 'Planning', 'Bibliothèque'];
    for (var i = 1; i < labels.length; i++) {
      expect(
        tester.getTopLeft(find.text(labels[i])).dx -
            tester.getTopRight(find.text(labels[i - 1])).dx,
        greaterThanOrEqualTo(8),
      );
    }
    expect(tester.getSize(find.text('Nyanim')).height, lessThanOrEqualTo(38));
  });

  testWidgets('le bureau garde la marque et le nom', (tester) async {
    await shell(tester, width: 1280);
    expect(find.byType(BrandMark), findsOneWidget);
    expect(find.text('Nyanim'), findsOneWidget);
    expect(find.text('Ma bibliothèque'), findsOneWidget);
    tester.view.physicalSize = const Size(320, 720);
    await tester.pump();
    expect(tester.takeException(), isNull);
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Navigation : Explorer'), findsOneWidget);
  });

  testWidgets(
    'sur ordinateur la recherche est nommée et ⌘, ouvre les paramètres',
    (tester) async {
      await shell(tester, width: 1280);
      expect(find.text('Rechercher'), findsOneWidget);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.comma);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();
      expect(router.state.uri.path, '/settings');
    },
  );

  testWidgets('le menu compact se parcourt au clavier', (tester) async {
    await shell(tester, width: 680);
    for (final key in [
      LogicalKeyboardKey.tab,
      LogicalKeyboardKey.tab,
      LogicalKeyboardKey.enter,
    ]) {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }
    expect(find.widgetWithText(MenuItemButton, 'Accueil'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(router.state.uri.path, '/home');
  });

  testWidgets('Réessayer utilise une seule tentative et suit la reprise', (
    tester,
  ) async {
    await shell(tester, width: 320, location: '/home');
    sync.add(
      const SyncStatus(
        pending: 0,
        health: SyncHealth.unavailable,
        reason: 'Serveur injoignable.',
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel(RegExp('Serveur injoignable')));
    await tester.pumpAndSettle();
    final retry = find.text('Réessayer');
    expect(retry, findsOneWidget);
    await tester.tap(retry);
    await tester.tap(retry);
    await tester.pump();
    expect(scheduler.attempts, 1);
    expect(find.text('Nouvelle tentative…'), findsOneWidget);
    scheduler.done.complete();
    sync.add(const SyncStatus(pending: 0, health: SyncHealth.idle));
    await tester.pumpAndSettle();
    expect(find.text('Aucune modification en attente'), findsOneWidget);
    expect(retry, findsNothing);
    expect(scheduler.attempts, 1);
  });

  testWidgets(
    'la fiche garde Accueil sélectionné, sans confondre les préfixes',
    (tester) async {
      await shell(tester, location: '/catalog/123?source=rail');
      expect(
        tester.getSemantics(find.text('Accueil')),
        isSemantics(isSelected: true),
      );
      expect(navCategories.first.isActive('/catalogue'), isFalse);
    },
  );

  testWidgets(
    'à 320 px les onglets donnent accès aux quatre destinations et à la synchro',
    (tester) async {
      await shell(tester, width: 320, location: '/home');
      sync.add(const SyncStatus(pending: 12345, health: SyncHealth.stalled));
      await tester.pumpAndSettle();
      final status = find.bySemanticsLabel(
        RegExp('12345 modifications bloquées'),
      );
      expect(status.hitTestable(), findsOneWidget);
      expect(
        tester.getSemantics(status),
        isSemantics(isButton: true, isFocusable: true, hasTapAction: true),
      );
      await tester.tap(status);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('12345 modifications bloquées'),
        findsOneWidget,
      );
      await tester.tap(find.text('Fermer'));
      await tester.pumpAndSettle();
      for (final label in ['Accueil', 'Explorer', 'Planning', 'Bibliothèque']) {
        expect(find.text(label).hitTestable(), findsOneWidget);
      }
      expect(
        tester.getSemantics(find.bySemanticsLabel('Navigation : Accueil')),
        isSemantics(isSelected: true),
      );
      await tester.tap(find.text('Bibliothèque'));
      await tester.pumpAndSettle();
      expect(router.state.uri.path, '/library');
      expect(tester.takeException(), isNull);
    },
  );

  for (final palette in ColorPalette.values) {
    testWidgets(
      '${palette.label} : petit écran à 200 %, état en lecture puis indisponible',
      (tester) async {
        await shell(
          tester,
          width: 320,
          scale: 2,
          location: '/home',
          theme: AppTheme.light(seed: palette.seed),
        );
        expect(find.bySemanticsLabel(RegExp('Vérification')), findsOneWidget);
        sync.add(const SyncStatus(pending: 0, health: SyncHealth.idle));
        await tester.pumpAndSettle();
        expect(
          find.bySemanticsLabel(RegExp('Aucune modification en attente')),
          findsOneWidget,
        );
        sync.addError(StateError('erreur interne'));
        await tester.pumpAndSettle();
        expect(find.bySemanticsLabel(RegExp('indisponible')), findsOneWidget);
        expect(
          find.bySemanticsLabel(RegExp('Aucune modification en attente')),
          findsNothing,
        );
        await tester.tap(find.bySemanticsLabel('Navigation : Ma bibliothèque'));
        await tester.pumpAndSettle();
        expect(router.state.uri.path, '/library');
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'avant de quitter, on peut conserver la session ou confirmer l’envoi différé',
    (tester) async {
      await shell(tester, width: 320, location: '/home');
      sync.add(const SyncStatus(pending: 2, health: SyncHealth.sending));
      await tester.pumpAndSettle();
      await logout(tester);
      expect(auth.logouts, 0);
      expect(find.textContaining('2 modifications'), findsOneWidget);
      expect(find.textContaining('sur cet appareil'), findsOneWidget);
      expect(
        find.textContaining('prochaine connexion au même compte'),
        findsOneWidget,
      );
      await tester.tap(find.text('Annuler'));
      await tester.pumpAndSettle();
      expect(auth.logouts, 0);
      await logout(tester);
      await tester.tap(find.text('Se déconnecter'));
      await tester.pumpAndSettle();
      expect(auth.logouts, 1);
    },
  );

  testWidgets(
    'une lecture en erreur demande confirmation sans inventer de nombre',
    (tester) async {
      await shell(tester);
      sync.addError(StateError('erreur interne'));
      await tester.pumpAndSettle();
      await logout(tester);
      expect(auth.logouts, 0);
      expect(find.textContaining('Impossible de vérifier'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(auth.logouts, 0);
    },
  );

  testWidgets('une file vide permet de quitter directement', (tester) async {
    await shell(tester);
    sync.add(const SyncStatus(pending: 0, health: SyncHealth.idle));
    await tester.pumpAndSettle();
    await logout(tester);
    expect(auth.logouts, 1);
  });
}
