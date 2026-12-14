import 'package:anima/domain/entities/episode.dart';
import 'package:anima/domain/entities/user.dart';
import 'package:anima/domain/version_policy.dart';
import 'package:anima/features/player/playback_recovery.dart';
import 'package:flutter_test/flutter_test.dart';

EpisodeSource version(
  String id,
  String kind, {
  List<String> audio = const [],
  List<String> subs = const [],
  String? group,
  String? hash,
}) => EpisodeSource(
  id: id,
  infoHash: hash ?? id,
  magnetUri: '',
  resolution: '1080p',
  videoCodec: 'avc',
  audioCodec: 'aac',
  languageKind: kind,
  sourcePlatform: 'nyaa',
  sizeBytes: 123,
  seeders: 30,
  leechers: 0,
  releaseGroup: group,
  audioLangs: audio,
  subLangs: subs,
  isDefault: true,
);

void main() {
  test('la découverte impose la VO et les sous-titres français même si la VF est préférée', () {
    final sources = [
      version('vf', 'vf'),
      version('subs anglais', 'vostfr', subs: ['eng']),
      version('sans VO', 'multi', audio: ['fr'], subs: ['fr']),
      version('sans preuve', 'multi'),
      version('audio inconnu', 'multi', subs: ['fr']),
      version('deux doublages', 'multi', audio: ['en', 'fr'], subs: ['fr']),
      version('vo', 'vostfr'),
      version('fansub', 'SUBFRENCH'),
      version('deux', 'multi', audio: ['ja', 'fr'], subs: ['fra']),
    ];
    expect(sources.where(hasVostfr).map((s) => s.id), ['vo', 'fansub', 'deux']);
    expect(rankVersions([sources[5]], const Preferences()).single.audioLangs, [
      'fr',
    ]);
  });
  for (final dub in [true, false]) {
    test(
      'reclasse le MULTI après contradiction des pistes (VF prioritaire : $dub)',
      () async {
        final sources = rankVersions([
          version('multi', 'multi', audio: ['fr', 'ja'], subs: ['fr']),
          version('autre', dub ? 'vostfr' : 'vf'),
          version('prioritaire', dub ? 'vostfr' : 'vf', group: 'Tsundere-Raws'),
        ], Preferences(preferredLangs: [dub ? 'vf' : 'vostfr']));
        final attempts = <String>[];
        await tryPlaybackSources(
          sources,
          wantedAudio: dub ? 'fr' : 'ja',
          open: (s, lang) async {
            attempts.add('${s.id}/$lang');
            return s.id == 'multi' ? incompatibleTracks : null;
          },
        );
        expect(attempts, [
          dub ? 'multi/fr' : 'multi/ja',
          dub ? 'prioritaire/ja' : 'prioritaire/fr',
        ]);
      },
    );
  }
  test('un seul classement entre instances et Nyaa, une seule recommandation par épisode', () {
    final sources = [
      version('api:a:1', 'vf', group: 'Tsundere-Raws'),
      version('api:a:2', 'multi', audio: ['eng', 'jpn'], subs: ['fre', 'eng']),
      version('api:a:3', 'vostfr', subs: ['eng']),
      version('api:a:4', 'multi', audio: ['jpn', 'fra'], subs: ['eng']),
      version('api:b:1', 'vostfr', hash: 'duplicate'),
      version('nyaa:1', 'vostfr', hash: 'DUPLICATE', group: 'Tsundere-Raws'),
      version('nyaa:2', 'vostfr'),
    ];
    final vo = rankVersions(sources, const Preferences());
    expect(vo.map((s) => s.id), [
      'nyaa:1',
      'nyaa:2',
      'api:a:2',
      'api:a:1',
      'api:a:4',
    ]);
    expect(vo.where((s) => s.isDefault).single.id, 'nyaa:1');
    expect(vo[2].audioLangs, ['ja']);
    expect(vo.last.audioLangs, ['fr']);
    final vf = rankVersions(sources, const Preferences(preferredLangs: ['vf']));
    expect(vf.map((s) => s.id), [
      'api:a:1',
      'api:a:4',
      'nyaa:1',
      'nyaa:2',
      'api:a:2',
    ]);
  });
  test(
    'MULTI : le réglage décide de la piste, sauf choix manuel disponible',
    () {
      final both = version(
        'api:a:1',
        'multi',
        audio: ['fr', 'ja'],
        subs: ['fr'],
      );
      expect(audioFor(both, preferDub: false), 'ja');
      expect(audioFor(both, preferDub: true), 'fr');
      expect(audioFor(both, preferDub: false, manual: 'fr'), 'fr');
      expect(audioFor(both, preferDub: true, manual: 'en'), 'fr');
    },
  );
}
