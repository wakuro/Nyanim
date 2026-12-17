/// La semaine du planning tient à l'écran, sans rien à faire défiler.
///
/// Les sept jours vivaient dans un rail horizontal : savoir ce qui passait
/// vendredi demandait de le faire glisser, et rien à l'écran ne disait qu'il
/// y avait quelque chose au-delà du bord. Un planning qu'on doit explorer
/// pour le lire n'est plus un planning.
///
/// Ils ont ensuite tenu dans sept colonnes — visibles, mais illisibles :
/// un septième de la largeur ne laisse la place ni à une affiche ni à un
/// titre. Le rail vertical rend les deux, et ces mesures fixent ce qui ne
/// doit pas se reperdre au passage : les sept jours restent peints, dans la
/// hauteur, et rien ne défile latéralement.
library;

import 'dart:async';

import 'package:anima/core/di/providers.dart';
import 'package:anima/core/result.dart';
import 'package:anima/core/theme/app_theme.dart';
import 'package:anima/data/remote/api_client.dart';
import 'package:anima/domain/entities/anime.dart';
import 'package:anima/domain/entities/simulcast_entry.dart';
import 'package:anima/domain/repositories/catalog_repository.dart';
import 'package:anima/features/catalog/menus/anime_menu.dart';
import 'package:anima/features/home/home_controller.dart';
import 'package:anima/features/simulcast/simulcast_controller.dart';
import 'package:anima/features/simulcast/simulcast_screen.dart';
import 'package:anima/features/sync/sync_status.dart';
import 'package:anima/shared/widgets/app_shell.dart';
import 'package:anima/shared/widgets/media/smart_image.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Depot extends Mock implements CatalogRepository {}

AnimeCard _card(String id) => AnimeCard(
  id: id,
  canonicalTitle: 'Une œuvre au titre plutôt long $id',
  kind: 'tv',
  status: 'releasing',
);

/// Une sortie par jour sur toute la fenêtre affichée : c'est le cas où le
/// planning est le plus chargé, donc le plus exigeant pour la mise en page.
List<SimulcastEntry> _uneSortieParJour() {
  return [
    for (var offset = -2; offset <= 4; offset++)
      SimulcastEntry(
        anime: _card('a$offset'),
        airsAt: _jour(offset).copyWith(hour: 14),
        episodeNumber: 9,
        timeIsEstimated: true,
      ),
  ];
}

