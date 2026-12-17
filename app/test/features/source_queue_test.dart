import 'dart:async';

import 'package:anima/features/catalog/source_queue.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'une reprise démarre même si les trois recherches sont occupées',
    () async {
      final queue = SourceQueue();
      final gate = Completer<int?>();
      final started = <String>[];
      Future<int?> schedule(String id, int priority) =>
          queue.run(id, priority, () => true, () {
            started.add(id);
            return gate.future;
          });
      final jobs = [for (var i = 0; i < 4; i++) schedule('card$i', 5)];
      await Future<void>.delayed(Duration.zero);
      expect(started, ['card0', 'card1', 'card2']);
      jobs.addAll([schedule('card3', 0), schedule('other', 0)]);
      await Future<void>.delayed(Duration.zero);
      final during = List.of(started);
      gate.complete(1);
      await Future.wait(jobs);
      expect(during, ['card0', 'card1', 'card2', 'card3']);
      expect(started, [...during, 'other']);
    },
  );

  test('un enrichissement ou un lot de saison ne relance pas une tuile vide ou en panne', () async {
    final queue = SourceQueue();
    var calls = 0;
    Future<int?> empty() async {
      calls++;
      return 0;
    }

    Future<int?> failed() async {
      calls++;
      throw Exception('hors ligne');
    }

    for (final priority in [1, 2, 1]) {
      expect(await queue.run('a', priority, () => true, empty), 0);
      await expectLater(
        queue.run('b', priority, () => true, failed),
        throwsException,
      );
    }
    expect(calls, 2);
  });
  test('une fiche passe devant les cartes, mutualise et abandonne les tâches quittées', () async {
    final queue = SourceQueue();
    final barrier = Completer<int?>();
    final requests = <String>[];
    var active = true;
    Future<int?> schedule(
      String id,
      int priority, {
      bool cancellable = false,
    }) => queue.run(id, priority, () => !cancellable || active, () async {
      requests.add(id);
      if (id.startsWith('block')) return barrier.future;
      return 2;
    });
    final pending = [
      schedule('block1', 1),
      schedule('block2', 1),
      schedule('block3', 1),
    ];
    await Future<void>.delayed(Duration.zero);
    expect(requests, ['block1', 'block2', 'block3']);
    final jobs = [
      schedule('home', 5),
      schedule('gone', 3, cancellable: true),
      schedule('visible', 4),
      schedule('visible', 1),
      schedule('resume', 0),
    ];
    active = false;
    barrier.complete(3);
    await Future.wait(pending);
    expect(await Future.wait(jobs), [2, null, 2, 2, 2]);
    expect(requests.skip(3), ['resume', 'visible', 'home']);
  });
}
