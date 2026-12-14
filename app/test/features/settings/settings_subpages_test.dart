import 'package:anima/core/di/providers.dart';
import 'package:anima/core/result.dart';
import 'package:anima/core/theme/app_theme.dart';
import 'package:anima/domain/entities/anime.dart';
import 'package:anima/domain/repositories/catalog_repository.dart';
import 'package:anima/features/settings/advanced/advanced_settings_screen.dart';
import 'package:anima/features/taste/taste_settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';

class _Catalog extends Mock implements CatalogRepository {}

void main() {
  for (final page in ['advanced', 'taste']) {
    for (final direct in [true, false]) {
      testWidgets(
        '$page : retour Paramètres après ${direct ? 'lien direct' : 'push'}',
        (t) async {
          final catalog = _Catalog();
          when(() => catalog.getTaste())
              .thenAnswer((_) async => const Result.ok(TasteSelection()));
          final path = '/settings/$page';
          final router = GoRouter(
            initialLocation: direct ? path : '/settings?section=compte',
            routes: [
              GoRoute(
                path: '/settings',
                builder: (_, state) =>
                    Scaffold(body: Text(state.uri.toString())),
              ),
              GoRoute(
                path: path,
                builder: (_, _) => Scaffold(
                  body: page == 'taste'
                      ? const TasteSettingsScreen()
                      : const AdvancedSettingsScreen(),
                ),
              ),
            ],
          );
          addTearDown(router.dispose);
          await t.pumpWidget(
            ProviderScope(
              overrides: [catalogRepositoryProvider.overrideWithValue(catalog)],
              child: MaterialApp.router(
                theme: AppTheme.light(),
                routerConfig: router,
              ),
            ),
          );
          await t.pumpAndSettle();
          if (!direct) {
            router.push<void>(path);
            await t.pumpAndSettle();
          }
          await t.tap(find.text('Paramètres'));
          await t.pumpAndSettle();
          expect(
            find.text(direct ? '/settings' : '/settings?section=compte'),
            findsOneWidget,
          );
        },
      );
    }
  }

  testWidgets(
    'Mes goûts à 320 px et 200 % : recherche, sélection et validation lisibles',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(320, 700);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final catalog = _Catalog();
      when(() => catalog.getTaste())
          .thenAnswer((_) async => const Result.ok(TasteSelection()));
      when(() => catalog.searchTaste('mon')).thenAnswer(
        (_) async => const Result.ok([
          TasteSuggestion(
            tmdbId: 1,
            animeId: '1',
            title: 'Mon voisin Totoro',
            year: 1988,
          ),
        ]),
      );
      await t.pumpWidget(
        ProviderScope(
          overrides: [catalogRepositoryProvider.overrideWithValue(catalog)],
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: const Scaffold(
              body: MediaQuery(
                data: MediaQueryData(
                  size: Size(320, 700),
                  textScaler: TextScaler.linear(2),
                ),
                child: TasteSettingsScreen(),
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), 'mon');
      await t.pump(const Duration(milliseconds: 350));
      await t.pumpAndSettle();
      final heart = find.byTooltip("J'adore");
      await t.ensureVisible(heart);
      await t.pumpAndSettle();
      await t.tap(heart);
      await t.pumpAndSettle();
      expect(
        find.widgetWithText(InputChip, 'Mon voisin Totoro'),
        findsOneWidget,
      );
      final submit = find.text('Enregistrer mes goûts');
      await t.ensureVisible(submit);
      await t.pumpAndSettle();
      expect(submit.hitTestable(), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );
}
