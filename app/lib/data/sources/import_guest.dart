import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/di/providers.dart';
import '../../domain/entities/anime.dart';
import '../../domain/entities/user_anime_state.dart';
import '../../domain/repositories/sync_repository.dart';
import '../local/database.dart';
import 'plugins.dart';

Future<void> importGuest(WidgetRef ref) async {
  final session = ref.read(accountSessionProvider);
  if (session == null || session.isClosed) throw StateError('Compte fermé');
  final db = ref.read(databaseProvider);
  final sync = ref.read(syncRepositoryProvider);
  final guest = AppDatabase(fileName: guestDatabaseFile);
  try {
    await mergeGuest(guest, db, sync, () => !session.isClosed);
  } finally {
    await guest.close();
  }
}

/// À date égale on garde le compte. Une suppression dans le profil invité
/// n'est jamais une instruction d'effacer une œuvre d'un autre profil.
Future<void> mergeGuest(
  AppDatabase guest,
  AppDatabase account,
  SyncRepository sync,
  bool Function() active,
) async {
  final states = await guest.animeStateDao.watchAll().first;
  final visible = states.map((s) => s.animeId).toSet();
  final sessions = await guest.select(guest.watchedSessions).get();
  final progress = await (guest.select(
    guest.episodeProgressTable,
  )..where((t) => t.isDeleted.equals(false))).get();
  final plugins = await PluginStore(guest, localOnly: true).all();
  final store = PluginStore(account, localOnly: false);
  final ids = {
    for (final row in states) row.animeId,
    for (final row in progress) row.animeId,
  };
  final details = await Future.wait(ids.map(guest.catalogCacheDao.getAnime));
  final cards = await Future.wait(ids.map(guest.catalogCacheDao.getCard));
  await account.transaction(() async {
    if (!active()) throw StateError('Session expirée');
    // Appliquer les progressions avant les compteurs déjà agrégés du visiteur.
    final previous = {
      for (final s in states)
        s.animeId: await account.animeStateDao.getById(s.animeId),
    };
    Future<void> importStates() async {
      for (final s in states) {
        final before = previous[s.animeId];
        if (before != null && !s.updatedAt.isAfter(before.updatedAt)) continue;
        final combined = await account.animeStateDao.getById(s.animeId);
        await sync.upsertAnimeState(
          UserAnimeState(
            animeId: s.animeId,
            status: watchStatusFromWire(s.status),
            totalWatchTimeSeconds: max(
              s.totalWatchTimeSeconds,
              combined?.totalWatchTimeSeconds ?? 0,
            ),
            episodesWatched: max(
              s.episodesWatched,
              combined?.episodesWatched ?? 0,
            ),
            score: s.score,
            isFavorite: s.isFavorite,
            notes: s.notes,
            startedAt: s.startedAt,
            completedAt: s.completedAt,
            updatedAt: s.updatedAt.toUtc(),
          ),
        );
      }
    }

    for (final p in progress) {
      final before = await account.episodeProgressDao.getByEpisode(p.episodeId);
      if (before != null && !p.updatedAt.isAfter(before.updatedAt)) continue;
      await sync.upsertEpisodeProgress(
        UserEpisodeProgress(
          episodeId: p.episodeId,
          animeId: p.animeId,
          progressSeconds: p.progressSeconds,
          durationSeconds: p.durationSeconds,
          isCompleted: p.isCompleted || before?.isCompleted == true,
          completedAt: p.completedAt?.toUtc() ?? before?.completedAt?.toUtc(),
          preferredReleaseId: before?.preferredReleaseId,
          preferredAudioLang: before?.preferredAudioLang,
          preferredSubLang: before?.preferredSubLang,
          updatedAt: p.updatedAt.toUtc(),
        ),
      );
    }
    // Rejouer les cumuls plutôt que d'ajouter deux totaux potentiellement
    // communs. Chaque session a la même identité lors de l'import suivant.
    for (final session in sessions.where((s) => visible.contains(s.animeId))) {
      await sync.pushWatchSession(
        clientSessionId: session.sessionId,
        animeId: session.animeId,
        episodeId: session.episodeId,
        startedAt: session.startedAt.toUtc(),
        watchedSeconds: session.seconds,
      );
    }
    await importStates();
    final existing = await store.all();
    for (final p in plugins.where((p) => !p.deleted)) {
      final before = existing.where((other) => other.id == p.id).firstOrNull;
      if (before == null || p.updatedAt.isAfter(before.updatedAt)) {
        await store.save(
          before == null
              ? p
              : SourcePlugin.fromJson(p.toJson(), url: before.url),
        );
      }
    }
    final cached = await account.catalogCacheDao.cachedCardIds(ids.toList());
    await account.catalogCacheDao.upsertCards(
      cards.nonNulls.where((c) => !cached.contains(c.id)).toList(),
    );
    for (final anime in details.nonNulls) {
      if (await account.catalogCacheDao.getAnime(anime.id) == null) {
        await account.catalogCacheDao.upsertAnime(anime);
      }
    }
    if (!active()) throw StateError('Session expirée');
  });
}