Future<void> _pumpGrid(
  WidgetTester tester,
  Size window, {
  _Depot? depot,
  AccountSession? session,
  double scale = 1,
  bool reduced = false,
  bool light = false,
  bool shell = false,
}) async {
  tester.view.physicalSize = window;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final routes = [
    GoRoute(
      path: '/simulcast',
      builder: (_, __) => shell
          ? const SimulcastScreen()
          : const Scaffold(body: SimulcastScreen()),
    ),
    GoRoute(
      path: '/catalog/:id',
      builder: (_, state) =>
          Scaffold(body: Text('Fiche ${state.pathParameters['id']}')),
    ),
  ];
  final router = GoRouter(
    initialLocation: '/simulcast',
    routes: shell
        ? [
            ShellRoute(
              builder: (_, __, child) => AppShell(child: child),
              routes: routes,
            ),
          ]
        : routes,
  );
  addTearDown(router.dispose);
  final catalog = depot ?? _Depot();
  if (depot == null) {
    when(catalog.getSimulcast)
        .thenAnswer((_) async => Result.ok(_uneSortieParJour()));
  }
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        accountSessionProvider.overrideWithValue(session),
        menuStatesProvider.overrideWith((_) => const Stream.empty()),
        homeRefreshProvider.overrideWith((ref) async {}),
        if (shell) syncStatusProvider.overrideWith((_) => const Stream.empty()),
        catalogRepositoryProvider.overrideWithValue(catalog),
      ],
      child: MaterialApp.router(
        routerConfig: router,
        theme: light ? AppTheme.light() : AppTheme.dark(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(scale),
            disableAnimations: reduced,
          ),
          child: child!,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

DateTime _jour(int decalage) {
  final now = DateTime.now();
  return DateTime(now.year, now.month, now.day + decalage);
}

/// La carte d'un jour dans le rail, repérée par sa clé.
Finder _carte(int decalage) =>
    find.byKey(SimulcastScreen.dayKey(_jour(decalage)));

Iterable<Finder> _cartes() => [for (var i = -2; i <= 4; i++) _carte(i)];

Iterable<Scrollable> _defilementsHorizontaux(WidgetTester tester) => tester
    .widgetList<Scrollable>(find.byType(Scrollable))
    .where((s) => axisDirectionToAxis(s.axisDirection) == Axis.horizontal);

void main() {
  testWidgets(
    'Planning : semaine compacte, première sortie illustrée puis heures du profil',
    (t) async {
      final depot = _Depot();
      when(depot.getSimulcast).thenAnswer(
        (_) async => Result.ok([
          SimulcastEntry(
            anime: _card('soir'),
            airsAt: _jour(0).copyWith(hour: 19, minute: 15),
            timeIsEstimated: true,
            episodeNumber: 7,
          ),
          SimulcastEntry(
            anime: _card('inconnue'),
            airsAt: _jour(0).copyWith(hour: 9),
          ),
          SimulcastEntry(
            anime: const AnimeCard(
              id: 'matin',
              canonicalTitle: 'Le matin',
              kind: 'tv',
              status: 'releasing',
              bannerImageUrl: 'demo://matin',
            ),
            airsAt: _jour(0).copyWith(hour: 12),
            timeIsEstimated: true,
            episodeNumber: 5,
          ),
          SimulcastEntry(anime: _card('demain'), airsAt: _jour(1)),
        ]),
      );
      await _pumpGrid(t, const Size(390, 844), depot: depot);
      expect(t.getTopLeft(find.text('Planning')).dy, lessThan(24));
      expect(t.getTopLeft(_carte(-2)).dy, t.getTopLeft(_carte(4)).dy);
      expect(find.text('3 sorties'), findsOneWidget);
      final banner = find.byWidgetPredicate(
        (w) => w is SmartImage && w.url == 'demo://matin',
      );
      expect(t.getSize(banner).width, greaterThan(300));
      expect(
        t.getTopLeft(banner).dy,
        lessThan(t.getTopLeft(find.text('19:15')).dy),
      );
      expect(find.textContaining('12:00'), findsOneWidget);
      expect(find.textContaining('estimée'), findsNWidgets(2));
      expect(find.textContaining('VOSTFR'), findsNWidgets(3));
      expect(find.textContaining('09:00'), findsNothing);
      expect(find.textContaining('Heure à confirmer'), findsOneWidget);
      await t.tap(find.text('Le matin'));
      await t.pumpAndSettle();
      expect(find.text('Fiche matin'), findsOneWidget);
      GoRouter.of(t.element(find.text('Fiche matin'))).pop();
      await t.pumpAndSettle();
      await t.tap(find.text('1 sortie'));
      await t.pumpAndSettle();
      expect(find.text(_card('demain').displayTitle), findsOneWidget);
      expect(find.text('Le matin'), findsNothing);
      await t.tap(find.byTooltip('Aujourd’hui'));
      await t.pumpAndSettle();
      expect(find.text('Le matin'), findsOneWidget);
    },
  );

  testWidgets(
    'Planning paysage conserve la semaine, la sélection et les actions',
    (t) async {
      await _pumpGrid(t, const Size(844, 390));
      expect(find.text('Planning'), findsOneWidget);
      await t.tap(_carte(4));
      await t.pumpAndSettle();
      await t.tap(find.text(_card('a4').displayTitle));
      await t.pumpAndSettle();
      expect(find.text('Fiche a4'), findsOneWidget);
    },
  );

  test('un cache corrompu ne bloque pas la requête et les actualisations simultanées partagent son résultat', () async {
    SharedPreferences.setMockInitialValues({
      'planning': '[{"at":9999999999999999}]',
    });
    final depot = _Depot();
    final pending = Completer<Result<List<SimulcastEntry>, AppFailure>>();
    when(depot.getSimulcast).thenAnswer((_) => pending.future);
    final controller = SimulcastController(depot, 'planning');
    addTearDown(controller.dispose);
    late AsyncValue<List<SimulcastEntry>> value;
    controller.addListener((state) => value = state);
    var finished = false;
    final refresh = controller.refresh().then((_) => finished = true);
    await Future<void>.delayed(Duration.zero);
    expect(finished, isFalse);
    pending.complete(Result.ok(_uneSortieParJour()));
    await refresh;
    expect(value.requireValue, hasLength(7));
    verify(depot.getSimulcast).called(1);
  });

  testWidgets(
    'redémarrage : affiche le planning du couple serveur/compte avant le réseau, puis réessaie sans le masquer',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      const size = Size(1440, 900);
      final depot = _Depot();
      Future<void> ouvrir(String serveur, String compte) async {
        await tester.pumpWidget(const SizedBox());
        SharedPreferences.resetStatic();
        final storage = TokenStorage(
          const FlutterSecureStorage(),
          serverUrl: 'https://$serveur.invalid',
        );
        addTearDown(storage.dispose);
        await storage.save(
          userId: compte,
          deviceId: 'test',
          accessToken: 'a',
          refreshToken: 'r',
        );
        await _pumpGrid(
          tester,
          size,
          depot: depot,
          session: await storage.session,
        );
      }

      final titre = find.text(_card('a0').displayTitle);
      when(depot.getSimulcast)
          .thenAnswer((_) async => Result.ok(_uneSortieParJour()));
      await ouvrir('nas', 'alice');
      expect(titre, findsOneWidget);

      final attente = Completer<Result<List<SimulcastEntry>, AppFailure>>();
      when(depot.getSimulcast).thenAnswer((_) => attente.future);
      for (final (serveur, compte) in [('nas', 'bob'), ('autre', 'alice')]) {
        await ouvrir(serveur, compte);
        expect(titre, findsNothing);
        expect(find.text('Chargement du planning…'), findsOneWidget);
      }
      await ouvrir('nas', 'alice');
      expect(titre, findsOneWidget);
      expect(find.text('14:00'), findsOneWidget);
      expect(find.text('Ép. 9'), findsOneWidget);
      expect(find.text('Chargement du planning…'), findsNothing);
      await tester.tap(_carte(2));
      await tester.pumpAndSettle();
      attente.complete(Result.err(AppFailure.network('hors ligne')));
      await tester.pumpAndSettle();
      final choisi = find.text(_card('a2').displayTitle);
      expect(choisi, findsOneWidget);
      expect(find.text('hors ligne'), findsNothing);
      final nouvelEssai = Completer<Result<List<SimulcastEntry>, AppFailure>>();
      when(depot.getSimulcast).thenAnswer((_) => nouvelEssai.future);
      await tester.tap(find.text('Réessayer'));
      await tester.pumpAndSettle();
      expect(choisi, findsOneWidget);
      expect(find.text('Chargement du planning…'), findsNothing);
      nouvelEssai.complete(const Result.ok([]));
      await tester.pumpAndSettle();
      expect(find.text('Rien ne sort ce jour-là.'), findsOneWidget);
      expect(find.text('Réessayer'), findsNothing);
      verify(depot.getSimulcast).called(5);

      when(depot.getSimulcast)
          .thenAnswer((_) async => Result.err(AppFailure.network('panne')));
      await ouvrir('nas', 'alice');
      expect(find.text("Rien ne sort aujourd'hui."), findsOneWidget);
      expect(find.text('Réessayer'), findsOneWidget);
    },
  );

  testWidgets(
    'une panne du dépôt se distingue du vide et se réessaie une fois',
    (tester) async {
      final depot = _Depot();
      var appels = 0;
      when(depot.getSimulcast).thenAnswer((_) async {
        appels++;
        if (appels == 1) {
          return Result.err(AppFailure.network('Détail technique'));
        }
        return Result.ok(_uneSortieParJour());
      });
      await _pumpGrid(tester, const Size(320, 540), depot: depot, scale: 2);
      expect(find.text('Réessayer'), findsOneWidget);
      expect(find.textContaining('Rien ne sort'), findsNothing);
      expect(find.textContaining('Détail technique'), findsNothing);
      expect(appels, 1);

      await tester.tap(find.text('Réessayer'));
      await tester.pumpAndSettle();
      expect(appels, 2);
      expect(find.text('Réessayer'), findsNothing);
      final titre = find.text(_card('a0').displayTitle);
      await tester.scrollUntilVisible(titre, 200);
      await tester.pumpAndSettle();
      expect(titre.hitTestable(), findsOneWidget);
    },
  );

  testWidgets('le chargement ne préjuge pas du résultat de la journée', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final depot = _Depot();
    final requete = Completer<Result<List<SimulcastEntry>, AppFailure>>();
    when(depot.getSimulcast).thenAnswer((_) => requete.future);
    await _pumpGrid(tester, const Size(900, 800), depot: depot);
    expect(find.text('Chargement du planning…'), findsOneWidget);
    expect(find.text('aucun épisode'), findsNothing);
    requete.complete(const Result.ok([]));
    await tester.pumpAndSettle();
    expect(find.text("Rien ne sort aujourd'hui."), findsOneWidget);
    expect(find.text('Réessayer'), findsNothing);
  });

  testWidgets(
    'Une semaine partielle garde les sorties et indique les jours en attente',
    (t) async {
      final partial = const AsyncLoading<List<SimulcastEntry>>()
          .copyWithPrevious(AsyncData([_uneSortieParJour()[2]]));
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            simulcastScreenProvider.overrideWith((_) => partial),
            menuStatesProvider.overrideWith((_) => const Stream.empty()),
          ],
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: const Scaffold(body: SimulcastScreen()),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text(_card('a0').displayTitle), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('aucun épisode')), findsNothing);
      expect(find.text('…'), findsNWidgets(6));
      await t.tap(_carte(1));
      await t.pumpAndSettle();
      expect(find.text('Chargement du planning…'), findsOneWidget);
    },
  );

  testWidgets(
    'compte seulement la semaine et ne publie pas une heure conventionnelle',
    (tester) async {
      final depot = _Depot();
      when(depot.getSimulcast).thenAnswer(
        (_) async => Result.ok([
          SimulcastEntry(anime: _card('lointaine'), airsAt: _jour(5)),
          SimulcastEntry(
            anime: _card('sans heure'),
            airsAt: _jour(0).copyWith(hour: 9),
          ),
        ]),
      );
      await _pumpGrid(tester, const Size(1440, 900), depot: depot);
      expect(find.text('1 diffusion sur la semaine'), findsOneWidget);
      expect(find.text('09:00'), findsNothing);
      expect(find.text('Heure à confirmer'), findsOneWidget);
    },
  );

  testWidgets('les sept jours sont peints, sans rien faire défiler', (
    tester,
  ) async {
    const hauteur = 900.0;
    await _pumpGrid(tester, const Size(1440, hauteur));

    for (final carte in _cartes()) {
      expect(carte, findsOneWidget);
    }

    // Le bord bas de la dernière carte est le point qui déborderait.
    expect(tester.getRect(_carte(4)).bottom, lessThanOrEqualTo(hauteur));

    // Et le rail occupe vraiment la hauteur : sept cartes tassées en haut
    // passeraient le contrôle précédent sans rien régler.
    final haut = tester.getRect(_carte(-2)).top;
    final bas = tester.getRect(_carte(4)).bottom;
    expect(bas - haut, greaterThan(hauteur * 0.5));
  });

  testWidgets('aucune zone de défilement horizontal', (tester) async {
    await _pumpGrid(tester, const Size(1440, 900));
    expect(_defilementsHorizontaux(tester), isEmpty);
  });

  testWidgets('la journée du jour est ouverte par défaut', (tester) async {
    await _pumpGrid(tester, const Size(1440, 900));

    // C'est la question qu'on se pose en ouvrant la page : « qu'est-ce qui
    // sort aujourd'hui ? » Y répondre demandait un clic.
    expect(find.text('AUJOURD\'HUI'), findsOneWidget);
    expect(find.text('1 épisode'), findsOneWidget);
    // L'affiche est là : c'est par elle qu'on reconnaît une œuvre avant
    // d'en lire le titre.
    expect(find.byType(SmartImage), findsWidgets);
  });

  testWidgets('choisir un jour change la journée affichée', (tester) async {
    await _pumpGrid(tester, const Size(1440, 900));

    await tester.tap(_carte(2));
    await tester.pumpAndSettle();

    final vise = _jour(2);
    const noms = [
      'Lundi',
      'Mardi',
      'Mercredi',
      'Jeudi',
      'Vendredi',
      'Samedi',
      'Dimanche',
    ];
    // Le nom du jour apparaît deux fois : dans le rail et en tête du
    // panneau. C'est ce doublon qui prouve que le panneau a suivi.
    expect(find.text(noms[vise.weekday - 1]), findsNWidgets(2));
  });

  testWidgets('une fenêtre étroite garde les sept jours', (tester) async {
    const hauteur = 800.0;
    await _pumpGrid(tester, const Size(900, hauteur));

    for (final carte in _cartes()) {
      expect(carte, findsOneWidget);
    }
    expect(_defilementsHorizontaux(tester), isEmpty);
    expect(tester.getRect(_carte(4)).bottom, lessThanOrEqualTo(hauteur));
  });

  testWidgets(
    'Tab, flèches et Entrée ouvrent la fiche du bon jour puis le retour le préserve',
    (tester) async {
      await _pumpGrid(tester, const Size(1440, 900));
      Future<void> touche(LogicalKeyboardKey key) async {
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
      }

      await touche(LogicalKeyboardKey.tab);
      await touche(LogicalKeyboardKey.arrowDown);
      expect(
        tester.getSemantics(_carte(1)),
        isSemantics(
          isSelected: true,
          isButton: true,
          isFocused: true,
          hasTapAction: true,
        ),
      );
      expect(find.text(_card('a1').displayTitle), findsOneWidget);
      await touche(LogicalKeyboardKey.end);
      await touche(LogicalKeyboardKey.arrowRight);
      expect(find.text(_card('a4').displayTitle), findsOneWidget);
      await touche(LogicalKeyboardKey.home);
      expect(find.text(_card('a-2').displayTitle), findsOneWidget);
      await touche(LogicalKeyboardKey.tab);
      await touche(LogicalKeyboardKey.enter);
      expect(find.text('Fiche a-2'), findsOneWidget);
      GoRouter.of(tester.element(find.text('Fiche a-2'))).pop();
      await tester.pumpAndSettle();
      expect(find.text(_card('a-2').displayTitle), findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets('à 320 px et 200 %, les jours et épisodes restent accessibles', (
    tester,
  ) async {
    await _pumpGrid(tester, const Size(320, 540), scale: 2, light: true);
    expect(tester.takeException(), isNull);
    expect(_defilementsHorizontaux(tester), isEmpty);
    for (final carte in _cartes()) {
      expect(tester.getRect(carte).left, greaterThanOrEqualTo(0));
      expect(tester.getRect(carte).right, lessThanOrEqualTo(320));
    }
    await tester.ensureVisible(_carte(3));
    await tester.pumpAndSettle();
    await tester.tap(_carte(3));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(find.textContaining('Épisode 9'), findsOneWidget);
    final titre = find.text(_card('a2').displayTitle);
    await tester.ensureVisible(titre);
    await tester.pumpAndSettle();
    await tester.tap(titre);
    await tester.pumpAndSettle();
    expect(find.text('Fiche a2'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('le focus suit le jour même au-dessus de la zone visible', (
    tester,
  ) async {
    await _pumpGrid(tester, const Size(320, 460), scale: 2);
    await tester.ensureVisible(_carte(4));
    await tester.pumpAndSettle();
    await tester.tap(_carte(4));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    await tester.pumpAndSettle();
    expect(_carte(-2).hitTestable(), findsOneWidget);
    expect(
      tester.getSemantics(_carte(-2)),
      isSemantics(isFocused: true, isSelected: true),
    );
  });

  testWidgets(
    'dans AppShell, Tab depuis le dernier jour rejoint la première des six diffusions',
    (tester) async {
      final depot = _Depot();
      when(depot.getSimulcast).thenAnswer(
        (_) async => Result.ok([
          for (final heure in [18, 12, 14, 16, 20, 22])
            SimulcastEntry(
              anime: _card('a$heure'),
              airsAt: _jour(4).copyWith(hour: heure),
              timeIsEstimated: true,
            ),
        ]),
      );
      await _pumpGrid(tester, const Size(1440, 900), depot: depot, shell: true);
      await tester.tap(_carte(4), kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(tester.getSemantics(_carte(4)), isSemantics(isFocused: true));
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(
        tester.getSemantics(find.text(_card('a12').displayTitle)),
        isSemantics(isFocused: true),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('Fiche a12'), findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets('mouvements réduits : le survol ne déplace pas les affiches', (
    tester,
  ) async {
    await _pumpGrid(tester, const Size(1440, 900), reduced: true);
    final affiche = find.byType(SmartImage);
    final avant = tester.getRect(affiche);
    final souris = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(souris.removePointer);
    await souris.addPointer(location: Offset.zero);
    await souris.moveTo(avant.center);
    await tester.pumpAndSettle();
    expect(tester.getRect(affiche), avant);
  });

  for (final (size, scale) in [
    (const Size(1280, 720), 1.0),
    (const Size(1440, 900), 2.0),
  ]) {
    testWidgets(
      '50 diffusions construites au fil du défilement à $size × $scale',
      (tester) async {
        final depot = _Depot();
        when(depot.getSimulcast).thenAnswer(
          (_) async => Result.ok([
            for (var i = 0; i < 50; i++)
              SimulcastEntry(
                anime: _card('a$i'),
                airsAt: _jour(4).copyWith(hour: 12, minute: i),
                timeIsEstimated: true,
              ),
          ]),
        );
        await _pumpGrid(tester, size, scale: scale, depot: depot, shell: true);
        await tester.tap(_carte(3));
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pumpAndSettle();
        expect(
          tester.getSemantics(_carte(4)),
          isSemantics(isFocused: true, isSelected: true),
        );
        expect(find.text('50 épisodes'), findsOneWidget);
        final liste = find.descendant(
          of: find.byType(SimulcastScreen),
          matching: find.byType(Scrollable),
        );
        expect(liste, findsOneWidget);
        expect(
          tester.widget<Scrollable>(liste).axisDirection,
          AxisDirection.down,
        );
        final affiches = find.byType(SmartImage, skipOffstage: false);
        expect(affiches.evaluate().length, inInclusiveRange(1, 10));
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
        expect(
          tester.getSemantics(find.text(_card('a0').displayTitle)),
          isSemantics(isFocused: true),
        );
        final fin = find.text(_card('a49').displayTitle);
        await tester.scrollUntilVisible(fin, 500, scrollable: liste);
        await tester.pumpAndSettle();
        expect(fin.hitTestable(), findsOneWidget);
        expect(affiches.evaluate().length, lessThan(12));
        await tester.tap(fin);
        await tester.pumpAndSettle();
        expect(find.text('Fiche a49'), findsOneWidget);
        GoRouter.of(tester.element(find.text('Fiche a49'))).pop();
        await tester.pumpAndSettle();
        expect(fin.hitTestable(), findsOneWidget);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );
  }
}
