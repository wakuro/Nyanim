import 'package:flutter_test/flutter_test.dart';

import 'package:anima/features/player/skip_segments.dart';

/// Reconnaître un générique dans les chapitres d'un fichier.
///
/// Les bornes du fichier valent mieux que celles d'une base communautaire :
/// elles décrivent ce montage-là. Encore faut-il les lire correctement — les
/// groupes nomment leurs chapitres chacun à leur façon.
void main() {
  const duree = Duration(minutes: 24);

  Chapter ch(String titre, int minutes, [int secondes = 0]) => Chapter(
    title: titre,
    start: Duration(minutes: minutes, seconds: secondes),
  );

  test('les graphies courantes du générique sont reconnues', () {
    final segments = segmentsFromChapters([
      ch('Prologue', 0),
      ch('Opening', 1, 30),
      ch('Part A', 3),
      ch('Ending', 22),
      ch('Preview', 23, 30),
    ], duree);

    expect(segments.map((s) => s.kind), ['op', 'ed']);
    expect(segments.first.start, const Duration(minutes: 1, seconds: 30));
    expect(segments.first.end, const Duration(minutes: 3));
  });

  test('« OP » et « ED » nus, et leurs variantes françaises', () {
    final segments = segmentsFromChapters([
      ch('OP', 0, 30),
      ch('Épisode', 2),
      ch('Générique de fin', 22),
    ], duree);

    expect(segments.map((s) => s.kind), ['op', 'ed']);
  });

  test('ce qui ressemble à un générique sans en être un est ignoré', () {
    // « Preview » et « Prologue » se glissent volontiers entre les
    // chapitres ; les sauter ferait manquer de vrais passages.
    final segments = segmentsFromChapters([
      ch('Prologue', 0),
      ch('Part A', 2),
      ch('Preview', 23),
    ], duree);

    expect(segments, isEmpty);
  });

  test(
    'un chapitre de quelques secondes est un marqueur, pas un générique',
    () {
      final segments = segmentsFromChapters([
        ch('Opening', 1, 0),
        ch('Part A', 1, 5),
      ], duree);

      expect(segments, isEmpty);
    },
  );

  test('le générique de fin ne saute jamais jusqu\'au bout du fichier', () {
    // Sauter à la fin exacte terminerait l'épisode au lieu de passer le
    // générique — et la progression s'enregistrerait comme « vu » sans que
    // l'utilisateur ait vu la scène post-générique.
    final segments = segmentsFromChapters([
      ch('Part B', 10),
      ch('Ending', 22),
    ], duree);

    expect(segments.single.kind, 'ed');
    expect(segments.single.targetIn(duree), duree - const Duration(seconds: 1));
  });

  test('le segment courant se déduit de la position', () {
    final segments = segmentsFromChapters([
      ch('Opening', 1),
      ch('Part A', 2, 30),
    ], duree);

    expect(
      segmentAt(segments, const Duration(minutes: 1, seconds: 30)),
      isNotNull,
    );
    expect(segmentAt(segments, const Duration(minutes: 5)), isNull);
    // La borne haute est exclue : à la fin du générique, on n'y est plus.
    expect(
      segmentAt(segments, const Duration(minutes: 2, seconds: 30)),
      isNull,
    );
  });
}
