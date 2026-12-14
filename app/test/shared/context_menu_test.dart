import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:anima/core/theme/app_theme.dart';
import 'package:anima/shared/widgets/menu/context_menu.dart';

/// Ce qu'un menu contextuel doit faire, et qu'on oublie régulièrement.
///
/// Le clic droit lui-même est la partie facile. Les défauts vivent ailleurs :
/// un menu qui s'ouvre hors de l'écran, une commande désactivée qui se
/// déclenche quand même, un sous-menu qui s'exécute au lieu de s'ouvrir.
void main() {
  Future<void> poser(
    WidgetTester tester,
    List<ContextMenuEntry> entrees, {
    Alignment ou = Alignment.center,
    FocusNode? focus,
    double echelle = 1,
    bool mouvementsReduits = false,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(echelle),
            disableAnimations: mouvementsReduits,
          ),
          child: child!,
        ),
        home: Scaffold(
          body: Align(
            alignment: ou,
            child: ContextMenuRegion(
              entriesBuilder: () => entrees,
              child: Focus(
                focusNode: focus,
                child: const SizedBox(
                  key: Key('cible'),
                  width: 120,
                  height: 120,
                  child: ColoredBox(color: Color(0xFF303030)),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> ouvrir(WidgetTester tester) async {
    final cible = tester.getCenter(find.byKey(const Key('cible')));
    final souris = await tester.startGesture(cible, buttons: kSecondaryButton);
    await souris.up();
    await tester.pumpAndSettle();
  }

  Future<void> touche(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pumpAndSettle();
  }

  testWidgets(
    'Maj+F10 ouvre depuis le focus, les flèches sautent les entrées inactives',
    (tester) async {
      final focus = FocusNode();
      addTearDown(focus.dispose);
      final choix = <String>[];
      await poser(tester, [
        const ContextMenuLabel('Série'),
        ContextMenuItem(label: 'Lire', onTap: () => choix.add('Lire')),
        const ContextMenuDivider(),
        const ContextMenuItem(label: 'Indisponible', enabled: false),
        ContextMenuItem(label: 'Fiche', onTap: () => choix.add('Fiche')),
      ], focus: focus);
      focus.requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await touche(tester, LogicalKeyboardKey.f10);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      expect(find.text('Lire'), findsOneWidget);

      await touche(tester, LogicalKeyboardKey.arrowDown);
      await touche(tester, LogicalKeyboardKey.enter);
      expect(choix, ['Fiche']);
      expect(find.text('Lire'), findsNothing);
      expect(focus.hasPrimaryFocus, isTrue);
    },
  );

  testWidgets(
    'droite et Entrée ouvrent, gauche et Échap remontent chaque niveau',
    (tester) async {
      await poser(tester, const [
        ContextMenuItem(
          label: 'Série',
          children: [
            ContextMenuItem(
              label: 'Statut',
              children: [ContextMenuItem(label: 'Vu')],
            ),
          ],
        ),
      ]);
      await ouvrir(tester);
      await touche(tester, LogicalKeyboardKey.arrowRight);
      expect(find.text('Statut'), findsOneWidget);
      await touche(tester, LogicalKeyboardKey.enter);
      expect(find.text('Vu'), findsOneWidget);
      await touche(tester, LogicalKeyboardKey.arrowLeft);
      expect(find.text('Vu'), findsNothing);
      expect(find.text('Statut'), findsOneWidget);
      await touche(tester, LogicalKeyboardKey.escape);
      expect(find.text('Statut'), findsNothing);
      expect(find.text('Série'), findsOneWidget);
      await touche(tester, LogicalKeyboardKey.escape);
      expect(find.text('Série'), findsNothing);
    },
  );

  testWidgets(
    'petite fenêtre à 200 % : la dernière commande défile avec le focus',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(248, 164));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      var choisi = false;
      await poser(
        tester,
        [
          const ContextMenuItem(
            label: 'Reprendre',
            trailing: 'Saison 1, épisode 42',
          ),
          for (var i = 0; i < 8; i++) ContextMenuItem(label: 'Action $i'),
          ContextMenuItem(label: 'Fin', onTap: () => choisi = true),
        ],
        ou: Alignment.bottomRight,
        echelle: 2,
      );
      await ouvrir(tester);
      expect(tester.takeException(), isNull);
      expect(find.text('Fin').hitTestable(), findsNothing);
      await touche(tester, LogicalKeyboardKey.arrowUp);
      expect(find.text('Fin').hitTestable(), findsOneWidget);
      final fin = tester.getRect(find.text('Fin'));
      expect(fin.bottom, lessThanOrEqualTo(164));
      expect(fin.right, lessThanOrEqualTo(248));
      await touche(tester, LogicalKeyboardKey.enter);
      expect(choisi, isTrue);
    },
  );

  testWidgets('mouvements réduits : ouverture et surbrillance instantanées', (
    tester,
  ) async {
    await poser(tester, const [
      ContextMenuItem(label: 'Lire'),
    ], mouvementsReduits: true);
    await ouvrir(tester);
    final ligne = find.text('Lire');
    final route = ModalRoute.of(tester.element(ligne))!;
    expect(route.transitionDuration, Duration.zero);
    expect(route.reverseTransitionDuration, Duration.zero);
    final animations = tester.widgetList<AnimatedContainer>(
      find.ancestor(of: ligne, matching: find.byType(AnimatedContainer)),
    );
    expect(animations.map((a) => a.duration), everyElement(Duration.zero));
  });

  testWidgets('le clic droit ouvre le menu et le clic ailleurs le referme', (
    tester,
  ) async {
    await poser(tester, const [ContextMenuItem(label: 'Ouvrir la fiche')]);
    expect(find.text('Ouvrir la fiche'), findsNothing);

    await ouvrir(tester);
    expect(find.text('Ouvrir la fiche'), findsOneWidget);

    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();
    expect(find.text('Ouvrir la fiche'), findsNothing);
  });

  testWidgets('une commande désactivée ne se déclenche pas', (tester) async {
    var appelee = false;
    await poser(tester, [
      ContextMenuItem(
        label: 'Choisir la source…',
        enabled: false,
        onTap: () => appelee = true,
      ),
    ]);

    await ouvrir(tester);
    await tester.tap(find.text('Choisir la source…'));
    await tester.pumpAndSettle();

    expect(appelee, isFalse);
    // Et le menu reste ouvert : le refermer laisserait croire que le geste a
    // pris, sur une commande qui n'a rien fait.
    expect(find.text('Choisir la source…'), findsOneWidget);
  });

  testWidgets('un élément à sous-menu ouvre au lieu de déclencher', (
    tester,
  ) async {
    var appelee = false;
    var enfant = false;
    await poser(tester, [
      ContextMenuItem(
        label: 'Statut de suivi',
        onTap: () => appelee = true,
        children: [
          ContextMenuItem(label: 'En cours', onTap: () => enfant = true),
        ],
      ),
    ]);

    await ouvrir(tester);
    await tester.tap(find.text('Statut de suivi'));
    await tester.pumpAndSettle();

    // Cliquable *et* dépliable est le défaut classique des menus maison :
    // on ne sait jamais lequel des deux on vient de faire.
    expect(appelee, isFalse);
    expect(find.text('En cours'), findsOneWidget);
    await tester.tap(find.text('En cours'));
    await tester.pumpAndSettle();
    expect(enfant, isTrue);
    expect(find.text('Statut de suivi'), findsNothing);
  });

  testWidgets('le survol d\'un parent déplie son sous-menu', (tester) async {
    await poser(tester, const [
      ContextMenuItem(
        label: 'Statut de suivi',
        children: [ContextMenuItem(label: 'Abandonné')],
      ),
    ]);
    await ouvrir(tester);
    expect(find.text('Abandonné'), findsNothing);

    final souris = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await souris.addPointer(location: Offset.zero);
    addTearDown(souris.removePointer);
    await souris.moveTo(tester.getCenter(find.text('Statut de suivi')));
    await tester.pumpAndSettle();

    expect(find.text('Abandonné'), findsOneWidget);
  });

  testWidgets('un menu ouvert près d\'un bord reste dans l\'écran', (
    tester,
  ) async {
    // Le rogner laisserait des commandes inatteignables : un menu près du
    // bas doit remonter, un menu près de la droite doit se décaler.
    await poser(tester, const [
      ContextMenuItem(label: 'Un'),
      ContextMenuItem(label: 'Deux'),
      ContextMenuItem(label: 'Trois'),
      ContextMenuItem(label: 'Quatre'),
    ], ou: Alignment.bottomRight);
    await ouvrir(tester);

    final ecran = tester.view.physicalSize / tester.view.devicePixelRatio;
    final dernier = tester.getRect(find.text('Quatre'));
    expect(dernier.bottom, lessThanOrEqualTo(ecran.height));
    expect(dernier.right, lessThanOrEqualTo(ecran.width));
  });

  testWidgets('le menu se construit à l\'ouverture, pas à la construction', (
    tester,
  ) async {
    // Un rail d'accueil reste affiché des minutes : un menu figé afficherait
    // « Favori » décoché sur une œuvre qu'on vient d'aimer.
    var favori = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: Center(
            child: ContextMenuRegion(
              entriesBuilder: () => [
                ContextMenuItem(label: favori ? 'Favori ♥' : 'Favori'),
              ],
              child: const SizedBox(
                key: Key('cible'),
                width: 120,
                height: 120,
                child: ColoredBox(color: Color(0xFF303030)),
              ),
            ),
          ),
        ),
      ),
    );

    favori = true;
    await ouvrir(tester);
    expect(find.text('Favori ♥'), findsOneWidget);
  });

  testWidgets('un clic gauche ordinaire traverse et lance la lecture', (
    tester,
  ) async {
    var joue = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: Center(
            child: ContextMenuRegion(
              entriesBuilder: () => const [ContextMenuItem(label: 'Vu')],
              child: GestureDetector(
                onTap: () => joue = true,
                child: const SizedBox(
                  key: Key('cible'),
                  width: 200,
                  height: 120,
                  child: ColoredBox(color: Color(0xFF303030)),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('cible')));
    await tester.pumpAndSettle();

    expect(joue, isTrue, reason: 'le menu a mangé le clic de lecture');
    expect(find.text('Vu'), findsNothing);
  });

  testWidgets(
    'ctrl+clic utilise les commandes de la cible après reconstruction',
    (tester) async {
      await poser(tester, const [ContextMenuItem(label: 'Ancienne')]);
      await poser(tester, const [ContextMenuItem(label: 'Nouvelle')]);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.tap(find.byKey(const Key('cible')));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(find.text('Nouvelle'), findsOneWidget);
      expect(find.text('Ancienne'), findsNothing);
    },
  );

  testWidgets('ctrl+clic ouvre le menu sans déclencher la lecture', (
    tester,
  ) async {
    // macOS traduit ctrl+clic en clic **primaire** : `onSecondaryTap` ne le
    // voit jamais. Et l'ouvrir sans s'adjuger le pointeur ferait démarrer
    // l'épisode derrière le menu.
    var joue = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: Center(
            child: ContextMenuRegion(
              entriesBuilder: () => const [ContextMenuItem(label: 'Vu')],
              child: GestureDetector(
                onTap: () => joue = true,
                child: const SizedBox(
                  key: Key('cible'),
                  width: 200,
                  height: 120,
                  child: ColoredBox(color: Color(0xFF303030)),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.tap(find.byKey(const Key('cible')));
    await tester.pumpAndSettle();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);

    expect(find.text('Vu'), findsOneWidget);
    expect(joue, isFalse, reason: 'la lecture a démarré derrière le menu');
  });
}
