import 'dart:async';
import 'dart:typed_data';

import 'package:anima/features/player/playback_recovery.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:mocktail/mocktail.dart';

class _Player extends Mock implements Player {}

class _Streams extends Mock implements PlayerStream {}

void main() {
  test('la fin confirmée se distingue d’une interruption du flux', () {
    final checkpoint = PlaybackCheckpoint(754);
    expect(checkpoint.finished(true, 1400), isFalse);
    checkpoint.observe(const Duration(seconds: 1399));
    expect(checkpoint.finished(false, 1400), isFalse);
    checkpoint.observe(Duration.zero);
    expect(checkpoint.finished(true, 1400), isTrue);
  });
  late _Player player;
  late StreamController<Duration> positions;
  late StreamController<String> errors;
  late Completer<void> cancelled;
  late PlayerState state;
  void setUpPlayer() {
    player = _Player();
    final streams = _Streams();
    positions = StreamController.broadcast();
    errors = StreamController.broadcast();
    cancelled = Completer<void>();
    state = const PlayerState(playing: true, width: 640, height: 360);
    when(() => player.stream).thenReturn(streams);
    when(() => streams.position).thenAnswer((_) => positions.stream);
    when(() => streams.error).thenAnswer((_) => errors.stream);
    when(() => player.state).thenAnswer((_) => state);
    when(() => player.screenshot()).thenAnswer((_) async => Uint8List(1));
    when(() => player.seek(const Duration(seconds: 742)))
        .thenAnswer((_) async {});
    addTearDown(positions.close);
    addTearDown(errors.close);
  }

  void at(int seconds) {
    final position = Duration(seconds: seconds);
    state = state.copyWith(position: position);
    positions.add(position);
  }

  test('une image à 0:01 ne confirme pas une reprise à 12:22', () async {
    setUpPlayer();
    bool? ready;
    final result = waitForPlaybackStart(
      player,
      startAt: 742,
      cancelled: cancelled.future,
      open: () async {},
    ).then((result) => ready = result);
    at(1);
    await Future<void>.delayed(Duration.zero);
    expect(ready, isNull);
    verify(() => player.seek(const Duration(seconds: 742))).called(1);
    at(742);
    await result.timeout(const Duration(seconds: 2));
    expect(ready, isTrue);
    expect(positions.hasListener, isFalse);
  });

  test('annuler pendant une ouverture lente libère les abonnements', () async {
    setUpPlayer();
    final opening = Completer<void>();
    final result = waitForPlaybackStart(
      player,
      startAt: 0,
      cancelled: cancelled.future,
      open: () => opening.future,
    );
    cancelled.complete();
    expect(await result.timeout(const Duration(seconds: 2)), isFalse);
    expect(errors.hasListener, isFalse);
    expect(positions.hasListener, isFalse);
    opening.complete();
  });

  test('après le repère atteint, la première image peut arriver trois secondes plus tard', () async {
    setUpPlayer();
    var frames = 0;
    when(() => player.screenshot())
        .thenAnswer((_) async => ++frames == 1 ? null : Uint8List(1));
    final result = waitForPlaybackStart(
      player,
      startAt: 742,
      cancelled: cancelled.future,
      open: () async {},
    );
    at(742);
    await Future<void>.delayed(Duration.zero);
    at(746);
    await Future<void>.delayed(Duration.zero);
    cancelled.complete();
    expect(await result, isTrue);
    verifyNever(() => player.seek(const Duration(seconds: 742)));
  });

  test('un retour manuel à zéro est sauvegardé, un zéro du moteur conserve le dernier repère', () async {
    setUpPlayer();
    final checkpoint = PlaybackCheckpoint(742);
    checkpoint.observe(Duration.zero);
    expect(checkpoint.seconds, 742);
    when(() => player.seek(Duration.zero)).thenAnswer((_) async {});
    await checkpoint.seek(player, Duration.zero);
    checkpoint.observe(Duration.zero);
    expect(checkpoint.seconds, 0);
  });

  testWidgets(
    'une erreur transitoire suivie de lecture ne propose pas de relance',
    (tester) async {
      setUpPlayer();
      var failures = 0;
      final monitor = PlaybackErrorMonitor(
        player,
        onInterrupted: () => failures++,
      );
      errors.add('decode');
      await tester.pump();
      at(2);
      await tester.pump(const Duration(seconds: 4));
      expect(failures, 0);
      errors.add('decode');
      await tester.pump();
      await tester.pump(const Duration(seconds: 4));
      expect(failures, 1);
      monitor.dispose();
    },
  );

  testWidgets('la pause et la fin normale ne déclenchent pas une relance', (
    tester,
  ) async {
    setUpPlayer();
    var failures = 0;
    final monitor = PlaybackErrorMonitor(
      player,
      onInterrupted: () => failures++,
    );
    state = state.copyWith(playing: false);
    errors.add('decode');
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    state = state.copyWith(
      playing: true,
      position: const Duration(seconds: 99),
      duration: const Duration(seconds: 100),
    );
    errors.add('decode');
    await tester.pump();
    state = state.copyWith(completed: true, playing: false);
    await tester.pump(const Duration(seconds: 4));
    expect(failures, 0);
    monitor.dispose();
  });

  test(
    'un redémarrage explicite ignore le repère mais une reprise le conserve',
    () {
      expect(playbackStartSeconds(742, 1420, restart: true), 0);
      expect(playbackStartSeconds(742, 1420, restart: false), 742);
    },
  );
}
