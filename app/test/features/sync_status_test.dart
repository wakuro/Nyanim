/// Ce que l'indicateur de synchronisation a le droit de signaler.
///
/// Deux défauts l'ont traversé, et le second n'a été vu que par
/// l'utilisateur, des jours durant.
///
/// Il passait d'abord à l'orange dès qu'une ligne entrait dans la file —
/// c'est-à-dire à chaque épisode marqué vu, le temps d'un aller-retour. Un
/// voyant qui s'allume à chaque geste ne dit plus rien quand il compte
/// vraiment.
///
/// Puis il s'est figé. Les flux étaient imbriqués : à chaque état de la file,
/// le fournisseur rendait un flux interne — une valeur unique quand la file
/// est vide, un battement périodique sinon. Or `asyncExpand` suspend la
/// source tant que le flux interne n'est pas terminé, et un `Stream.periodic`
/// ne se termine jamais. Dès la première ligne déposée, l'indicateur cessait
/// **définitivement** d'écouter la base : il a affiché « 14 modifications
/// bloquées » longtemps après que la file se soit vidée, et rien n'aurait pu
/// le détromper.
///
/// D'où la forme de ces mesures : elles passent toutes par le vrai
/// fournisseur. Les précédentes recalculaient l'état dans une fonction
/// d'appoint, et c'est exactement pour cela qu'elles n'ont rien vu — elles
/// mesuraient une copie de la logique, pas le code qui tourne.
library;

import 'dart:async';

import 'package:anima/core/di/providers.dart';
import 'package:anima/data/local/daos/sync_outbox_dao.dart';
import 'package:anima/features/sync/sync_scheduler.dart';
import 'package:anima/features/sync/sync_status.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

typedef _Etat = ({int pending, DateTime? oldest});

/// Une file qu'on pilote à la main.
class _DaoSonde implements SyncOutboxDao {
  final _controleur = StreamController<_Etat>.broadcast();

  @override
  Stream<_Etat> watchPendingState() => _controleur.stream;

  void emettre(int pending, {DateTime? oldest}) =>
      _controleur.add((pending: pending, oldest: oldest));

  void echouer() => _controleur.addError(StateError('lecture impossible'));

  Future<void> fermer() => _controleur.close();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late _DaoSonde dao;
  late ProviderContainer c;

  setUp(() {
    dao = _DaoSonde();
    c = ProviderContainer(
      overrides: [syncOutboxDaoProvider.overrideWithValue(dao)],
    );
    addTearDown(() {
      c.dispose();
      dao.fermer();
    });
  });

  /// Dépose un état dans la file et rend ce que l'en-tête afficherait.
  Future<SyncStatus> etatPour({required int pending, Duration? age}) async {
    // Lire avant d'émettre : le fournisseur s'abonne à la construction, et
    // une diffusion sans abonné se perd.
    c.read(syncStatusProvider);
    dao.emettre(
      pending,
      oldest: age == null ? null : DateTime.now().subtract(age),
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    return c.read(syncStatusProvider).requireValue;
  }

  test('une file vide ne garantit pas la réception des autres appareils', () async {
    final status = await etatPour(pending: 0);
    expect(status.health, SyncHealth.idle);
    expect(status.isHealthy, isTrue);
    expect(status.label, 'Aucune modification en attente');
  });

  test('une file vide ne masque pas un échec de synchronisation', () async {
    c.read(syncFailureProvider.notifier).state = 'Serveur injoignable.';
    final status = await etatPour(pending: 0);
    expect(status.isHealthy, isFalse);
    expect(status.label, contains('indisponible'));
    expect(status.label, contains('Serveur injoignable.'));
    c.read(syncFailureProvider.notifier).state = null;
    await pumpEventQueue();
    expect(c.read(syncStatusProvider).requireValue.health, SyncHealth.idle);
  });

  test('une erreur de lecture invalide le dernier compte jusqu’à la reprise', () async {
    await etatPour(pending: 1, age: Duration.zero);
    dao.echouer();
    await pumpEventQueue();
    expect(c.read(syncStatusProvider).hasError, isTrue);
    dao.emettre(0);
    await pumpEventQueue();
    expect(c.read(syncStatusProvider).requireValue.health, SyncHealth.idle);
  });

  test('un envoi en cours reste au vert', () async {
    // L'état normal juste après un geste : la ligne part dans la seconde.
    final status = await etatPour(pending: 3, age: const Duration(seconds: 2));
    expect(status.health, SyncHealth.sending);
    expect(status.isHealthy, isTrue);
  });

  test('une file qui ne se vide plus alerte', () async {
    final status = await etatPour(
      pending: 3,
      age: kSyncStaleAfter + const Duration(minutes: 1),
    );
    expect(status.health, SyncHealth.stalled);
    expect(status.isHealthy, isFalse);
    expect(status.label, contains('ne passe plus'));
  });

  test('juste en deçà du seuil, on laisse sa chance à l\'envoi', () async {
    final status = await etatPour(
      pending: 1,
      age: kSyncStaleAfter - const Duration(seconds: 2),
    );
    expect(status.isHealthy, isTrue);
  });

  test('le libellé s\'accorde au nombre', () async {
    expect(
      (await etatPour(pending: 1, age: Duration.zero)).label,
      '1 modification en attente d’envoi',
    );
    expect(
      (await etatPour(pending: 4, age: Duration.zero)).label,
      '4 modifications en attente d’envoi',
    );
  });

  test('une file qui se vide ramène l\'indicateur au vert', () async {
    final vus = <SyncStatus>[];
    final sub = c.listen(syncStatusProvider, (_, suivant) {
      final v = suivant.valueOrNull;
      if (v != null) vus.add(v);
    }, fireImmediately: true);
    addTearDown(sub.close);

    // Quatorze en attente, déposées il y a longtemps : l'état exact où
    // l'ancien fournisseur se figeait pour de bon.
    dao.emettre(14, oldest: DateTime.now().subtract(const Duration(hours: 2)));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(vus.last.health, SyncHealth.stalled);
    expect(vus.last.pending, 14);

    // La file se vide. C'est cette émission-là qui n'arrivait plus.
    dao.emettre(0);
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(vus.last.health, SyncHealth.idle);
    expect(vus.last.pending, 0);
    expect(vus.last.label, 'Aucune modification en attente');
  });

  test('le motif de l\'échec rejoint le libellé bloqué', () async {
    // « Bloquée » sans motif laisse deviner : hors ligne ? compte expiré ?
    c.read(syncFailureProvider.notifier).state = 'Serveur injoignable.';
    final status = await etatPour(
      pending: 2,
      age: kSyncStaleAfter + const Duration(minutes: 1),
    );
    expect(status.label, contains('Serveur injoignable.'));
  });
}
