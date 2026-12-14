import 'dart:async';

import 'package:anima/features/player/playback_recovery.dart';
import 'package:anima/features/player/player_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:mocktail/mocktail.dart';

class _Player extends Mock implements Player {}

class _Streams extends Mock implements PlayerStream {}

void main() {
  const ja = AudioTrack('1', null, 'jpn');
  const fr = AudioTrack('2', null, 'fra');
  const sub = SubtitleTrack('1', 'Full', 'fre');
  const tracks = Tracks(audio: [fr, ja], subtitle: [sub]);
  const url = 'http://localhost/video';
  late _Player player;
  late PlayerSession session;
  late PlayerState state;
  late List<Duration?> starts;
  setUpAll(() {
    registerFallbackValue(Media(url));
    registerFallbackValue(ja);
    registerFallbackValue(sub);
  });
  setUp(() {
    player = _Player();
    session = PlayerSession('ep', backend: player);
    state = const PlayerState(tracks: tracks);
    starts = [];
    when(() => player.state).thenAnswer((_) => state);
    when(() => player.open(any(), play: false)).thenAnswer((call) async {
      starts.add((call.positionalArguments.single as Media).start);
    });
    when(() => player.setAudioTrack(any())).thenAnswer((call) async {
      state = state.copyWith(
        track: state.track.copyWith(
          audio: call.positionalArguments.single as AudioTrack,
        ),
      );
    });
    when(() => player.setSubtitleTrack(any())).thenAnswer((call) async {
      state = state.copyWith(
        track: state.track.copyWith(
          subtitle: call.positionalArguments.single as SubtitleTrack,
        ),
      );
    });
    when(player.play).thenAnswer((_) async {});
  });
  test('la VF par défaut du fichier ne démarre pas avant la sélection VO ; reprise et session conservées', () async {
    final id = session.clientSessionId;
    await session.open(
      url,
      startAt: 754,
      language: 'ja',
      advertised: ['ja', 'fr'],
    );
    verifyInOrder([
      () => player.setAudioTrack(ja),
      () => player.setSubtitleTrack(sub),
      player.play,
    ]);
    expect(await session.switchInlineAudioTrack('fr'), isTrue);
    expect(state.track.audio.id, '2');
    expect(state.track.subtitle.id, 'no');
    expect(starts, [const Duration(seconds: 754)]);
    await session.open(
      '$url/2',
      startAt: 754,
      language: 'fr',
      advertised: ['fr'],
    );
    expect(starts.last, const Duration(seconds: 754));
    expect(session.clientSessionId, id);
  });
  test(
    'MULTI trompeur : aucun démarrage en VO, seule la VF reste proposée',
    () async {
      state = const PlayerState(
        tracks: Tracks(
          audio: [fr, ja],
          subtitle: [SubtitleTrack('3', null, 'eng')],
        ),
      );
      await expectLater(
        session.open(url, language: 'ja', advertised: ['ja', 'fr']),
        throwsA(same(incompatibleTracks)),
      );
      expect(session.availableAudio, ['fr']);
      verifyNever(player.play);
    },
  );
  test(
    'une arrivée tardive des pistes après annulation ne lance rien',
    () async {
      state = const PlayerState();
      final streams = _Streams();
      final waiting = Completer<void>();
      final delayed = StreamController<Tracks>(onListen: waiting.complete);
      when(() => player.stream).thenReturn(streams);
      when(() => streams.tracks).thenAnswer((_) => delayed.stream);
      final opening = session.open(url, language: 'ja', advertised: ['ja']);
      await waiting.future;
      session.cancelOpening();
      delayed.add(tracks);
      await opening;
      await delayed.close();
      verifyNever(player.play);
    },
  );
}
