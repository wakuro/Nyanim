import 'package:anima/core/result.dart';
import 'package:anima/domain/entities/episode.dart';
import 'package:anima/features/player/playback_recovery.dart';
import 'package:flutter_test/flutter_test.dart';

EpisodeSource source(String id, List<String> audio) => EpisodeSource(
  id: id,
  infoHash: id,
  magnetUri: '',
  resolution: '1080p',
  videoCodec: 'h264',
  audioCodec: 'aac',
  languageKind: 'multi',
  sourcePlatform: '',
  sizeBytes: 0,
  seeders: 1,
  leechers: 0,
  audioLangs: audio,
);

void main() {
  test('essaie les VO disponibles puis la VF même après deux échecs', () async {
    final attempted = <String>[];
    final result = await tryPlaybackSources(
      [
        source('vo1', ['ja']),
        source('vf', ['fr']),
        source('vo2', ['ja']),
      ],
      wantedAudio: 'ja',
      open: (candidate, _) async {
        attempted.add(candidate.id);
        return candidate.id == 'vf' ? null : sourceUnavailable;
      },
    );
    expect(attempted, ['vo1', 'vo2', 'vf']);
    expect(result, isNull);
  });
  test(
    'une réponse de préparation illisible devient une erreur réessayable',
    () async {
      final error = await tryPlaybackSources([
        source('a', ['fr']),
      ], open: (_, _) async => throw const FormatException('invalide'));
      expect(error, isNotNull);
      expect(error!.message, isNot(contains('FormatException')));
    },
  );
  test(
    'essaie une autre version compatible après un échec propre à la source',
    () async {
      final initial = source('a', ['fr']);
      final replacement = source('c', ['fr']);
      final attempted = <String>[];
      final error = await tryPlaybackSources(
        [
          initial,
          initial,
          source('b', ['ja']),
          replacement,
        ],
        wantedAudio: 'fr',
        open: (candidate, _) async {
          attempted.add(candidate.id);
          return candidate == initial ? sourceUnavailable : null;
        },
      );
      expect(error, isNull);
      expect(attempted, ['a', 'c']);
    },
  );

  test(
    'une API déconnectée ne bloque pas la lecture par un autre plugin',
    () async {
      final attempted = <String>[];
      final error = await tryPlaybackSources(
        [
          source('api:instance:a', ['fr']),
          source('api:instance:b', ['fr']),
          source('nyaa:c', ['fr']),
        ],
        wantedAudio: 'fr',
        open: (candidate, _) async {
          attempted.add(candidate.id);
          if (candidate.id.startsWith('api:')) {
            return const AppFailure(
              code: 'unauthenticated',
              message: '',
              statusCode: 401,
            );
          }
          return null;
        },
      );
      expect(error, isNull);
      expect(attempted, ['api:instance:a', 'nyaa:c']);
    },
  );
  test('une erreur de session interrompt les tentatives', () async {
    final attempted = <String>[];
    const auth = AppFailure(
      code: 'unauthenticated',
      message: '',
      statusCode: 401,
    );
    final error = await tryPlaybackSources(
      [
        source('a', ['fr']),
        source('b', ['fr']),
      ],
      open: (candidate, _) async {
        attempted.add(candidate.id);
        return auth;
      },
    );
    expect(error, auth);
    expect(attempted, ['a']);
  });
  test('choix manuel indisponible puis MULTI avec VF seule : essayer les autres VO avant la VF', () async {
    final attempts = <String>[];
    final manual = source('b', ['fr']);
    final error = await tryPlaybackSources(
      [
        source('api:x:multi', ['ja', 'fr']),
        source('api:x:vo', ['ja']),
        manual,
      ],
      manual: manual,
      open: (candidate, lang) async {
        attempts.add('${candidate.id}/$lang');
        if (candidate == manual) return sourceUnavailable;
        return lang == 'ja' ? incompatibleTracks : null;
      },
    );
    expect(error, isNull);
    expect(attempts, [
      'b/fr',
      'api:x:multi/ja',
      'api:x:vo/ja',
      'api:x:multi/fr',
    ]);
  });
}
