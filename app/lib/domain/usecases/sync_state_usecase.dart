import '../../core/result.dart';
import '../repositories/sync_repository.dart';

/// Purge l'outbox puis rattrape le delta serveur — la boucle recommandée par
/// `contracts/sync-protocol.md` ("à chaque reconnexion, toujours
/// `/api/sync/delta`").
class SyncStateUseCase {
  const SyncStateUseCase(this._repository);

  final SyncRepository _repository;

  Future<Result<Unit, AppFailure>> call() async {
    final flushResult = await _repository.flushOutbox();
    if (flushResult.isErr) return flushResult;
    return _repository.pullDelta();
  }
}
