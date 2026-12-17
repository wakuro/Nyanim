import 'dart:async';

/// Une file par profil. Les tuiles visibles peuvent remonter une recherche
/// déjà demandée en arrière-plan, sans la relancer ni bloquer le lecteur.
class SourceQueue {
  final _pending = <String, _Job>{};
  final _running = <String, Future<int?>>{};
  // Uniquement dans cette file : les réémissions de la fiche ne doivent pas
  // déclencher une rafale en cas de panne. Le lecteur ne passe pas par ici.
  final _recent = <String, ({DateTime until, Future<int?> result})>{};
  void retry(String id) => _recent.remove(id);
  bool _scheduled = false;

  Future<int?> run(
    String id,
    int priority,
    bool Function() active,
    Future<int?> Function() load,
  ) {
    final running = _running[id];
    if (running != null) return running;
    final recent = _recent[id];
    if (recent != null && recent.until.isAfter(DateTime.now())) {
      return recent.result;
    }
    final job = _pending.putIfAbsent(id, _Job.new);
    job.requests.add((priority: priority, active: active, load: load));
    if (!_scheduled) {
      _scheduled = true;
      scheduleMicrotask(_drain);
    }
    return job.done.future;
  }

  void _drain() {
    _scheduled = false;
    // Une place de secours pour la reprise de la fiche ouverte. Les lots et
    // les cartes restent limités à trois recherches simultanées.
    while (_running.length < 4 && _pending.isNotEmpty) {
      String? id;
      _Request? next;
      _pending.removeWhere((key, job) {
        job.requests.removeWhere((r) => !r.active());
        if (job.requests.isEmpty) {
          job.done.complete(null);
          return true;
        }
        for (final request in job.requests) {
          if (next == null || request.priority < next!.priority) {
            next = request;
            id = key;
          }
        }
        return false;
      });
      final key = id;
      if (key == null || (_running.length == 3 && next!.priority != 0)) return;
      final job = _pending.remove(key)!;
      _running[key] = job.done.future;
      job.done.complete(
        Future<int?>.sync(next!.load).whenComplete(() {
          _recent.remove(key);
          _recent[key] = (
            until: DateTime.now().add(const Duration(seconds: 30)),
            result: job.done.future,
          );
          if (_recent.length > 256) _recent.remove(_recent.keys.first);
          _running.remove(key);
          _drain();
        }),
      );
    }
  }
}

typedef _Request = ({
  int priority,
  bool Function() active,
  Future<int?> Function() load,
});

class _Job {
  final done = Completer<int?>();
  final requests = <_Request>[];
}
