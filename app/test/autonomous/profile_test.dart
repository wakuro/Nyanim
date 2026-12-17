import 'package:anima/core/config/app_config.dart';
import 'package:anima/core/di/providers.dart';
import 'package:anima/core/result.dart';
import 'package:anima/core/theme/app_theme.dart';
import 'package:anima/data/remote/api_client.dart';
import 'package:anima/domain/entities/anime.dart';
import 'package:anima/domain/entities/user_anime_state.dart';
import 'package:anima/domain/repositories/auth_repository.dart';
import 'package:anima/features/auth/login_screen.dart';
import 'package:anima/features/auth/register_screen.dart';
import 'package:anima/features/home/home_controller.dart';
import 'package:anima/features/library/library_screen.dart';
import 'package:anima/features/profile/profile_screen.dart';
import 'package:anima/features/sync/sync_status.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';

class _Session extends Mock implements AccountSession {}

class _Auth extends Mock implements AuthRepository {}

void main() {
  late _Auth auth;
  late _Session session;
  late int accountClients;
  late int databaseReads;
  const importLabel = 'Importer le suivi et les plugins du profil local';

  Future<void> open(
    WidgetTester t, {
    bool demo = false,
    bool connected = false,
    String server = 'https://account.test',
  }) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1440, 900);
    addTearDown(t.view.reset);
    auth = _Auth();
    accountClients = 0;
    databaseReads = 0;
    session = _Session();
    when(() => session.isClosed).thenReturn(false);
    final router = GoRouter(
      initialLocation: '/profile',
      routes: [
        GoRoute(
          path: '/profile',
          builder: (_, _) => const Scaffold(body: ProfileScreen()),
        ),
        GoRoute(path: '/auth/login', builder: (_, _) => const LoginScreen()),
        GoRoute(
          path: '/auth/register',
          builder: (_, _) => const RegisterScreen(),
        ),
        GoRoute(path: '/home', builder: (_, _) => const Text('Accueil local')),
        GoRoute(path: '/settings', builder: (_, _) => const Text('Réglages')),
        GoRoute(
          path: '/settings/taste',
          builder: (_, _) => const Text('Goûts'),
        ),
      ],
    );
    addTearDown(router.dispose);
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          appConfigProvider.overrideWithValue(
            AppConfig(
              apiBaseUrl: server,
              environment: AppEnvironment.dev,
              demo: demo,
            ),
          ),
          authRepositoryProvider.overrideWithValue(auth),
          accountSessionProvider.overrideWithValue(connected ? session : null),
          databaseProvider.overrideWith((_) {
            databaseReads++;
            throw StateError('Base indisponible');
          }),
          apiClientProvider.overrideWith((_) {
            accountClients++;
            throw StateError('Aucun accès au compte');
          }),
          if (connected)
            currentUserProvider.overrideWith(
              (_) async => {'display_name': 'Lou'},
            ),
          libraryProvider.overrideWith(
            (_) => Stream.value([
              UserAnimeState(
                animeId: 'film',
                status: WatchStatus.watching,
                totalWatchTimeSeconds: 600,
                episodesWatched: 42,
                updatedAt: DateTime(2026),
              ),
            ]),
          ),
          libraryCardsProvider.overrideWith((_) => Stream.value(const {})),
          continueWatchingProvider.overrideWith((_) => Stream.value(const [])),
          syncStatusProvider.overrideWith(
            (_) => Stream.value(
              const SyncStatus(pending: 1, health: SyncHealth.sending),
            ),
          ),
        ],
        child: MaterialApp.router(
          theme: AppTheme.light(),
          routerConfig: router,
        ),
      ),
    );
    await t.pumpAndSettle();
    if (connected) {
      ProviderScope.containerOf(t.element(find.byType(ProfileScreen)))
          .read(syncStatusProvider);
      await t.pump();
    }
  }

  Future<void> tap(WidgetTester t, String label) async {
    final target = find.text(label).last;
    await t.ensureVisible(target);
    await t.pumpAndSettle();
    await t.tap(target);
    await t.pumpAndSettle();
  }

  test(
    'une lecture directe de l’identité en invité ne crée pas de client API',
    () async {
      final container = ProviderContainer(
        overrides: [
          apiClientProvider.overrideWith(
            (_) => throw StateError('Aucun accès au compte'),
          ),
        ],
      );
      addTearDown(container.dispose);
      expect(await container.read(currentUserProvider.future), isNull);
    },
  );

  testWidgets('invité : bilan local sans /auth/me et connexion facultative', (
    t,
  ) async {
    await open(t);
    expect(accountClients, 0);
    expect(find.text('Profil local'), findsOneWidget);
    expect(find.text('Mode invité'), findsOneWidget);
    expect(find.textContaining('enregistrés sur cet appareil'), findsOneWidget);
    expect(find.text('42'), findsOneWidget);
    expect(find.text('Se déconnecter'), findsNothing);
    expect(find.text(importLabel), findsNothing);
    await tap(t, 'Se connecter');
    expect(find.byType(LoginScreen), findsOneWidget);
    expect(find.text('Continuer sans compte'), findsOneWidget);
    await tap(t, 'Pas encore de compte ? En créer un');
    expect(find.byType(RegisterScreen), findsOneWidget);
    await tap(t, 'Continuer sans compte');
    expect(find.text('Accueil local'), findsOneWidget);
    verifyNoMoreInteractions(auth);
  });

  testWidgets('inscription accessible depuis le profil invité', (t) async {
    await open(t, server: 'http://localhost:8000');
    await tap(t, 'Créer un compte');
    expect(find.byType(RegisterScreen), findsOneWidget);
    verifyNoMoreInteractions(auth);
  });

  testWidgets(
    'sans serveur, le profil propose la configuration sans appel réseau',
    (t) async {
      await open(t, server: 'https://sync.invalid');
      expect(find.text('Configurer la synchronisation'), findsOneWidget);
      expect(find.textContaining('sans compte'), findsOneWidget);
      expect(find.text('Se connecter'), findsNothing);
      expect(find.text('Créer un compte'), findsNothing);
      expect(find.text('42'), findsOneWidget);
      expect(find.text('Mes goûts'), findsOneWidget);
      await tap(t, 'Paramètres');
      expect(find.text('Réglages'), findsOneWidget);
      expect(accountClients, 0);
      verifyNoMoreInteractions(auth);
    },
  );

  testWidgets('une URL invalide permet toujours de modifier ses goûts', (
    t,
  ) async {
    await open(t, server: 'aucun serveur');
    expect(find.text('Se connecter'), findsNothing);
    await tap(t, 'Mes goûts');
    expect(find.text('Goûts'), findsOneWidget);
  });

  testWidgets('démo sans accès au compte ni transfert réel', (t) async {
    await open(t, demo: true);
    expect(accountClients, 0);
    expect(find.text('Démo'), findsOneWidget);
    expect(find.text('Se connecter'), findsNothing);
    expect(find.text('Créer un compte'), findsNothing);
    expect(find.text(importLabel), findsNothing);
  });

  testWidgets(
    'compte : confirmation de l’import puis déconnexion vers l’accueil',
    (t) async {
      await open(t, connected: true);
      expect(find.text('Lou'), findsOneWidget);
      expect(find.text('Se connecter'), findsNothing);
      expect(find.text('Créer un compte'), findsNothing);
      await tap(t, importLabel);
      expect(find.text('Importer'), findsOneWidget);
      await tap(t, 'Annuler');
      expect(find.byType(AlertDialog), findsNothing);
      expect(databaseReads, 0);
      when(() => auth.logout())
          .thenAnswer((_) async => const Result.ok(Unit.value));
      await tap(t, 'Se déconnecter');
      expect(find.textContaining('en attente'), findsOneWidget);
      verifyNever(() => auth.logout());
      await tap(t, 'Se déconnecter');
      verify(() => auth.logout()).called(1);
      expect(find.text('Accueil local'), findsOneWidget);
    },
  );

  testWidgets(
    'seul un import confirmé accède aux données et signale un échec',
    (t) async {
      await open(t, connected: true);
      await tap(t, importLabel);
      expect(databaseReads, 0);
      await tap(t, 'Importer');
      expect(databaseReads, 1);
      expect(find.textContaining('Import impossible'), findsOneWidget);
      await tap(t, importLabel);
      expect(find.text('Importer'), findsOneWidget);
    },
  );

  testWidgets(
    'une session fermée pendant la confirmation ne peut plus importer',
    (t) async {
      await open(t, connected: true);
      await tap(t, importLabel);
      when(() => session.isClosed).thenReturn(true);
      await tap(t, 'Importer');
      expect(databaseReads, 0);
      expect(find.byType(SnackBar), findsNothing);
    },
  );

  testWidgets('déconnexion annulée ou refusée : la session reste accessible', (
    t,
  ) async {
    await open(t, connected: true);
    when(() => auth.logout()).thenAnswer(
      (_) async => Result.err(AppFailure.unknown('Échec de la déconnexion.')),
    );
    await tap(t, 'Se déconnecter');
    await tap(t, 'Annuler');
    verifyNever(() => auth.logout());
    await tap(t, 'Se déconnecter');
    await tap(t, 'Se déconnecter');
    verify(() => auth.logout()).called(1);
    expect(find.text('Échec de la déconnexion.'), findsOneWidget);
    expect(find.text('Lou'), findsOneWidget);
    expect(find.text('Accueil local'), findsNothing);
  });
}
