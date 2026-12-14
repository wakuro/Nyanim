/// La synchronisation doit repartir toute seule.
///
/// Rien ne la déclenchait, sinon une écriture locale — et encore, une seule
/// fois, deux secondes après. La première tentative qui échouait figeait
/// tout : quatorze modifications sont restées bloquées des jours, et rien
/// n'allait les débloquer, même après correction du défaut serveur qui les
/// refusait, puisque plus personne ne réessayait.
library;

import 'package:anima/core/result.dart';
import 'package:anima/core/di/providers.dart';
import 'package:anima/domain/repositories/sync_repository.dart';
import 'package:anima/features/sync/sync_scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// Un dépôt qui compte les tentatives et échoue autant de fois qu'on veut.
class _DepotSonde implements SyncRepository {
  _DepotSonde({this.echecsAvantSucces = 0});

  int echecsAvantSucces;
  int envois = 0;
  int deltas = 0;

  @override
  Future<Result<Unit, AppFailure>> flushOutbox() async {
    envois++;
    if (echecsAvantSucces > 0) {
      echecsAvantSucces--;
      return Result.err(AppFailure.network('Serveur injoignable.'));
    }
    return const Result.ok(Unit.value);
  }

  @override
  Future<Result<Unit, AppFailure>> pullDelta() async {
    deltas++;
    return const Result.ok(Unit.value);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

ProviderContainer _contenant(_DepotSonde depot) {
  final c = ProviderContainer(
    overrides: [syncRepositoryProvider.overrideWithValue(depot)],
  );
  addTearDown(c.dispose);
  return c;
}

void main() {
  test('Réessayer rejoint le tour automatique en cours', () async {
    final depot = _DepotSonde();
    final scheduler = _contenant(depot).read(syncSchedulerProvider);
    await Future.wait([scheduler.maintenant(), scheduler.maintenant()]);
    expect(depot.envois, 1);
    expect(depot.deltas, 1);
  });

  test('un tour part dès la création, sans qu\'on ait rien écrit', () async {
    // C'est le point qui manquait : au démarrage, une file déjà garnie
    // restait garnie jusqu'à la prochaine action de l'utilisateur.
    final depot = _DepotSonde();
    final c = _contenant(depot);

    c.read(syncSchedulerProvider);
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(depot.envois, 1);
    expect(depot.deltas, 1, reason: 'le delta suit l\'envoi');
  });

  test('le delta ne part pas si l\'envoi a échoué', () async {
    // Tirer les écritures des autres appareils avant d'avoir poussé les
    // siennes ferait résoudre des conflits contre une version qu'on
    // s'apprête à remplacer.
    final depot = _DepotSonde(echecsAvantSucces: 1);
    final c = _contenant(depot);

    c.read(syncSchedulerProvider);
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(depot.envois, 1);
    expect(depot.deltas, 0);
  });

  test('un échec est raconté, un succès l\'efface', () async {
    final depot = _DepotSonde(echecsAvantSucces: 1);
    final c = _contenant(depot);

    c.read(syncSchedulerProvider);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(c.read(syncFailureProvider), 'Serveur injoignable.');

    await c.read(syncSchedulerProvider).maintenant();
    expect(c.read(syncFailureProvider), isNull);
  });

  test('une reprise forcée relance envoi et delta', () async {
    final depot = _DepotSonde();
    final c = _contenant(depot);

    c.read(syncSchedulerProvider);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await c.read(syncSchedulerProvider).maintenant();

    expect(depot.envois, 2);
    expect(depot.deltas, 2);
  });

  test('libérer l\'ordonnanceur arrête les tours', () async {
    final depot = _DepotSonde();
    final c = _contenant(depot);

    final scheduler = c.read(syncSchedulerProvider);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    scheduler.dispose();

    final apres = depot.envois;
    await scheduler.maintenant();
    expect(depot.envois, apres, reason: 'un ordonnanceur libéré ne parle plus');
  });
}
