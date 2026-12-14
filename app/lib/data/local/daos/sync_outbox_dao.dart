import 'package:drift/drift.dart';

import '../database.dart';

part 'sync_outbox_dao.g.dart';

@DriftAccessor(tables: [SyncOutbox, SyncCursor])
class SyncOutboxDao extends DatabaseAccessor<AppDatabase>
    with _$SyncOutboxDaoMixin {
  SyncOutboxDao(super.db);

  static const _cursorRowId = 0;

  Future<void> enqueue(SyncOutboxCompanion entry) {
    return into(syncOutbox).insert(entry);
  }

  Future<List<SyncOutboxData>> pendingBatch({int limit = 500}) {
    return (select(syncOutbox)
          ..orderBy([(t) => OrderingTerm.asc(t.id)])
          ..limit(limit))
        .get();
  }

  /// La frontière d'un lot survit à la perte de sa réponse et au redémarrage.
  Future<List<SyncOutboxData>> stageBatch() => transaction(() async {
    final end = (await _cursor())?.pendingBatchEnd;
    if (end != null) {
      return (select(syncOutbox)
            ..where((t) => t.id.isSmallerOrEqualValue(end))
            ..orderBy([(t) => OrderingTerm.asc(t.id)]))
          .get();
    }
    final pending = await pendingBatch();
    if (pending.isNotEmpty) {
      await into(syncCursor).insertOnConflictUpdate(
        SyncCursorCompanion.insert(
          id: const Value(_cursorRowId),
          pendingBatchEnd: Value(pending.last.id),
        ),
      );
    }
    return pending;
  });

  Future<Set<(OutboxEntityType, String)>> pendingEntities() async {
    final query = selectOnly(syncOutbox, distinct: true)
      ..addColumns([syncOutbox.entityType, syncOutbox.entityKey])
      ..where(
        syncOutbox.entityType.isNotValue(OutboxEntityType.watchSession.name),
      );
    return {
      for (final row in await query.get())
        (
          row.readWithConverter(syncOutbox.entityType)!,
          row.read(syncOutbox.entityKey)!,
        ),
    };
  }

  /// Nombre de mutations locales pas encore acquittées par le serveur.
  ///
  /// C'est l'unique source honnête de l'indicateur « synchronisé » de la
  /// barre de navigation : tant que l'outbox n'est pas vide, l'utilisateur a
  /// des secondes de visionnage qui n'existent que sur cet appareil.
  Stream<int> watchPendingCount() {
    final count = syncOutbox.id.count();
    return (selectOnly(
      syncOutbox,
    )..addColumns([count])).watchSingle().map((row) => row.read(count) ?? 0);
  }

  /// Nombre de modifications en file, et l'âge de la plus ancienne.
  ///
  /// Le compte seul ne dit pas si quelque chose ne va pas : une file non
  /// vide est l'état normal pendant l'aller-retour qui suit chaque geste.
  /// C'est l'ancienneté qui distingue un envoi en cours d'un envoi bloqué.
  Stream<({int pending, DateTime? oldest})> watchPendingState() {
    final count = syncOutbox.id.count();
    final oldest = syncOutbox.createdAt.min();
    return (selectOnly(
      syncOutbox,
    )..addColumns([count, oldest])).watchSingle().map(
      (row) => (pending: row.read(count) ?? 0, oldest: row.read(oldest)),
    );
  }

  Future<void> removeByIds(List<int> ids) {
    return (delete(syncOutbox)..where((t) => t.id.isIn(ids))).go();
  }

  Future<SyncCursorData?> _cursor() => (select(
    syncCursor,
  )..where((t) => t.id.equals(_cursorRowId))).getSingleOrNull();

  Future<int?> readCursor() async => (await _cursor())?.nextSyncToken;

  Future<void> writeCursor(int nextSyncToken, {bool acknowledgeBatch = false}) {
    return into(syncCursor).insertOnConflictUpdate(
      SyncCursorCompanion.insert(
        id: const Value(_cursorRowId),
        nextSyncToken: Value(nextSyncToken),
        pendingBatchEnd: acknowledgeBatch
            ? const Value(null)
            : const Value.absent(),
      ),
    );
  }
}
