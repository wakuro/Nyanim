import 'anime.dart';

// Certaines pages localisées servent le texte anglais quand la traduction
// manque. Exiger un indice positif, même pour les anciennes valeurs en cache.
final _frenchWord = RegExp(
  r"(?:^|[^a-zà-ÿ])(?:le|les|des|du|un|une|dans|avec|pour|par|aux|au|sur|chez|ses|leur|leurs|son|sa|est|sont|ont|il|elle|ils|elles|ce|cette|ces|qui|que|mais|et|ou|enfin|alors|après|avant|quand|pendant|tandis|va|se|ne|pas|fait|doit|peut|tout|tous|plus|nous|vous|mais|sans|vers|entre|face à|contre|dès|découvre|retrouve|épisode|résumé|fin|départ|saison)(?![a-zà-ÿ])|(?:^|\s)(?:l|s|d|qu|n|c|j)['’]|[àâçèêëîïôùûœ]",
);
final _foreignWord = RegExp(
  r'\b(?:the|they|he|she|his|her|their|and|with|when|while|from|into|is|are|has|have|for|to|of|that|this|but|will|must|finds|after|about|returns|meets|discovers|faces|begins|fights|el|los|las|una|su|sus|ha|hay|del|con|para|por|como|pero|cuando|che|della|gli|der|das|und|ist|mit|uma|sua|com)\b',
);
final _frenchEnding = RegExp(
  r'(?:ée?s?|eux|euse|euses|ent-ils|èrent|aient|eaux)(?![a-zà-ÿ])',
);
// Employés seuls, ces mots sont aussi des noms propres ou des mots courants
// dans les langues de repli des fournisseurs.
final _ambiguousWord = RegExp(
  r'\b(?:son|un|que|se|sa|va|fin|par|plus|est|il)\b',
);

String? frenchEpisodeSummary(String? raw) {
  final text = raw?.trim();
  if (text == null || text.isEmpty) return null;
  final lower = text.toLowerCase();
  if (lower.startsWith('nous ne disposons pas de synopsis') ||
      lower.startsWith('aucun résumé') ||
      lower.startsWith('aucun synopsis')) {
    return null;
  }
  final french =
      _frenchWord.allMatches(lower).length +
      (_frenchEnding.hasMatch(lower) ? 1 : 0);
  if (french == 1 && _ambiguousWord.hasMatch(lower)) return null;
  return french > 0 && french > _foreignWord.allMatches(lower).length
      ? text
      : null;
}

class Episode {
  const Episode({
    required this.id,
    required this.seasonNumber,
    required this.episodeNumber,
    this.title,
    this.titleFr,
    this.thumbnailUrl,
    this.durationSeconds,
    this.sourceCount = 0,
    this.progressSeconds,
    this.isCompleted = false,
    this.airDate,
    this.synopsis,
    this.overview,
    this.overviewFr,
    this.stillImageUrl,
    this.tmdbVoteAverage,
    this.tmdbVoteCount,
  });

  final String id;
  final int seasonNumber;
  final int episodeNumber;
  final String? title;
  final String? titleFr;
  final String? thumbnailUrl;
  final int? durationSeconds;

  /// Date de diffusion — sert uniquement au calendrier « Simulcast ».
  final DateTime? airDate;
  final String? synopsis;
  final String? overview;
  final String? overviewFr;
  String? get frenchSummary =>
      frenchEpisodeSummary(overviewFr) ??
      frenchEpisodeSummary(overview) ??
      frenchEpisodeSummary(synopsis);
  final String? stillImageUrl;
  final double? tmdbVoteAverage;
  final int? tmdbVoteCount;

  /// Indication de la fiche. Les plugins recherchent les versions à la demande.
  final int sourceCount;
  final int? progressSeconds;
  final bool isCompleted;
}

/// L'état du sélecteur de vignette d'un épisode.
///
/// Les images sont de deux familles : `still`, les vignettes de l'épisode,
/// et `backdrop`, les bannières de l'œuvre — seules à proposer quand TMDB
/// n'a encore aucune vignette pour un épisode tout juste diffusé.
class EpisodeArtworkSet {
  const EpisodeArtworkSet({
    required this.episodeId,
    required this.images,
    this.stillImageUrl,
    this.defaultStillImageUrl,
  });

  final String episodeId;
  final List<AnimeArtwork> images;
  final String? stillImageUrl;

  /// Ce que « restaurer » remettrait.
  final String? defaultStillImageUrl;
}

