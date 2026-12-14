/// Quelle piste audio, et quels sous-titres avec.
///
/// Pourquoi cette logique existe
/// -----------------------------
/// Rien ne l'appliquait : la bascule de langue changeait une étiquette dans
/// l'interface sans jamais toucher au lecteur. On pouvait donc afficher
/// « JP » en écoutant du français.
///
/// Et le sous-titrage suivait la règle de mpv telle que `media_kit` la
/// configure — `subs-with-matching-audio: yes` — qui laisse les sous-titres
/// français par-dessus une piste française. Ce n'est pas une faute de mpv :
/// c'est un réglage, et ce n'est pas celui qu'on veut ici.
///
/// La règle retenue
/// ----------------
/// * audio dans une **autre** langue que celle qu'on lit → sous-titres
///   complets, dans la langue de lecture ;
/// * audio **dans** la langue qu'on lit → seuls les sous-titres *forcés*,
///   ceux qui traduisent les panneaux et les chansons. À défaut : **aucun**.
///   Doubler un dialogue français d'un sous-titre français ne traduit rien,
///   ça occupe le bas de l'écran.
library;

import 'package:media_kit/media_kit.dart';

import '../../domain/version_policy.dart';
export '../../domain/version_policy.dart' show normalizeLang;

/// Ce qu'il faut demander au lecteur.
class TrackChoice {
  const TrackChoice({required this.audio, required this.subtitle});

  /// Nul quand aucune piste ne correspond : on laisse alors le fichier
  /// décider plutôt que d'imposer un choix arbitraire.
  final AudioTrack? audio;
  final SubtitleTrack subtitle;
}

/// Les mots qui désignent une piste forcée.
///
/// Le drapeau `forced` du conteneur existe, mais ni `media_kit` ni la liste
/// de pistes de mpv ne le remontent jusqu'ici. Le titre reste donc le seul
/// indice — et c'est en pratique le bon : les groupes de fansub nomment
/// toujours ces pistes, précisément pour qu'on les distingue.
const _forceMarkers = [
  'forc', // forced, forcé, forcés
  'signs',
  'sign &',
  's&s',
  'panneau',
  'song',
];

String? _language(String? code, String? title) =>
    normalizeLang(code) ?? _langueDuTitre(title);

bool _estForcee(SubtitleTrack t) {
  final titre = (t.title ?? '').toLowerCase();
  return _forceMarkers.any(titre.contains);
}

/// Les pistes de service — « auto » et « aucune » — que mpv range avec les
/// vraies. Les traiter comme des pistes ferait choisir « auto » comme s'il
/// s'agissait d'une langue.
bool _estReelle(dynamic t) => t.id != 'auto' && t.id != 'no';

/// Choisit la piste audio et les sous-titres qui vont avec.
///
/// [wantedAudio] est ce que l'utilisateur a demandé (« ja », « fr »), nul
/// s'il n'a rien demandé — on garde alors la piste par défaut du fichier.
/// [readingLang] est la langue dans laquelle il lit les sous-titres.
TrackChoice chooseTracks({
  required List<AudioTrack> audios,
  required List<SubtitleTrack> subtitles,
  String? wantedAudio,
  String readingLang = 'fr',
  bool allowUntagged = true,
}) {
  final pistesAudio = audios.where(_estReelle).toList();
  final pistesSubs = subtitles.where(_estReelle).toList();

  final vouluAudio = normalizeLang(wantedAudio);
  AudioTrack? audio;
  if (vouluAudio != null) {
    audio = _premiere(
      pistesAudio,
      (t) => _language(t.language, t.title) == vouluAudio,
    );
    // Une seule piste sans étiquette peut confirmer une version simple
    // annoncée par la source. Ne jamais deviner entre deux pistes MULTI.
    if (allowUntagged &&
        pistesAudio.length == 1 &&
        _language(pistesAudio.single.language, pistesAudio.single.title) ==
            null) {
      audio = pistesAudio.single;
    }
  }

  // La langue réellement entendue : celle de la piste retenue, à défaut
  // celle de la piste par défaut du fichier. C'est elle qui commande les
  // sous-titres — pas ce que l'utilisateur a demandé, qui peut n'exister
  // dans aucune piste.
  final entendue = audio == null
      ? _langueParDefaut(pistesAudio)
      : _language(audio.language, audio.title) ?? vouluAudio;

  final lecture = normalizeLang(readingLang) ?? 'fr';
  final dansLaLangue = pistesSubs
      .where((t) => _language(t.language, t.title) == lecture)
      .toList();
  // Aucun sous-titre étiqueté dans la langue de lecture : sur beaucoup de
  // VOSTFR il n'y a qu'une piste, sans étiquette. La prendre vaut mieux que
  // de laisser l'épisode sans traduction.
  final candidats = dansLaLangue.isNotEmpty
      ? dansLaLangue
      : (allowUntagged &&
                pistesSubs.length == 1 &&
                _language(
                      pistesSubs.single.language,
                      pistesSubs.single.title,
                    ) ==
                    null &&
                (pistesSubs.single.title?.trim().isEmpty ?? true)
            ? pistesSubs
            : const <SubtitleTrack>[]);

  final SubtitleTrack subtitle;
  if (entendue != null && entendue == lecture) {
    final forcee = _premiere(dansLaLangue, _estForcee);
    subtitle = forcee ?? SubtitleTrack.no();
  } else {
    subtitle =
        _premiere(candidats, (t) => !_estForcee(t)) ?? SubtitleTrack.no();
  }

  return TrackChoice(audio: audio, subtitle: subtitle);
}

T? _premiere<T>(List<T> liste, bool Function(T) test) {
  for (final e in liste) {
    if (test(e)) return e;
  }
  return null;
}

String? _langueDuTitre(String? titre) {
  if (titre == null) return null;
  for (final mot in titre.toLowerCase().split(RegExp(r'[^a-zà-ÿ]+'))) {
    if (mot == 'vostfr' || mot == 'subfrench') return 'fr';
    final code = normalizeLang(mot);
    if (const {'ja', 'fr', 'en'}.contains(code)) return code;
  }
  return null;
}

/// Les versions effectivement sélectionnables, avant d'autoriser la lecture.
Map<String, TrackChoice> playableTracks(
  Tracks tracks,
  List<String> advertised,
) {
  final choices = <String, TrackChoice>{};
  for (final language in advertised) {
    final choice = chooseTracks(
      audios: tracks.audio,
      subtitles: tracks.subtitle,
      wantedAudio: language,
      allowUntagged: advertised.length == 1,
    );
    if (choice.audio != null &&
        (language == 'fr' || choice.subtitle.id != 'no')) {
      choices[language] = choice;
    }
  }
  return choices;
}

String? _langueParDefaut(List<AudioTrack> pistes) {
  final defaut =
      _premiere(pistes, (t) => t.isDefault == true) ??
      (pistes.isEmpty ? null : pistes.first);
  return normalizeLang(defaut?.language) ??
      normalizeLang(_langueDuTitre(defaut?.title));
}
