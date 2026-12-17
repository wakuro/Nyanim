import 'episode.dart';

/// Les genres d’AniList arrivent en anglais, ceux des fiches corrigées
/// et des instances personnelles peuvent déjà être en français.
String genreLabel(String value) => switch (value.trim().toLowerCase()) {
  'adventure' => 'Aventure',
  'comedy' => 'Comédie',
  'drama' => 'Drame',
  'fantasy' => 'Fantastique',
  'horror' => 'Horreur',
  'music' => 'Musique',
  'mystery' => 'Mystère',
  'psychological' => 'Psychologique',
  'sci-fi' => 'Science-fiction',
  'slice of life' => 'Tranche de vie',
  'sports' => 'Sport',
  'supernatural' => 'Surnaturel',
  _ => value.trim(),
};

Set<String> genreKeys(List<String> genres) => genres
    .map((g) => genreLabel(g).toLowerCase())
    .where((g) => g.isNotEmpty && g != 'animation')
    .toSet();

/// Les versions antérieures de l’éditeur acceptaient des notes sur cent.
double? scoreOnTen(double? value) {
  if (value == null || !value.isFinite || value < 0 || value > 100) return null;
  return value > 10 ? value / 10 : value;
}

String? ratingLabel(double? value) {
  final score = scoreOnTen(value);
  return score == null || score == 0 ? null : score.toStringAsFixed(1);
}

enum WatchStatus { watching, planToWatch, completed, dropped, onHold }

WatchStatus watchStatusFromWire(String value) => switch (value) {
  'watching' => WatchStatus.watching,
  'plan_to_watch' => WatchStatus.planToWatch,
  'completed' => WatchStatus.completed,
  'dropped' => WatchStatus.dropped,
  'on_hold' => WatchStatus.onHold,
  _ => WatchStatus.planToWatch,
};

String watchStatusToWire(WatchStatus status) => switch (status) {
  WatchStatus.watching => 'watching',
  WatchStatus.planToWatch => 'plan_to_watch',
  WatchStatus.completed => 'completed',
  WatchStatus.dropped => 'dropped',
  WatchStatus.onHold => 'on_hold',
};

/// Vignette légère pour les grilles (home, recherche).
class AnimeCard {
  const AnimeCard({
    required this.id,
    this.searchGroup,
    required this.canonicalTitle,
    required this.kind,
    required this.status,
    this.titleRomaji,
    this.titleEnglish,
    this.titleNative,
    this.tmdbId,
    this.mediaType,
    this.titleFr,
    this.coverImageUrl,
    this.bannerImageUrl,
    this.bannerUhd,
    this.durationMinutes,
    this.logoImageUrl,
    this.colorHex,
    this.seasonYear,
    this.averageScore,
    this.synopsis,
    this.genres = const [],
    this.episodeCount,
  });

  final String id;

  /// Regroupement temporaire de la réponse de recherche, sans persistance.
  final String? searchGroup;
  final String canonicalTitle;
  final String? titleRomaji;
  final String? titleEnglish;
  final String? titleNative;
  final int? tmdbId;
  final String? mediaType;

  /// Titre d'exploitation francais, quand TMDB en connait un. Nul le reste
  /// du temps, et c'est l'information utile : il n'y a alors rien a preferer.
  final String? titleFr;

  /// Affiche 2:3 — grilles et rails.
  final String? coverImageUrl;

  /// La résolution est inconnue sur les anciennes API et les vignettes simples.
  final String? bannerImageUrl;
  final bool? bannerUhd;
  final int? durationMinutes;

  /// Logo détouré de l'œuvre, fond transparent. Souvent absent : TMDB ne le
  /// fournit que pour une partie du catalogue, et rarement en français.
  final String? logoImageUrl;
  final String? colorHex;
  final String kind;
  final String status;
  final int? seasonYear;
  final double? averageScore;

  /// Fournis par l’accueil enrichi ou une fiche déjà ouverte.
  final String? synopsis;
  final List<String> genres;
  final int? episodeCount;

  bool get isMovie => isMovieKind(kind);

