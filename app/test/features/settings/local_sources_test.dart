import 'package:anima/core/di/providers.dart';
import 'package:anima/core/theme/app_theme.dart';
import 'package:anima/data/remote/api_client.dart';
import 'package:anima/data/repositories/local_settings.dart';
import 'package:anima/features/settings/advanced/advanced_settings_screen.dart';
import 'package:anima/features/settings/settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Session extends Fake implements AccountSession {
  @override
  String get databaseFile => 'user.sqlite';
}

void main() {
  testWidgets('lecture : modifications et réinitialisation locales en invité', (
    t,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => const Scaffold(body: SettingsScreen()),
        ),
        GoRoute(
          path: '/settings/advanced',
          builder: (_, _) => const Scaffold(body: AdvancedSettingsScreen()),
        ),
      ],
    );
    addTearDown(router.dispose);
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          apiClientProvider.overrideWith(
            (_) => throw StateError('Aucun accès au compte'),
          ),
        ],
        child: MaterialApp.router(
          theme: AppTheme.light(),
          routerConfig: router,
        ),
      ),
    );
    await t.pumpAndSettle();
    Future<void> tap(String label) async {
      final target = find.text(label).last;
      await t.ensureVisible(target);
      await t.pumpAndSettle();
      await t.tap(target);
      await t.pumpAndSettle();
    }

    await tap('Lecture');
    expect(find.textContaining('sur cet appareil uniquement'), findsOneWidget);
    await tap('Économie de données');
    await tap('Enregistrer');
    final fresh = LocalSettingsRepository(guestDatabaseFile);
    expect((await fresh.getPreferences()).valueOrNull!.dataSaver, isTrue);
    await tap('Réglages avancés');
    await tap('Réinitialiser');
    await tap('Confirmer la réinitialisation');
    expect((await fresh.getPreferences()).valueOrNull!.dataSaver, isFalse);
  });

  for (final connected in [false, true]) {
    for (final advanced in [false, true]) {
      testWidgets(
        'Sources locales sans API de compte (connecté : $connected, avancé : $advanced)',
        (t) async {
          SharedPreferences.setMockInitialValues({});
          t.view.devicePixelRatio = 1;
          t.view.physicalSize = connected
              ? const Size(1100, 1000)
              : const Size(320, 700);
          addTearDown(t.view.reset);
          var clients = 0;
          final router = GoRouter(
            routes: [
              GoRoute(
                path: '/',
                builder: (_, _) => Scaffold(
                  body: advanced
                      ? const AdvancedSettingsScreen()
                      : const SettingsScreen(),
                ),
              ),
              GoRoute(
                path: '/settings/sources',
                builder: (_, _) => const Text('Mes sources'),
              ),
            ],
          );
          addTearDown(router.dispose);
          await t.pumpWidget(
            ProviderScope(
              overrides: [
                accountSessionProvider.overrideWithValue(
                  connected ? _Session() : null,
                ),
                apiClientProvider.overrideWith((_) {
                  clients++;
                  throw StateError('Aucun accès au compte');
                }),
              ],
              child: MaterialApp.router(
                theme: AppTheme.light(),
                routerConfig: router,
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(
                    context,
                  ).copyWith(textScaler: TextScaler.linear(connected ? 1 : 2)),
                  child: child!,
                ),
              ),
            ),
          );
          await t.pumpAndSettle();
          expect(clients, 0);
          expect(find.text('Ajouter un flux'), findsNothing);
          if (!connected) expect(find.text('Synchronisation'), findsNothing);
          final sources = find.text('Sources et extensions');
          expect(sources, findsOneWidget);
          await t.ensureVisible(sources);
          await t.pumpAndSettle();
          await t.tap(sources);
          await t.pumpAndSettle();
          expect(find.text('Mes sources'), findsOneWidget);
        },
      );
    }
  }
}
