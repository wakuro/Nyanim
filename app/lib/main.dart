import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/config/app_config.dart';
import 'core/di/providers.dart';
import 'core/preview/demo_overrides.dart';
import 'core/router/app_router.dart';
import 'core/theme/app_theme.dart';
import 'core/theme/appearance_controller.dart';
import 'core/theme/desktop_icon.dart';
import 'data/remote/api_client.dart';
import 'data/repositories/first_run_store.dart';
import 'data/sources/plugins.dart';
import 'features/home/home_controller.dart';
import 'features/onboarding/first_run_library.dart';
import 'features/search/browse_index.dart';
import 'features/simulcast/simulcast_controller.dart';
import 'features/sync/sync_scheduler.dart';
import 'shared/widgets/media/artwork_scope.dart';

/// Rien, dans ce fichier, ne doit pouvoir empêcher `runApp`.
///
/// Une exception levée ici avant le premier rendu ne produit pas d'écran
/// d'erreur Flutter : elle produit une **fenêtre noire**, sans le moindre
/// indice pour l'utilisateur. L'initialisation du lecteur vidéo et le
/// remplissage du jeu de démonstration sont donc isolés : s'ils échouent,
/// l'application démarre quand même, dégradée mais utilisable.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    final license = await rootBundle.loadString('assets/fonts/Inter-OFL.txt');
    yield LicenseEntryWithLineBreaks(const ['Inter'], license);
  });

  final config = AppConfig.fromEnvironment();

  try {
    MediaKit.ensureInitialized();
  } catch (error, stack) {
    // Bibliothèques natives absentes : tout marche sauf la lecture.
    debugPrint('Lecteur vidéo indisponible : $error');
    debugPrintStack(stackTrace: stack);
  }

  final container = ProviderContainer(
    overrides: config.demo ? demoOverrides() : const [],
  );

  if (!config.demo && !config.hasAccountServer) {
    try {
      final saved = (await SharedPreferences.getInstance()).getString(
        'account.server',
      );
      if (saved != null) {
        container.read(accountServerProvider.notifier).state = apiOrigin(saved);
      }
    } catch (_) {
      /* Le profil local reste disponible. */
    }
  }
  if (config.demo) {
    try {
      await seedDemo(container);
    } catch (error, stack) {
      debugPrint('Jeu de démonstration non chargé : $error');
      debugPrintStack(stackTrace: stack);
    }
  }

  runApp(
    UncontrolledProviderScope(container: container, child: const NyanimApp()),
  );
}

final _firstLaunch = FutureProvider.autoDispose<bool>(
  (ref) => FirstRunStore.detect(guestDatabaseFile),
);

class NyanimApp extends ConsumerStatefulWidget {
  const NyanimApp({super.key});

  @override
  ConsumerState<NyanimApp> createState() => _NyanimAppState();
}

class _NyanimAppState extends ConsumerState<NyanimApp> {
  static const home = (route: '/home', origin: null);
  AccountEntry entry = home;

  @override
  Widget build(BuildContext context) {
    final config = ref.watch(appConfigProvider);
    if (config.demo) return const _SessionApp();
    final restored = ref.watch(sessionChangesProvider);
    if (restored.isLoading) return const SizedBox.shrink();
    final session = restored.valueOrNull;
    if (session != null) entry = home;
    final welcome = session == null ? ref.watch(_firstLaunch) : null;
    if (welcome?.isLoading == true) return const SizedBox.shrink();
    // Un conteneur indépendant jette aussi les anciennes valeurs des
    // FutureProvider/StreamProvider, même lorsqu'un résultat arrive en retard.
    return _SessionScope(
      key: ValueKey((session, config.apiBaseUrl)),
      overrides: [
        entryRouteProvider.overrideWithValue(entry),
        selectAccountServerProvider.overrideWithValue((url, route) {
          entry = route;
          ref.invalidate(_firstLaunch);
          ref.read(accountServerProvider.notifier).state = url;
        }),
        appConfigProvider.overrideWithValue(config),
        appearanceControllerProvider.overrideWithValue(
          ref.watch(appearanceControllerProvider),
        ),
        authRepositoryProvider.overrideWithValue(
          ref.watch(authRepositoryProvider),
        ),
        tokenStorageProvider.overrideWithValue(ref.watch(tokenStorageProvider)),
        accountSessionProvider.overrideWithValue(session),
        if (welcome?.valueOrNull == true)
          needsOnboardingProvider.overrideWith((_) => true),
      ],
    );
  }
}