  /// Le titre a montrer, francais d'abord.
  ///
  /// Le romaji ne passe devant que faute de mieux : c'est le nom sous lequel
  /// circulent les releases, pas celui sous lequel l'oeuvre est distribuee
  /// ici. Et le romaji lui-meme cede au titre canonique quand TMDB y a
  /// laisse des kana, illisibles pour la plupart.
  String get displayTitle {
    final fr = titleFr;
    if (fr != null && fr.isNotEmpty) return fr;
    if (titleRomaji != null && _containsCjk(titleRomaji!)) {
      return canonicalTitle;
    }
    return titleRomaji ?? canonicalTitle;
  }

  static bool _containsCjk(String s) => s.runes.any(
    (c) => (0x3040 <= c && c <= 0x30FF) || (0x4E00 <= c && c <= 0x9FFF),
  );
}

bool isMovieKind(String kind) =>
    const {'movie', 'film'}.contains(kind.toLowerCase());

/// Les œuvres qui servent de repère aux recommandations.
///
/// [disliked] peut rester vide : le rejet est facultatif, et les seuls
/// « j'aime » suffisent à orienter les suggestions. Exiger cinq titres
/// détestés pour ouvrir un compte transformerait une mise en route en corvée.
class TasteSelection {
  const TasteSelection({this.loved = const [], this.disliked = const []});

  final List<AnimeCard> loved;
  final List<AnimeCard> disliked;

  bool get isEmpty => loved.isEmpty && disliked.isEmpty;
}

/// Une œuvre proposée pendant la saisie du goût.
///
/// Elle vient du catalogue ou directement de TMDB. Ne proposer que le
/// catalogue reviendrait à demander « citez ce que vous aimez parmi ce que
/// nous avons ingesté cette semaine » : le profil décrirait notre couverture,
/// pas les goûts de la personne.
class TasteSuggestion {
  const TasteSuggestion({
    required this.tmdbId,
    required this.title,
    this.year,
    this.coverImageUrl,
    this.animeId,
  });

  final int tmdbId;
  final String title;
  final int? year;
  final String? coverImageUrl;

  /// Nul tant que l'œuvre n'est pas au catalogue : la citer suppose alors de
  /// l'importer d'abord.
  final String? animeId;

  /// Ce qui distingue deux suggestions, y compris avant tout import.
  String get key => animeId ?? 'tmdb:$tmdbId';
}

/// Une saison telle que le serveur la nomme déjà.
///
/// Un OAV n'est pas une œuvre à part : c'est une saison de l'œuvre à
/// laquelle il se rattache, avec pour titre « OAV » plutôt qu'un numéro —
/// c'est [title] qui porte cette nuance, [seasonNumber] ne sert qu'au tri et
/// au filtrage des épisodes.
class AnimeSeasonInfo {
  const AnimeSeasonInfo({
    required this.seasonNumber,
    this.title,
    this.episodeCount,
  });

  final int seasonNumber;
  final String? title;
  final int? episodeCount;

  String get displayTitle => title ?? 'Saison $seasonNumber';
}

/// Un résultat de recherche, catalogué ou seulement connu de TMDB.
///
/// [animeId] porte toute la différence. Renseigné, la fiche s'ouvre. Nul,
/// l'œuvre existe chez TMDB mais pas chez nous : il faut l'importer d'abord,
/// et c'est le fait de l'ouvrir qui le déclenche — pas la recherche, qui
/// ferait alors entrer vingt œuvres que personne n'a demandées.
class SearchHit {
  const SearchHit({
    required this.title,
    this.animeId,
    this.tmdbId,
    this.mediaType = 'tv',
    this.matchedTitle,
    this.titleRomaji,
    this.year,
    this.coverImageUrl,
    this.bannerImageUrl,
    this.logoImageUrl,
    this.colorHex,
    this.kind = 'tv',
    this.status,
    this.averageScore,
  });

  final String title;
  final String? animeId;
  final int? tmdbId;

