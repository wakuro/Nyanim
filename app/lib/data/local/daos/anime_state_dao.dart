import 'package:drift/drift.dart';

import '../database.dart';

part 'anime_state_dao.g.dart';

@DriftAccessor(tables: [AnimeStates])
class AnimeStateDao extends DatabaseAccessor<AppDatabase>
    with _$AnimeStateDaoMixin {
  AnimeStateDao(super.db);

  Stream<List<AnimeState>> watchAll() {
    return (select(animeStates)
          ..where((t) => t.isDeleted.equals(false))
          ..orderBy([(t) => OrderingTerm.desc(t.updatedAt)]))
        .watch();
  }

  Future<AnimeState?> getById(String animeId) {
    return (select(
      animeStates,
    )..where((t) => t.animeId.equals(animeId))).getSingleOrNull();
  }

  Future<void> upsert(AnimeStatesCompanion entry) {
    return into(animeStates).insertOnConflictUpdate(entry);
  }

  /// LWW : n'écrase que si l'entrant est plus récent, sinon garde l'état
  /// local — le serveur arbitrera de toute façon au prochain flush.
  Future<void> upsertIfNewer(AnimeState incoming) async {
    final existing = await getById(incoming.animeId);
    if (existing != null && !incoming.updatedAt.isAfter(existing.updatedAt)) {
      return;
    }
    await into(animeStates).insertOnConflictUpdate(incoming.toCompanion(true));
  }
}
