import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../domain/entities/anime.dart';
import '../../domain/repositories/catalog_repository.dart';
import '../../features/auth/login_screen.dart';
import '../../features/auth/account_gateway.dart';
import '../../features/auth/register_screen.dart';
import '../../features/browse/browse_screen.dart';
import '../../features/catalog/catalog_screen.dart';
import '../../features/home/home_screen.dart';
import '../../features/library/library_screen.dart';
import '../../features/profile/profile_screen.dart';
import '../../features/onboarding/first_run.dart';
import '../../features/player/player_screen.dart';
import '../../features/settings/advanced/advanced_settings_screen.dart';
import '../../features/settings/settings_screen.dart';
import '../../features/settings/sources_screen.dart';
import '../../features/taste/taste_settings_screen.dart';
import '../../features/simulcast/simulcast_screen.dart';
import '../../shared/widgets/app_shell.dart';
import '../di/providers.dart';

final routerProvider = Provider<GoRouter>((ref) {
  final authState = ref.watch(authStateProvider);
  final refresh = ValueNotifier(ref.read(needsOnboardingProvider));
  ref.listen(needsOnboardingProvider, (_, next) => refresh.value = next);

  final entry = ref.watch(entryRouteProvider);
  final router = GoRouter(
    initialLocation: entry.route,
    initialExtra: entry.origin,
    refreshListenable: refresh,
    redirect: (context, state) => resolveAuthRedirect(
      isAuthenticated: authState,
      needsOnboarding: refresh.value,
      location: state.matchedLocation,
    ),
    routes: [
      GoRoute(
        path: '/auth/login',
        builder: (context, state) =>
            const AccountGateway(register: false, child: LoginScreen()),
      ),
      GoRoute(
        path: '/auth/register',
        builder: (context, state) => AccountGateway(
          register: true,
          child: RegisterScreen(
            fromWelcome: state.extra == RegistrationOrigin.welcome,
          ),
        ),
      ),
      GoRoute(
        path: '/onboarding/language',
        builder: (context, state) => const FirstRunScreen(),
      ),
      for (final legacy in ['quality', 'data-saver', 'taste'])
        GoRoute(
          path: '/onboarding/$legacy',
          redirect: (_, _) => '/onboarding/language',
        ),

      // Le lecteur est **hors** de la coquille : la barre de navigation n'a
      // rien à faire au-dessus d'une vidéo en plein écran.
      GoRoute(
        path: '/player/:episodeId',
        builder: (context, state) => PlayerScreen(
          key: ValueKey(state.pathParameters['episodeId']),
          episodeId: state.pathParameters['episodeId']!,
          animeId: state.uri.queryParameters['animeId'],
          openSources: state.uri.queryParameters['sources'] == '1',
          restart: state.uri.queryParameters['restart'] == '1',
        ),
      ),

      // Tout le reste partage la barre haute, qui ne se reconstruit donc
      // jamais d'un écran à l'autre.
      ShellRoute(
        builder: (context, state, child) => AppShell(child: child),
        routes: [
          GoRoute(
            path: '/home',
            pageBuilder: (context, state) => _fade(state, const HomeScreen()),
          ),
          GoRoute(
            path: '/home/category/:key',
            redirect: (_, state) => state.extra is HomeSection ? null : '/home',
            pageBuilder: (_, state) => _fade(
              state,
              CategoryScreen(initial: state.extra! as HomeSection),
            ),
          ),
          GoRoute(
            path: '/browse',
            pageBuilder: (context, state) => _fade(
              state,
              BrowseScreen(
                filter: state.uri.queryParameters['f'],
                genre: state.uri.queryParameters['g'],
              ),
            ),
          ),
          GoRoute(
            path: '/catalog/:animeId',
            pageBuilder: (context, state) => _fade(
              state,
              CatalogScreen(
                key: ValueKey(state.uri),
                animeId: state.pathParameters['animeId']!,
                initialCard: state.extra is AnimeCard
                    ? state.extra as AnimeCard
                    : null,
                autoplay: state.uri.queryParameters['autoplay'] == '1',
              ),
            ),
          ),
          GoRoute(
            path: '/profile',
            pageBuilder: (context, state) =>
                _fade(state, const ProfileScreen()),
          ),
          GoRoute(
            path: '/library',
            pageBuilder: (context, state) =>
                _fade(state, const LibraryScreen()),
          ),
          GoRoute(
            path: '/simulcast',
            pageBuilder: (context, state) =>
                _fade(state, const SimulcastScreen()),
          ),
          GoRoute(
            path: '/settings',
            pageBuilder: (context, state) =>
                _fade(state, const SettingsScreen()),
          ),
          GoRoute(
            path: '/settings/sources',
            pageBuilder: (context, state) =>
                _fade(state, const SourcesScreen()),
          ),
          GoRoute(
            path: '/settings/taste',
            pageBuilder: (context, state) =>
                _fade(state, const TasteSettingsScreen()),
          ),
          GoRoute(
            path: '/settings/advanced',
            pageBuilder: (context, state) =>
                _fade(state, const AdvancedSettingsScreen()),
          ),
        ],
      ),
    ],
  );
  ref.onDispose(() {
    router.dispose();
    refresh.dispose();
  });
  return router;
});

/// Transition unique de toute l'application : un fondu court.
///
/// Sur bureau, le glissement latéral de Material lit comme un retour arrière
/// de téléphone et se remarque désagréablement au sein d'une coquille dont
/// la barre, elle, ne bouge pas.
CustomTransitionPage<void> _fade(GoRouterState state, Widget child) {
  return CustomTransitionPage(
    key: state.pageKey,
    transitionDuration: const Duration(milliseconds: 100),
    reverseTransitionDuration: const Duration(milliseconds: 90),
    child: state.uri.path.startsWith('/settings/')
        ? EscapeBack(fallback: '/settings', child: child)
        : child,
    transitionsBuilder: (context, animation, _, child) =>
        MediaQuery.disableAnimationsOf(context) ||
            MediaQuery.accessibleNavigationOf(context)
        ? child
        : FadeTransition(
            opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
            child: child,
          ),
  );
}

/// Logique de redirection extraite de [routerProvider] pour être testable
/// sans `BuildContext` ni `GoRouter`.
///
/// `needsOnboarding` vient de la connexion ou de l'inscription, puis est
/// effacé à la fin de l'assistant. Un démarrage hors ligne n'attend pas l'API.
String? resolveAuthRedirect({
  required bool isAuthenticated,
  required bool needsOnboarding,
  required String location,
}) {
  final atAuthGate = location == '/auth/login' || location == '/auth/register';
  final atOnboarding = location.startsWith('/onboarding');

  if (!isAuthenticated) {
    if (needsOnboarding) {
      return atAuthGate || location == '/onboarding/language'
          ? null
          : '/onboarding/language';
    }
    return atOnboarding ? '/home' : null;
  }
  if (!needsOnboarding && atOnboarding) return '/home';
  if (atAuthGate) return needsOnboarding ? '/onboarding/language' : '/home';
  if (needsOnboarding && !atOnboarding) return '/onboarding/language';
  return null;
}