  /// « tv » ou « movie ». TMDB range les deux sous des identifiants
  /// indépendants : sans cette précision, importer un film ferait entrer la
  /// série qui porte le même numéro.
  final String mediaType;

  /// Variante correspondant à la saisie, pas nécessairement le romaji.
  final String? matchedTitle;
  final String? titleRomaji;
  final int? year;
  final String? coverImageUrl;
  final String? bannerImageUrl;
  final String? logoImageUrl;
  final String? colorHex;
  final String kind;
  final String? status;
  final double? averageScore;

  /// Déjà chez nous : la fiche s'ouvre sans passer par un import.
  bool get isCatalogued => animeId != null;

  /// La forme attendue par les grilles. Les résultats non catalogués
  /// empruntent l'identifiant TMDB, préfixé pour qu'aucun code ne le prenne
  /// pour un identifiant d'œuvre valide.
  AnimeCard toCard() => AnimeCard(
    id: animeId ?? 'tmdb:$mediaType:$tmdbId',
    tmdbId: tmdbId,
    mediaType: mediaType,
    canonicalTitle: title,
    kind: kind,
    status: status ?? 'releasing',
    titleRomaji: titleRomaji,
    coverImageUrl: coverImageUrl,
    bannerImageUrl: bannerImageUrl,
    logoImageUrl: logoImageUrl,
    colorHex: colorHex,
    seasonYear: year,
    averageScore: averageScore,
  );
}

/// Œuvre complète : la fiche anime n'a qu'un seul écran (`app/README.md`).
class Anime {
  const Anime({
    required this.id,
    required this.canonicalTitle,
    required this.kind,
    required this.status,
    required this.episodes,
    this.titleRomaji,
    this.titleEnglish,
    this.titleNative,
    this.titleFr,
    this.synopsis,
    this.coverImageUrl,
    this.bannerImageUrl,
    this.bannerUhd,
    this.logoImageUrl,
    this.colorHex,
    this.seasonYear,
    this.seasonName,
    this.averageScore,
    this.externalPopularity,
    this.voteCount,
    this.tagline,
    this.homepage,
    this.inProduction,
    this.originalLanguage,
    this.originCountry = const [],
    this.languages = const [],
    this.numberOfEpisodes,
    this.numberOfSeasons,
    this.episodeRunTime = const [],
    this.tmdbType,
    this.mediaType,
    this.lastAirDate,
    this.nextAiringAt,
    this.networks = const [],
    this.createdBy = const [],
    this.tmdbId,
    this.studios = const [],
    this.genres = const [],
    this.seasons = const [],
  });

  final String id;
  final String canonicalTitle;
  final String? titleRomaji;
  final String? titleEnglish;
  final String? titleNative;
  final String? titleFr;
  final String? synopsis;
  final String? coverImageUrl;
  final String? bannerImageUrl;
  final bool? bannerUhd;
  final String? logoImageUrl;
  final String? colorHex;
  final String kind;
  final String status;
  final int? seasonYear;
  final String? seasonName;
  final double? averageScore;
  final int? externalPopularity;
  final int? voteCount;
  final String? tagline;
  final String? homepage;
  final bool? inProduction;
  final String? originalLanguage;
  final List<String> originCountry;
  final List<String> languages;
  final int? numberOfEpisodes;
  final int? numberOfSeasons;
  final List<int> episodeRunTime;
  final String? tmdbType;
  final String? mediaType;
  final DateTime? lastAirDate;
  final DateTime? nextAiringAt;
  final List<String> networks;
  final List<String> createdBy;
  final int? tmdbId;
  final List<String> studios;
  final List<String> genres;
  final List<AnimeSeasonInfo> seasons;
  final List<Episode> episodes;
}

/// Une illustration proposée au choix pour une œuvre.
///
/// TMDB en publie couramment quarante par série : l'affiche japonaise, la
/// française, celle du coffret, celle du streaming. On n'en retenait qu'une,
/// élue par un classement automatique — donc jamais discutable.
class AnimeArtwork {
  const AnimeArtwork({
    required this.kind,
    required this.path,
    required this.thumbUrl,
    required this.fullUrl,
    this.lang,
    this.width,
    this.height,
    this.voteAverage,
    this.voteCount,
    this.selected = false,
  });

