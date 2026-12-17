import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';

import 'core/config/app_config.dart';
import 'core/di/providers.dart';
import 'core/preview/demo_overrides.dart';
import 'core/router/app_router.dart';
import 'core/theme/app_theme.dart';
import 'core/theme/appearance_controller.dart';
import 'core/theme/desktop_icon.dart';
import 'data/repositories/first_run_store.dart';
import 'features/home/home_controller.dart';
import 'features/onboarding/first_run_library.dart';
import 'features/search/browse_index.dart';
import 'features/simulcast/simulcast_controller.dart';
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

// Détecter le premier lancement avant que le catalogue crée sa base locale.
final _firstLaunch = FutureProvider<void>((ref) async {
  final required = await FirstRunStore.detect(guestDatabaseFile);
  ref.read(needsOnboardingProvider.notifier).state = required;
});

class NyanimApp extends ConsumerWidget {
  const NyanimApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final demo = ref.watch(appConfigProvider).demo;
    if (!demo) {
      if (ref.watch(_firstLaunch).isLoading) return const SizedBox.shrink();
      ref.watch(sourceRefreshProvider);
      // Éviter de reconstruire la navigation à chaque lot du planning.
      ref.watch(simulcastProvider.notifier);
      ref.watch(releaseUpdatesProvider);
      if (!ref.watch(needsOnboardingProvider)) {
        ref.watch(firstRunLibraryProvider);
      }
    }
    final router = ref.watch(routerProvider);
    final plugins = demo ? null : ref.watch(sourcePluginsProvider).valueOrNull;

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