/// Ce qu'un compte a corrigé à la main sur un épisode. Un champ nul veut
/// dire « rien à dire » : la valeur du catalogue passe.
class EpisodeOverride {
  const EpisodeOverride({
    required this.episodeId,
    this.title,
    this.synopsis,
    this.airDate,
    this.durationMinutes,
    this.stillImageUrl,
  });

  final String episodeId;
  final String? title;
  final String? synopsis;
  final DateTime? airDate;
  final int? durationMinutes;
  final String? stillImageUrl;
}

/// Une variante lisible d'un épisode (torrent).
class EpisodeSource {
  const EpisodeSource({
    required this.id,
    required this.infoHash,
    required this.magnetUri,
    required this.resolution,
    required this.videoCodec,
    required this.audioCodec,
    required this.languageKind,
    required this.sourcePlatform,
    required this.sizeBytes,
    required this.seeders,
    required this.leechers,
    this.audioLangs = const [],
    this.subLangs = const [],
    this.flags = const [],
    this.releaseGroup,
    this.isDefault = false,
    this.swarmHealth = 'poor',
    this.supportsInlineLanguageSwitch = false,
    this.priorityWithinVersion = 0,
  });

  final String id;
  final String infoHash;
  final String magnetUri;
  final String resolution;
  final String videoCodec;
  final String audioCodec;
  final String languageKind;
  final List<String> audioLangs;
  final List<String> subLangs;
  final String sourcePlatform;
  final int sizeBytes;
  final int seeders;
  final int leechers;
  final List<String> flags;
  int? get seasonBatchStart {
    final flag = flags.where((s) => s.startsWith('season_start:')).firstOrNull;
    return flag == null
        ? null
        : int.tryParse(flag.substring('season_start:'.length));
  }

  final String? releaseGroup;
  final bool isDefault;

  /// `excellent` / `good` / `fair` / `poor` — à afficher toujours : une
  /// source magnifique sans pairs ne se lit pas en P2P.
  final String swarmHealth;

  /// Piste déjà présente dans ce fichier (MULTi) : bascule instantanée.
  final bool supportsInlineLanguageSwitch;

  /// Rang local (disponibilité, groupe, qualité), indépendant de la langue.
  final int priorityWithinVersion;
}

/// Ce que le sélecteur du lecteur affiche — ne JAMAIS fusionner
/// [inlineAudioTracks] et [languagesRequiringSwitch] dans la même liste,
/// ce sont deux gestes différents (`app/README.md`).
/// Une URL de lecture, prête à être ouverte par le lecteur.
///
/// Le client ne joue **jamais** un lien `magnet:` : mpv, le moteur derrière
/// `media_kit`, n'embarque aucun client BitTorrent et ne sait pas les
/// résoudre. WebTorrent rejoint l'essaim et expose le fichier en HTTP.
class EpisodeStream {
  const EpisodeStream({
    required this.url,
    required this.infoHash,
    this.fileName,
    this.sizeBytes,
  });

  final String url;
  final String infoHash;
  final String? fileName;
  final int? sizeBytes;
}

typedef BroadcastNumbering = ({int season, int episode, int? absolute});

class EpisodeSources {
  const EpisodeSources({
    required this.episodeId,
    this.seasonNumber,
    this.episodeNumber,
    this.absoluteNumber,
    this.defaultSource,
    this.sourcesByResolution = const {},
    this.inlineAudioTracks = const [],
    this.languagesRequiringSwitch = const [],
    this.totalSources = 0,
    this.ranked = const [],
    this.preferDub = false,
  });

  final String episodeId;
  final int? seasonNumber;
  final int? episodeNumber;
  final int? absoluteNumber;
  final EpisodeSource? defaultSource;

  /// Le regroupement visuel par résolution ne détermine pas l'ordre de repli.
  final List<EpisodeSource> ranked;
  final bool preferDub;
  Iterable<EpisodeSource> get candidates => ranked.isNotEmpty
      ? ranked
      : [
          if (defaultSource != null) defaultSource!,
          ...sourcesByResolution.values.expand((group) => group),
        ];
  final Map<String, List<EpisodeSource>> sourcesByResolution;

  /// Pistes déjà dans le fichier en cours : bascule immédiate, sans
  /// téléchargement.
  final List<String> inlineAudioTracks;

  /// Langues disponibles seulement sur une AUTRE release : changer exige de
  /// démarrer un nouveau torrent, donc de prévenir l'utilisateur.
  final List<String> languagesRequiringSwitch;
  final int totalSources;
}