  /// `poster`, `backdrop`, `logo` — ou `still`, la vignette d'un épisode.
  final String kind;

  /// Chemin TMDB. C'est lui qu'on renvoie au serveur pour retenir l'image —
  /// jamais l'URL, qui dépend de la qualité demandée.
  final String path;
  final String thumbUrl;
  final String fullUrl;
  final String? lang;
  final int? width;
  final int? height;
  final double? voteAverage;
  final int? voteCount;

  /// Celle qui est affichée aujourd'hui — dit par le serveur, seul à savoir
  /// relier une image rapatriée à la vignette qui a servi à la choisir.
  final bool selected;

  AnimeArtwork copyWith({bool? selected}) => AnimeArtwork(
    kind: kind,
    path: path,
    thumbUrl: thumbUrl,
    fullUrl: fullUrl,
    lang: lang,
    width: width,
    height: height,
    voteAverage: voteAverage,
    voteCount: voteCount,
    selected: selected ?? this.selected,
  );

  /// Ce que l'interface affiche sous la vignette : la langue, à défaut la
  /// définition. Une affiche sans texte n'a pas de langue, et c'est une
  /// information en soi.
  String get label {
    final l = lang;
    if (l != null && l.isNotEmpty) return l.toUpperCase();
    return 'sans texte';
  }
}

/// L'état du sélecteur d'images d'une œuvre.
class AnimeArtworkSet {
  const AnimeArtworkSet({
    required this.animeId,
    required this.images,
    this.coverImageUrl,
    this.bannerImageUrl,
    this.logoImageUrl,
    this.defaultCoverImageUrl,
    this.defaultBannerImageUrl,
    this.defaultLogoImageUrl,
  });

  final String animeId;
  final List<AnimeArtwork> images;

  /// Ce qui est affiché aujourd'hui.
  final String? coverImageUrl;
  final String? bannerImageUrl;
  final String? logoImageUrl;

  /// Ce que « restaurer » remettrait. L'interface s'en sert pour ne pas
  /// proposer un geste sans effet.
  final String? defaultCoverImageUrl;
  final String? defaultBannerImageUrl;
  final String? defaultLogoImageUrl;

  List<AnimeArtwork> of(String kind) =>
      images.where((i) => i.kind == kind).toList();

  bool get hasOverride =>
      coverImageUrl != defaultCoverImageUrl ||
      bannerImageUrl != defaultBannerImageUrl ||
      logoImageUrl != defaultLogoImageUrl;
}

/// Ce qu'un compte a corrigé à la main sur une fiche.
///
/// Chaque champ nul veut dire **« rien à dire »**, pas « vide » : la valeur
/// du catalogue passe. C'est cette distinction qui permet à l'éditeur de ne
/// pas transformer toute la fiche de TMDB en corrections manuelles au
/// premier enregistrement.
class AnimeOverride {
  const AnimeOverride({
    required this.animeId,
    this.title,
    this.synopsis,
    this.tagline,
    this.kind,
    this.status,
    this.seasonYear,
    this.seasonName,
    this.startDate,
    this.endDate,
    this.numberOfEpisodes,
    this.episodeRunTime,
    this.averageScore,
    this.studios,
    this.genres,
    this.colorHex,
    this.coverImageUrl,
    this.bannerImageUrl,
    this.logoImageUrl,
  });

  final String animeId;
  final String? title;
  final String? synopsis;
  final String? tagline;
  final String? kind;
  final String? status;
  final int? seasonYear;
  final String? seasonName;
  final DateTime? startDate;
  final DateTime? endDate;
  final int? numberOfEpisodes;

  /// Durée d'un épisode, en minutes.
  final int? episodeRunTime;
  final double? averageScore;
  final List<String>? studios;
  final List<String>? genres;
  final String? colorHex;
  final String? coverImageUrl;
  final String? bannerImageUrl;
  final String? logoImageUrl;
}
