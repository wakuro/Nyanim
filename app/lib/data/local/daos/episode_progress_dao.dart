import 'package:drift/drift.dart';

import '../database.dart';

part 'episode_progress_dao.g.dart';

@DriftAccessor(tables: [EpisodeProgressTable])
class EpisodeProgressDao extends DatabaseAccessor<AppDatabase>
    with _$EpisodeProgressDaoMixin {
  EpisodeProgressDao(super.db);

  Stream<EpisodeProgressTableData?> watchByEpisode(String episodeId) {
    return (select(
      episodeProgressTable,
    )..where((t) => t.episodeId.equals(episodeId))).watchSingleOrNull();
  }

  Future<EpisodeProgressTableData?> getByEpisode(String episodeId) {
    return (select(
      episodeProgressTable,
    )..where((t) => t.episodeId.equals(episodeId))).getSingleOrNull();
  }

  /// Toutes les progressions d'une œuvre — la fiche anime en a besoin d'un
  /// coup pour dessiner ses barres de reprise sans une requête par ligne.
  Stream<List<EpisodeProgressTableData>> watchByAnime(String animeId) {
    return (select(episodeProgressTable)
          ..where((t) => t.animeId.equals(animeId) & t.isDeleted.equals(false)))
        .watch();
  }

  Future<void> upsert(EpisodeProgressTableCompanion entry) {
    return into(episodeProgressTable).insertOnConflictUpdate(entry);
  }

  /// Fusionne un delta serveur en respectant les deux règles non-LWW :
  /// `isCompleted` collant, et on n'écrase jamais avec un état plus ancien.
  Future<void> upsertIfNewer(EpisodeProgressTableData incoming) async {
    final existing = await getByEpisode(incoming.episodeId);
    if (existing == null) {
      await into(
        episodeProgressTable,
      ).insertOnConflictUpdate(incoming.toCompanion(true));
      return;
    }
    if (!incoming.updatedAt.isAfter(existing.updatedAt)) return;
    final sticky = existing.isCompleted || incoming.isCompleted;
    await into(episodeProgressTable).insertOnConflictUpdate(
      incoming.toCompanion(true).copyWith(isCompleted: Value(sticky)),
    );
  }
}
