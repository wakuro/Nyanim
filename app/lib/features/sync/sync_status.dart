import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/di/providers.dart';
import 'sync_scheduler.dart';

/// Délai au-delà duquel une modification cesse d'être « en route ».
///
/// Une file non vide est l'état **normal** : chaque geste y dépose une ligne
/// que la synchronisation retire dans la seconde. Signaler cet instant comme
/// une anomalie faisait clignoter l'indicateur à chaque épisode marqué vu,
/// et lui retirait tout pouvoir d'alerte — un voyant qui s'allume sans cesse
/// finit par ne plus rien vouloir dire.
const kSyncStaleAfter = Duration(minutes: 2);

/// Cadence de réévaluation.
///
/// La base ne notifie que sur écriture : sans ce battement, une file qui
/// vieillit sans bouger — hors ligne, serveur muet — resterait éternellement
/// affichée comme « en cours ».
const kSyncTick = Duration(seconds: 20);

enum SyncHealth {
  /// La file locale est vide. Elle ne renseigne pas sur les autres appareils.
  idle,

  /// Des modifications viennent d'être déposées et s'envoient.
  sending,

  /// La file ne se vide plus.
  stalled,

  /// La dernière tentative a échoué, même si la file locale est vide.
  unavailable,
}

class SyncStatus {
  const SyncStatus({required this.pending, required this.health, this.reason});

  final int pending;
  final SyncHealth health;

  /// Ce que le serveur — ou le réseau — a répondu à la dernière tentative.
  ///
  /// « Bloquée » sans motif laisse deviner : est-ce hors ligne, un compte
  /// expiré, un serveur en panne ? Le dire ne coûte rien et évite d'aller
  /// chercher la réponse ailleurs.
  final String? reason;

  bool get isHealthy => health == SyncHealth.idle || health == SyncHealth.sending;

  String get pendingLabel => '$pending modification${pending > 1 ? 's' : ''} en attente d’envoi';

  String get label => switch (health) {
    SyncHealth.idle => 'Aucune modification en attente',
    SyncHealth.sending => pendingLabel,
    SyncHealth.unavailable =>
      'Synchronisation indisponible${reason == null ? '' : ' : $reason'}'
      '${pending > 0 ? '\n$pendingLabel' : ''}',
    SyncHealth.stalled =>
      '$pending modification${pending > 1 ? 's' : ''} bloquée${pending > 1 ? 's' : ''} : '
          '${reason ?? 'la synchronisation ne passe plus'}',
  };
}

/// L'état de la synchronisation, tel que l'en-tête l'affiche.
///
/// Pourquoi ce n'est pas un `asyncExpand`
/// --------------------------------------
/// La première version imbriquait les flux : à chaque état de la file, elle
/// rendait un flux interne — une valeur unique quand la file est vide, un
/// battement périodique sinon.
///
/// `asyncExpand` **suspend la source** tant que le flux interne n'est pas
/// terminé. Or un `Stream.periodic` ne se termine jamais. Dès que la file se
/// garnissait, l'indicateur cessait donc définitivement d'écouter la base :
/// il montrait « 14 bloquées » alors que la file s'était vidée depuis
/// longtemps, et rien n'aurait pu le détromper.
///
/// Ici les deux sources sont à plat : la base pousse quand elle change, le
/// battement pousse quand le temps passe, et l'une n'empêche jamais l'autre.
final syncStatusProvider = StreamProvider<SyncStatus>((ref) {
  final dao = ref.watch(syncOutboxDaoProvider);

  final sortie = StreamController<SyncStatus>();
  ({int pending, DateTime? oldest})? dernier;
  Timer? battement;

  void pousser() {
    final etat = dernier;
    if (sortie.isClosed || etat == null) return;
    final motif = ref.read(syncFailureProvider);
    final vieille = etat.oldest;
    final bloquee =
        vieille != null && DateTime.now().difference(vieille) > kSyncStaleAfter;
    sortie.add(
      SyncStatus(
        pending: etat.pending,
        health: switch (etat.pending) {
          > 0 when bloquee => SyncHealth.stalled,
          _ when motif != null => SyncHealth.unavailable,
          0 => SyncHealth.idle,
          _ => SyncHealth.sending,
        },
        reason: motif,
      ),
    );
  }

  // Un changement de motif ne doit pas interrompre l’écoute de la file.
  ref.listen(syncFailureProvider, (_, _) => pousser());
  final abonnement = dao.watchPendingState().listen((etat) {
    dernier = etat;
    pousser();
    battement?.cancel();
    // Le battement ne sert que tant qu'il reste quelque chose à envoyer :
    // c'est le temps qui fait basculer « en cours » vers « bloquée », pas
    // une écriture en base. File vide, plus rien à réévaluer.
    if (etat.pending > 0) {
      battement = Timer.periodic(kSyncTick, (_) => pousser());
    }
  }, onError: (Object error, StackTrace stack) {
    battement?.cancel();
    dernier = null;
    if (!sortie.isClosed) sortie.addError(error, stack);
  });

  ref.onDispose(() {
    battement?.cancel();
    abonnement.cancel();
    sortie.close();
  });

  return sortie.stream;
});
