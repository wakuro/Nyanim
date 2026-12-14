/// Les passages qu'on peut sauter : générique de début, générique de fin.
///
/// Deux sources, et l'ordre compte
/// -------------------------------
/// Les **chapitres du fichier** d'abord. Beaucoup de releases en embarquent
/// des nommés — « Opening », « ED », « Intro » — et ces bornes-là sont justes
/// à l'image près, puisqu'elles décrivent ce fichier et pas un autre montage.
///
/// Le serveur ensuite, pour tout le reste : il interroge AniSkip, dont les
/// bornes sont proposées et votées par des gens qui ont regardé l'épisode.
/// Elles sont bonnes le plus souvent, et parfois décalées de quelques
/// secondes — d'où un bouton qu'on propose, jamais un saut qu'on impose.
library;

/// Un passage sautable, avec ses bornes.
class SkipSegment {
  const SkipSegment({
    required this.kind,
    required this.start,
    required this.end,
  });

  /// `op` (générique de début) ou `ed` (de fin).
  final String kind;
  final Duration start;
  final Duration end;

  String get label =>
      kind == 'ed' ? 'Passer le générique de fin' : 'Passer l\'intro';

  bool contains(Duration position) => position >= start && position < end;

  /// Un générique de fin qui court jusqu'au bout du fichier n'a pas de
  /// « après » : sauter à sa fin reviendrait à terminer l'épisode. On
  /// s'arrête donc une seconde avant, ce qui laisse la lecture se conclure
  /// normalement et la progression s'enregistrer.
  Duration targetIn(Duration duration) {
    if (duration <= Duration.zero) return end;
    final limite = duration - const Duration(seconds: 1);
    return end > limite ? limite : end;
  }
}

/// Ce que les titres de chapitres emploient pour dire « générique ».
///
/// La casse, la ponctuation et la langue varient d'un groupe à l'autre —
/// « OP », « Opening », « Intro », « Générique de fin », parfois numérotés.
/// On compare donc sur des **mots** réduits, jamais sur des libellés entiers.
const _openingWords = ['op', 'opening', 'intro', 'ouverture'];
const _endingWords = ['ed', 'ending', 'outro', 'credits', 'generiques'];

/// « Générique » seul ne dit pas lequel : c'est le qualificatif qui tranche.
const _endQualifiers = ['fin', 'final', 'end'];
const _startQualifiers = ['debut', 'start', 'ouverture'];

/// Ce qui n'est **pas** un générique malgré un titre proche.
///
/// « Preview », « Next Episode », « Prologue » se glissent volontiers entre
/// les chapitres. Les sauter ferait manquer de vrais passages.
const _neverSkip = ['preview', 'prochain', 'prologue', 'part', 'partie'];

String _fold(String s) {
  const accents = {
    'é': 'e',
    'è': 'e',
    'ê': 'e',
    'à': 'a',
    'â': 'a',
    'î': 'i',
    'ï': 'i',
    'ô': 'o',
    'û': 'u',
    'ù': 'u',
    'ç': 'c',
  };
  final base = s.toLowerCase().split('').map((c) => accents[c] ?? c).join();
  return base
      .replaceAll(RegExp(r'[^a-z0-9 ]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}

String? _kindOf(String titre) {
  final mots = _fold(titre).split(' ').where((m) => m.isNotEmpty).toSet();
  if (mots.isEmpty) return null;
  if (mots.any(_neverSkip.contains)) return null;

  // « Générique » seul est ambigu — c'est presque toujours celui de fin,
  // mais « presque » ne suffit pas pour sauter du contenu. On exige donc le
  // qualificatif, quitte à ne rien proposer.
  if (mots.contains('generique')) {
    if (mots.any(_endQualifiers.contains)) return 'ed';
    if (mots.any(_startQualifiers.contains)) return 'op';
    return null;
  }

  if (mots.any(_openingWords.contains)) return 'op';
  if (mots.any(_endingWords.contains)) return 'ed';
  return null;
}

/// Un chapitre tel que mpv le décrit.
class Chapter {
  const Chapter({required this.title, required this.start});

  final String title;
  final Duration start;
}

/// Déduit les segments sautables d'une liste de chapitres.
///
/// La fin d'un chapitre est le début du suivant — mpv ne donne que les
/// débuts. Le dernier se termine à la fin du fichier.
List<SkipSegment> segmentsFromChapters(
  List<Chapter> chapters,
  Duration duration,
) {
  final segments = <SkipSegment>[];
  for (var i = 0; i < chapters.length; i++) {
    final kind = _kindOf(chapters[i].title);
    if (kind == null) continue;
    final fin = i + 1 < chapters.length ? chapters[i + 1].start : duration;
    // Un « chapitre » d'une poignée de secondes est un marqueur, pas un
    // générique : proposer de le sauter ferait clignoter un bouton.
    if (fin - chapters[i].start < const Duration(seconds: 10)) continue;
    segments.add(SkipSegment(kind: kind, start: chapters[i].start, end: fin));
  }
  return segments;
}

/// Le segment dans lequel se trouve la lecture, s'il y en a un.
SkipSegment? segmentAt(List<SkipSegment> segments, Duration position) {
  for (final s in segments) {
    if (s.contains(position)) return s;
  }
  return null;
}
