import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/di/providers.dart';
import '../../data/repositories/first_run_store.dart';
import '../../data/repositories/local_settings.dart';
import '../../domain/entities/anime.dart';
import '../../domain/entities/user_anime_state.dart';
import '../sync/sync_scheduler.dart';

/// L'inscription et la connexion préparent les préférences avant l'ouverture
/// de la base du compte. Seul le conteneur du profil actif écrit son suivi.
final firstRunLibraryProvider = FutureProvider<void>((ref) async {
  if (ref.watch(appConfigProvider).demo) return;
  final profile = ref.watch(profileKeyProvider);
  final session = ref.watch(accountSessionProvider);
  var active = true;
  ref.onDispose(() => active = false);
  final prefs = await SharedPreferences.getInstance();
  final key = 'welcome.library.$profile';
  if (prefs.getBool(key) == true) return;
  final ids = FirstRunStore.initialIds(prefs, profile);
  if (ids.isEmpty) return;
  final settings = await LocalSettingsRepository(profile).getPreferences();
  if (!active || settings.valueOrNull?.onboardingCompleted != true) return;

  // Le delta peut ramener un retrait ou une reprise d'un autre appareil.
  // En cas de panne, attendre la reprise de l'ordonnanceur avant de conclure
  // qu'une œuvre est absente. Aucun accès réseau pour le profil invité.
  if (session != null) {
    await ref.read(syncSchedulerProvider).maintenant();
    if (!active || session.isClosed || ref.watch(syncFailureProvider) != null) {
      return;
    }
  }
  final db = ref.read(databaseProvider);
  final sync = ref.read(syncRepositoryProvider);
  await db.transaction(() async {
    // Les suppressions font partie des choix à respecter. Ne lire que les
    // identifiants distincts, même pour une longue série déjà parcourue.
    final known = <String>{};
    for (final (query, animeId) in [
      (db.selectOnly(db.animeStates, distinct: true), db.animeStates.animeId),
      (
        db.selectOnly(db.episodeProgressTable, distinct: true),
        db.episodeProgressTable.animeId,
      ),
      (
        db.selectOnly(db.watchedSessions, distinct: true),
        db.watchedSessions.animeId,
      ),
    ]) {
      query
        ..addColumns([animeId])
        ..where(animeId.isIn(ids));
      known.addAll((await query.get()).map((row) => row.read(animeId)!));
    }
    final now = DateTime.now().toUtc();
    for (final id in ids) {
      if (known.contains(id)) continue;
      await sync.upsertAnimeState(
        UserAnimeState(
          animeId: id,
          status: WatchStatus.completed,
          totalWatchTimeSeconds: 0,
          episodesWatched: 0,
          updatedAt: now,
        ),
      );
    }
    if (!active || db.isClosing || session?.isClosed == true) {
      throw StateError('Profil fermé');
    }
  });
  if (!await prefs.setBool(key, true)) {
    throw StateError('Import de la bibliothèque non enregistré');
  }
});
