import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';

import 'package:anima/features/player/track_policy.dart';

/// La règle de pistes, sur des fichiers tels qu'on en rencontre vraiment.
///
/// Deux défauts la motivent : le sélecteur de langue n'agissait pas — on
/// pouvait afficher « JP » en écoutant du français — et les sous-titres
/// français restaient affichés par-dessus une piste française, ce qui ne
/// traduit rien et occupe le bas de l'écran.
void main() {
  AudioTrack audio(String id, {String? lang, String? titre, bool? defaut}) =>
      AudioTrack(id, titre, lang, isDefault: defaut);

  SubtitleTrack sub(String id, {String? lang, String? titre}) =>
      SubtitleTrack(id, titre, lang);

  // Une release MULTI typique : deux pistes audio, deux pistes de
  // sous-titres, dont une forcée pour les panneaux.
  final audios = [
    const AudioTrack('auto', null, null),
    const AudioTrack('no', null, null),
    audio('1', lang: 'fre', titre: 'Français VF', defaut: true),
    audio('2', lang: 'jpn', titre: 'Japanese'),
  ];
  final subs = [
    const SubtitleTrack('auto', null, null),
    const SubtitleTrack('no', null, null),
    sub('3', lang: 'fre', titre: 'Full'),
    sub('4', lang: 'fre', titre: 'Forced (Signs & Songs)'),
  ];

  test('demander le japonais choisit vraiment la piste japonaise', () {
    final choix = chooseTracks(
      audios: audios,
      subtitles: subs,
      wantedAudio: 'ja',
    );

    // « ja » chez nous, « jpn » dans le fichier : sans réduction des
    // graphies, la comparaison échouait en silence et la piste française
    // par défaut restait en place.
    expect(choix.audio?.id, '2');
  });

  test('une VO garde les sous-titres complets, pas les forcés', () {
    final choix = chooseTracks(
      audios: audios,
      subtitles: subs,
      wantedAudio: 'ja',
    );

    // Une piste forcée seule ne traduit aucun dialogue : sur une VO elle
    // laisserait l'épisode incompréhensible.
    expect(choix.subtitle.id, '3');
  });
  test('une piste anglaise seule ne devient pas un sous-titre français', () {
    final choice = chooseTracks(
      audios: audios,
      subtitles: [sub('5', lang: 'eng')],
      wantedAudio: 'ja',
    );
    expect(choice.subtitle.id, 'no');
  });
  test('VF sans panneaux français : ne pas afficher les panneaux anglais', () {
    final choice = chooseTracks(
      audios: audios,
      subtitles: [sub('5', lang: 'eng', titre: 'Signs')],
      wantedAudio: 'fr',
    );
    expect(choice.subtitle.id, 'no');
  });

  test('une piste française ne garde que les sous-titres forcés', () {
    final choix = chooseTracks(
      audios: audios,
      subtitles: subs,
      wantedAudio: 'fr',
    );

    expect(choix.audio?.id, '1');
    expect(choix.subtitle.id, '4');
  });
  test(
    'une VO sans traduction complète ou une VF absente est incompatible',
    () {
      for (final tracks in [
        <SubtitleTrack>[],
        [subs.last],
        [sub('3', titre: 'English')],
      ]) {
        expect(
          chooseTracks(
            audios: audios,
            subtitles: tracks,
            wantedAudio: 'ja',
          ).subtitle.id,
          'no',
        );
      }
      expect(
        chooseTracks(
          audios: [audio('a', lang: 'jpn', titre: 'VF')],
          subtitles: subs,
          wantedAudio: 'fr',
        ).audio,
        isNull,
      );
    },
  );

  test('français sans piste forcée : aucun sous-titre', () {
    final choix = chooseTracks(
      audios: audios,
      subtitles: [
        const SubtitleTrack('auto', null, null),
        sub('3', lang: 'fre', titre: 'Full'),
      ],
      wantedAudio: 'fr',
    );

    // C'est le point de la règle : plutôt rien qu'un doublon du dialogue.
    expect(choix.subtitle.id, 'no');
  });

  test('la langue se lit dans le titre quand le conteneur se tait', () {
    // Beaucoup de releases n'étiquettent pas leurs pistes ; le titre, lui,
    // porte presque toujours la langue.
    final choix = chooseTracks(
      audios: [
        audio('1', titre: 'VF', defaut: true),
        audio('2', titre: 'Japonais 2.0'),
      ],
      subtitles: [sub('3', titre: 'VOSTFR')],
      wantedAudio: 'ja',
    );

    expect(choix.audio?.id, '2');
  });

  test('sans demande, la piste par défaut du fichier commande', () {
    final choix = chooseTracks(audios: audios, subtitles: subs);

    // Rien n'est imposé à l'audio — mais la piste par défaut est française,
    // donc les sous-titres se réduisent quand même aux forcés.
    expect(choix.audio, isNull);
    expect(choix.subtitle.id, '4');
  });

  test('une piste de sous-titres unique et muette est retenue', () {
    // Le cas le plus fréquent des VOSTFR : une seule piste, sans étiquette.
    // L'écarter laisserait l'épisode sans traduction.
    final choix = chooseTracks(
      audios: [audio('1', lang: 'jpn')],
      subtitles: [sub('2')],
      wantedAudio: 'ja',
    );

    expect(choix.subtitle.id, '2');
  });

  test('les graphies d\'une même langue se rejoignent', () {
    for (final graphie in ['fr', 'fre', 'fra', 'French', 'VF', 'fr-FR']) {
      expect(normalizeLang(graphie), 'fr', reason: graphie);
    }
    for (final graphie in ['ja', 'jpn', 'JP', 'Japanese', 'ja_JP']) {
      expect(normalizeLang(graphie), 'ja', reason: graphie);
    }
    expect(normalizeLang('und'), isNull);
    expect(normalizeLang(''), isNull);
  });
}
