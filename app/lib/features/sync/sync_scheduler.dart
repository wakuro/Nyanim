import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/di/providers.dart';
import '../../core/result.dart';
import '../../domain/repositories/sync_repository.dart';

/// Ce qui fait tourner la synchronisation.
///
/// Ce qui manquait
/// ---------------
/// Rien ne la déclenchait, sinon une écriture locale — et encore, une seule
/// fois, deux secondes après. Aucun envoi au démarrage, aucune reprise après
/// un échec.
///
/// La conséquence se voyait mal et coûtait cher : la première tentative qui
/// échouait figeait tout. Quatorze modifications sont restées bloquées des
/// jours, et rien n'allait les débloquer — même après correction du défaut
/// serveur qui les refusait, puisque plus personne ne réessayait.
///
/// Ce qu'il fait
/// -------------
/// Un tour au démarrage, puis un tour par minute. Un échec ne fige plus rien :
/// il rapproche la tentative suivante au lieu de l'éloigner, parce qu'un
/// serveur momentanément occupé redevient joignable en quelques secondes, et
/// que l'utilisateur, lui, attend que ses épisodes vus arrivent sur son
/// téléphone.
class SyncScheduler {
  SyncScheduler(this._repository, this._reportFailure) {
    unawaited(_tour());
  }

  final SyncRepository _repository;
  final void Function(String?) _reportFailure;
  Timer? _timer;
  Future<void>? _enCours;
  bool _arrete = false;
  int _echecs = 0;

  /// Cadence de croisière. Une minute : la synchronisation immédiate est déjà
  /// assurée par l'anti-rebond de deux secondes qui suit chaque écriture ;
  /// ce tour-ci ne sert qu'à rattraper ce qui aurait été manqué.
  static const _cadence = Duration(minutes: 1);

  /// Reprises après échec, de plus en plus espacées.
  ///
  /// La première arrive au bout de cinq secondes : un serveur occupé le
  /// redevient vite, et faire attendre une minute pour un incident d'une
  /// seconde serait disproportionné. Au-delà, on s'espace — s'acharner sur
  /// un serveur en peine ne fait que l'enfoncer.
  static const _reprises = [
    Duration(seconds: 5),
    Duration(seconds: 20),
    Duration(seconds: 60),
    Duration(minutes: 5),
  ];

  void dispose() {
    _arrete = true;
    _timer?.cancel();
  }

  /// Force un tour immédiat — au retour du réseau, ou sur demande.
  Future<void> maintenant() => _tour();

  Future<void> _tour() => _enCours ??= _synchroniser().whenComplete(() {
    _enCours = null;
  });

  Future<void> _synchroniser() async {
    if (_arrete) return;
    _timer?.cancel();

    Result<Unit, AppFailure> resultat = await _repository.flushOutbox();
    if (!_arrete && resultat.isOk) {
      // Le delta ne part qu'une fois l'envoi passé : tirer les écritures des
      // autres appareils avant d'avoir poussé les siennes ferait résoudre
      // des conflits contre une version qu'on s'apprête à remplacer.
      resultat = await _repository.pullDelta();
    }
    if (_arrete) return;

    final echec = resultat.errorOrNull;
    _reportFailure(echec?.message);
    _echecs = echec == null ? 0 : _echecs + 1;

    final delai = echec == null
        ? _cadence
        : _reprises[(_echecs - 1).clamp(0, _reprises.length - 1)];
    _timer = Timer(delai, () => unawaited(_tour()));
  }
}

/// Ce qui a empêché la dernière synchronisation, s'il y a lieu.
///
/// Nul quand tout passe. L'interface s'en sert pour distinguer « en attente
/// d'envoi » — normal, ça partira — de « bloquée », qui demande peut-être
/// quelque chose de l'utilisateur.
final syncFailureProvider = StateProvider<String?>((ref) => null);

/// L'ordonnanceur vit dans le conteneur du compte, lecteur compris.
final syncSchedulerProvider = Provider<SyncScheduler>((ref) {
  final scheduler = SyncScheduler(ref.watch(syncRepositoryProvider), (message) {
    ref.read(syncFailureProvider.notifier).state = message;
  });
  ref.watch(accountSessionProvider)?.onClose.then((_) => scheduler.dispose());
  ref.onDispose(scheduler.dispose);
  return scheduler;
});