class _SessionScope extends StatefulWidget {
  const _SessionScope({required super.key, required this.overrides});

  final List<Override> overrides;

  @override
  State<_SessionScope> createState() => _SessionScopeState();
}

class _SessionScopeState extends State<_SessionScope> {
  late final _container = ProviderContainer(overrides: widget.overrides);

  @override
  void dispose() {
    _container.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => UncontrolledProviderScope(
    container: _container,
    child: const _SessionApp(),
  );
}

class _SessionApp extends ConsumerWidget {
  const _SessionApp();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AccountSession? session = ref.watch(accountSessionProvider);
    if (!ref.watch(appConfigProvider).demo) {
      ref.watch(sourceRefreshProvider);
      // Le même contrôleur sert à la session invitée et aux comptes. Écouter
      // son identité seule évite de reconstruire la navigation à chaque lot.
      ref.watch(simulcastProvider.notifier);
      ref.watch(releaseUpdatesProvider);
      if (!ref.watch(needsOnboardingProvider)) {
        ref.watch(firstRunLibraryProvider);
      }
    }
    if (session != null && !ref.watch(appConfigProvider).demo) {
      ref.watch(syncSchedulerProvider);
      ref.watch(resumeCacheProvider);
    }
    final router = ref.watch(routerProvider);
    final plugins = ref.watch(appConfigProvider).demo
        ? null
        : ref.watch(sourcePluginsProvider).valueOrNull;

    return ValueListenableBuilder(
      valueListenable: ref.watch(appearanceControllerProvider),
      builder: (context, appearance, _) => MaterialApp.router(
        title: 'Nyanim',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light(seed: appearance.palette.seed),
        darkTheme: AppTheme.dark(seed: appearance.palette.seed),
        themeMode: appearance.mode,
        themeAnimationDuration:
            appearance.reduceMotion || MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : kThemeAnimationDuration,
        builder: (context, child) {
          final media = MediaQuery.of(context);
          return MediaQuery(
            data: media.copyWith(
              disableAnimations:
                  media.disableAnimations || appearance.reduceMotion,
            ),
            child: ArtworkScope(
              plugins: plugins ?? const [],
              child: DesktopIcon(appearance: appearance, child: child!),
            ),
          );
        },
        routerConfig: router,
      ),
    );
  }
}

/// Les deltas ne transportent aucune fiche. Réhydrater les reprises dès que
/// le suivi est reçu, même si la bibliothèque n'a pas encore été ouverte.
final resumeCacheProvider = StreamProvider<void>((ref) {
  final db = ref.watch(databaseProvider);
  final catalog = ref.watch(catalogRepositoryProvider);
  final progress = db.episodeProgressTable;
  var active = true;
  ref.onDispose(() => active = false);
  // Les écritures dans le cache ne doivent pas relancer leur propre requête
  // lorsqu'une source ne connaît pas encore l'épisode reçu.
  return db
      .customSelect(
        '''SELECT DISTINCT p.anime_id FROM episode_progress_table p
    LEFT JOIN cached_episodes e ON e.id = p.episode_id
    WHERE e.id IS NULL AND NOT p.is_deleted AND NOT p.is_completed
    AND p.progress_seconds > 0 ORDER BY p.updated_at DESC LIMIT 20''',
        readsFrom: {progress, db.sourcePlugins},
      )
      .watch()
      .asyncMap((rows) async {
        for (final row in rows) {
          if (!active) return;
          final id = row.read<String>('anime_id');
          await catalog.getAnime(id);
        }
      });
});

/// Les modifications distantes comme locales affectent les listes déjà
/// ouvertes. Ne pas initialiser les écrans qui n'ont pas encore été visités.
final sourceRefreshProvider = Provider<void>((ref) {
  ref.listen(sourcePluginsProvider, (previous, next) {
    if (previous?.hasValue != true || !next.hasValue) return;
    if (ref.exists(homeRefreshProvider)) ref.invalidate(homeRefreshProvider);
    if (ref.exists(simulcastProvider)) ref.invalidate(simulcastProvider);
    if (ref.exists(searchRevisionProvider)) {
      ref.invalidate(searchRevisionProvider);
    }
  });
});
