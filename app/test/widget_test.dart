import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:anima/core/theme/app_theme.dart';
import 'package:anima/core/theme/appearance_controller.dart';
import 'package:anima/features/settings/settings_screen.dart';
import 'package:anima/shared/widgets/brand_mark.dart';
import 'package:anima/main.dart';

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  test('huit palettes lisibles sur les surfaces claires et sombres', () {
    expect(
      ColorPalette.values.map((c) => c.label),
      containsAll([
        'Prune',
        'Océan',
        'Sauge',
        'Ambre',
        'Iris',
        'Corail',
        'Lagon',
        'Ardoise',
      ]),
    );
    for (final option in ColorPalette.values) {
      for (final mode in Brightness.values) {
        final p = AppPalette.fromSeed(option.seed, mode);
        for (final (ink, bg) in [
          (p.textHigh, p.surface),
          (p.textMid, p.surfaceRaised),
          (p.textLow, p.surfaceRaised),
          (p.onAccent, p.accentSoft),
        ]) {
          final values = [ink.computeLuminance(), bg.computeLuminance()]
            ..sort();
          expect(
            (values.last + .05) / (values.first + .05),
            greaterThanOrEqualTo(4.5),
            reason: '${option.label} $mode $ink / $bg',
          );
        }
      }
    }
  });

  testWidgets(
    'icône : épingler une teinte, changer de thème, puis revenir au suivi',
    (t) async {
      SharedPreferences.setMockInitialValues({});
      t.view.physicalSize = const Size(1280, 950);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      Future<void> mount() async {
        await t.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              theme: AppTheme.dark(),
              home: const Scaffold(body: SettingsScreen()),
            ),
          ),
        );
        await t.pumpAndSettle();
      }

      Future<void> choose(Finder finder) async {
        await t.ensureVisible(finder);
        await t.tap(finder);
        await t.pumpAndSettle();
      }

      await mount();
      await choose(find.byTooltip('Icône : Corail'));
      await choose(find.text('Iris'));
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('iconPalette'), 'coral');
      await t.pumpWidget(const SizedBox());
      await mount();
      expect(find.text('Couleur fixe : Corail'), findsOneWidget);
      await choose(find.text('Suivre le thème'));
      expect(prefs.containsKey('iconPalette'), isFalse);
      expect(find.text('Automatique : Iris'), findsOneWidget);
    },
  );
  test('un choix avant restauration conserve le mode enregistré', () async {
    SharedPreferences.setMockInitialValues({'appearance': 'ocean:light'});
    final controller = AppearanceController();
    addTearDown(controller.dispose);
    expect(await controller.select(palette: ColorPalette.sage), isTrue);
    expect(controller.value.palette, ColorPalette.sage);
    expect(controller.value.mode, ThemeMode.light);
  });

  testWidgets('le mode clair mémorisé est appliqué au démarrage', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'appearance': 'ocean:light'});
    await tester.pumpWidget(const ProviderScope(child: NyanimApp()));
    await tester.pumpAndSettle();
    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(app.title, 'Nyanim');
    expect(app.themeMode, ThemeMode.light);
    expect(app.theme!.extension<AppPalette>()!.seed, ColorPalette.ocean.seed);
  });

  testWidgets('les choix d’apparence sont utilisables sur un écran étroit', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const Scaffold(body: SettingsScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Clair'));
    await tester.tap(find.text('Océan'));
    await tester.pumpAndSettle();

    final preferences = await SharedPreferences.getInstance();
    expect(preferences.getString('appearance'), 'ocean:light');
    expect(tester.takeException(), isNull);
  });

  for (final dark in [true, false]) {
    testWidgets('macOS : aperçu dégagé de la bordure (sombre : $dark)', (
      t,
    ) async {
      SharedPreferences.setMockInitialValues({});
      t.view.physicalSize = const Size(1280, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: (dark ? AppTheme.dark() : AppTheme.light()).copyWith(
              platform: TargetPlatform.macOS,
              visualDensity: VisualDensity.compact,
            ),
            home: const Scaffold(body: SettingsScreen()),
          ),
        ),
      );
      await t.pumpAndSettle();
      for (final option in ColorPalette.values) {
        final button = find.widgetWithText(OutlinedButton, option.label);
        final mark = find.descendant(
          of: button,
          matching: find.byType(BrandMark),
        );
        final preview = find
            .ancestor(of: mark, matching: find.byType(Container))
            .first;
        expect(
          t.getTopLeft(preview).dy - t.getTopLeft(button).dy,
          greaterThanOrEqualTo(8),
        );
        expect(t.getRect(preview).contains(t.getTopLeft(mark)), isTrue);
        expect(t.getRect(preview).contains(t.getBottomRight(mark)), isTrue);
      }
      expect(
        t.getTopLeft(find.text('Lecture')).dx,
        lessThan(t.getTopLeft(find.text('Prune')).dx),
      );
      await t.tap(find.widgetWithText(TextButton, 'Accessibilité'));
      await t.pumpAndSettle();
      expect(find.text('Réduire les animations').hitTestable(), findsOneWidget);
      await t.sendKeyEvent(LogicalKeyboardKey.space);
      await t.pumpAndSettle();
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('reduceMotion'), isTrue);
    });
  }

  testWidgets(
    'à 200 %, conserver la cadence et les mouvements réduits après redémarrage',
    (t) async {
      SharedPreferences.setMockInitialValues({});
      t.view.physicalSize = const Size(320, 680);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: AppTheme.light(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(2)),
              child: child!,
            ),
            home: const Scaffold(body: SettingsScreen()),
          ),
        ),
      );
      await t.pumpAndSettle();
      for (final label in [
        '15 s',
        'Défilement automatique',
        'Réduire les animations',
      ]) {
        final target = find.text(label);
        expect(target, findsOneWidget);
        await Scrollable.ensureVisible(t.element(target), alignment: .5);
        await t.pumpAndSettle();
        await t.tap(target);
        await t.pumpAndSettle();
      }
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(const ProviderScope(child: NyanimApp()));
      await t.pumpAndSettle();
      expect(
        MediaQuery.disableAnimationsOf(t.element(find.byType(Navigator).first)),
        isTrue,
      );
      final controller = ProviderScope.containerOf(
        t.element(find.byType(MaterialApp)),
      ).read(appearanceControllerProvider);
      expect(controller.value.autoRotate, isFalse);
      expect(controller.value.interval, const Duration(seconds: 15));
    },
  );
}
