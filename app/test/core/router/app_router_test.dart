import 'package:anima/core/di/providers.dart';
import 'package:anima/core/router/app_router.dart';
import 'package:anima/core/theme/app_theme.dart';
import 'package:anima/features/browse/browse_screen.dart';
import 'package:anima/features/home/home_controller.dart';
import 'package:anima/features/library/library_screen.dart';
import 'package:anima/features/profile/profile_history.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('Android : profil, paramètres et sous-page gardent la pile', (
    t,
  ) async {
    SharedPreferences.setMockInitialValues({});
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 844);
    addTearDown(t.view.reset);
    final container = ProviderContainer(
      overrides: [
        entryRouteProvider.overrideWithValue('/profile'),
        libraryProvider.overrideWith((_) => Stream.value([])),
        libraryCardsProvider.overrideWith((_) => Stream.value({})),
        continueWatchingProvider.overrideWith((_) => Stream.value([])),
        finishedReadingsProvider.overrideWith((_, _) => Stream.value([])),
      ],
    );
    addTearDown(container.dispose);
    final router = container.read(routerProvider);
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(theme: AppTheme.dark(), routerConfig: router),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Paramètres'));
    await t.pumpAndSettle();
    expect(find.textContaining('synchronisation'), findsNothing);
    expect(find.text('Synchronisation'), findsNothing);
    await t.ensureVisible(find.text('Réglages avancés'));
    await t.pumpAndSettle();
    await t.tap(find.text('Réglages avancés'));
    await t.pumpAndSettle();
    expect(router.state.uri.path, '/settings/advanced');
    for (final path in ['/settings', '/profile']) {
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(router.state.uri.path, path);
    }
    await t.tap(find.byTooltip('Paramètres'));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Retour'));
    await t.pumpAndSettle();
    expect(router.state.uri.path, '/profile');
  });

  testWidgets('iOS : le geste de bord revient aux paramètres', (t) async {
    SharedPreferences.setMockInitialValues({});
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 844);
    addTearDown(t.view.reset);
    final container = ProviderContainer(
      overrides: [
        entryRouteProvider.overrideWithValue('/settings'),
        homeRefreshProvider.overrideWith((_) async {}),
        browseIndexProvider.overrideWith((_) => Stream.value({})),
      ],
    );
    addTearDown(container.dispose);
    final router = container.read(routerProvider);
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          theme: AppTheme.dark().copyWith(platform: TargetPlatform.iOS),
          routerConfig: router,
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('Réglages avancés'));
    await t.pumpAndSettle();
    await t.tap(find.text('Réglages avancés'));
    await t.pumpAndSettle();
    expect(router.state.uri.path, '/settings/advanced');
    await t.dragFrom(const Offset(2, 340), const Offset(315, 0));
    await t.pumpAndSettle();
    expect(router.state.uri.path, '/settings');
    await t.tap(find.text('Explorer'));
    await t.pumpAndSettle();
    await t.tap(find.text('Films'));
    await t.pumpAndSettle();
    expect(router.state.uri.queryParameters['f'], 'movies');
    // Le bord revient à l'écran précédent, même quand le contenu de l'onglet
    // accepterait un balayage vers Accueil.
    await t.dragFrom(const Offset(2, 340), const Offset(315, 0));
    await t.pumpAndSettle();
    expect(router.state.uri.path, '/settings');
  });

  for (final first in [true, false]) {
    for (final path in [
      '/auth/login',
      '/auth/register',
      '/onboarding/quality',
      '/home',
    ]) {
      testWidgets('Ouverture de $path avec premier lancement = $first', (
        t,
      ) async {
        final container = ProviderContainer(
          overrides: [
            entryRouteProvider.overrideWithValue(path),
            needsOnboardingProvider.overrideWith((_) => first),
          ],
        );
        addTearDown(container.dispose);
        final router = container.read(routerProvider);
        await t.pumpWidget(const SizedBox.shrink());
        final parsed = await router.routeInformationParser
            .parseRouteInformationWithDependencies(
              router.routeInformationProvider.value,
              t.element(find.byType(SizedBox)),
            );
        expect(parsed.uri.path, first ? '/onboarding/language' : '/home');
        expect(parsed.error, isNull);
      });
    }
  }
}
