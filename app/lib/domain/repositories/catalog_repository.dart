import '../../core/result.dart';
import '../entities/anime.dart';
import '../entities/simulcast_entry.dart';
import '../entities/continue_watching.dart';
import '../entities/episode.dart';
import '../../features/player/skip_segments.dart';

abstract interface class CatalogRepository {
  /// Actualise la fiche et ses épisodes. Le contrôleur expose le cache
  /// pendant cette lecture et relance celle-ci après chaque correction.
  Future<Result<Anime, AppFailure>> getAnime(String animeId);

  /// Complète le cache avec les vignettes absentes d'un lot (50 au maximum).
  Future<Result<void, AppFailure>> cacheMissingCards(List<String> ids);

  Future<Result<EpisodeSources, AppFailure>> getEpisodeSources(
    String episodeId, {
    Future<void>? untilCancelled,
  });

  /// Demande au serveur de préparer la lecture et renvoie une URL ouvrable.
  ///
  /// Sans `releaseId`, le serveur reprend la source que le sélecteur a
  /// retenue pour les réglages du compte — celle que la fiche annonce.
  ///
  /// `position` dit **où la lecture va commencer**, en fraction du fichier
  /// (0 à 1) et non en secondes : la passerelle ne connaît que la taille du
  /// fichier en octets, jamais la durée de la vidéo. Elle ne réchauffait que
  /// les deux extrémités — l'en-tête et l'index — si bien qu'une reprise en
  /// milieu d'épisode tombait dans une zone que personne n'avait demandée.
  Future<Result<EpisodeStream, AppFailure>> prepareStream(
    String episodeId, {
    String? releaseId,
    int? fileIndex,
    double? position,
  });

  /// `GET /api/anime?q=` — recherche plein texte côté serveur.
  Future<Result<List<AnimeCard>, AppFailure>> search(String query);

  /// `GET /api/search` — le catalogue **et** TMDB.
  ///
  /// Ce que le catalogue contient dépend de ce que l'ingestion a croisé ces
  /// derniers jours ; s'y limiter revenait à ne proposer que l'actualité à
  /// quelqu'un qui cherche une série de 2011.
  Future<Result<List<SearchHit>, AppFailure>> searchEverywhere(String query);

  /// `POST /api/anime/import` — fait entrer une œuvre TMDB au catalogue.
  ///
  /// Appelé au moment d'ouvrir un résultat, jamais pour toute une liste. La
  /// carte revient dès la fiche écrite ; épisodes et liens suivent côté
  /// serveur.
  Future<Result<AnimeCard, AppFailure>> importAnime(
    int tmdbId, {
    String mediaType,
  });

  /// `GET /api/simulcast` — le planning de diffusion, heures comprises.
  ///
  /// Le calendrier était jusqu'ici reconstruit depuis le cache local, donc
  /// limité aux œuvres déjà ouvertes une fois et sans autre précision que le
  /// jour. Le serveur couvre tout ce qui diffuse, à l'heure près.
  Future<Result<List<SimulcastEntry>, AppFailure>> getSimulcast();

  /// Les œuvres de référence de l'utilisateur — socle des recommandations.
  Future<Result<TasteSelection, AppFailure>> getTaste();

  /// `GET /api/me/taste/search` — catalogue **et** TMDB.
  ///
  /// La recherche du catalogue ne suffit pas ici : ce qu'on a ingesté dépend
  /// de ce qui a été publié ces derniers jours, pas de ce que la personne a
  /// vu dans sa vie.
  Future<Result<List<TasteSuggestion>, AppFailure>> searchTaste(String query);

  /// `POST /api/me/taste/pick` — importe une œuvre TMDB au catalogue.
  ///
  /// Le serveur crée la fiche et lance la récupération des épisodes et des
  /// liens en arrière-plan ; la carte revient tout de suite, sans attendre.
  Future<Result<AnimeCard, AppFailure>> pickTaste(int tmdbId);

  /// Remplace la sélection complète. Un remplacement et non une fusion :
  /// l'écran montre l'état entier, en retirer une œuvre doit la retirer.
  Future<Result<TasteSelection, AppFailure>> setTaste({
    required List<String> lovedIds,
    required List<String> dislikedIds,
  });

  /// `GET /api/episodes/{id}/skips` — bornes des génériques, si connues.
  ///
  /// Repli et non source principale : le lecteur lit d'abord les chapitres
  /// du fichier, exacts pour ce montage-là. Cette route sert la majorité des
  /// releases, qui n'en ont aucun.
  Future<Result<List<SkipSegment>, AppFailure>> getEpisodeSkips(
    String episodeId, {
    String? releaseId,
  });

  /// `GET /api/anime/{id}/images` — toutes les illustrations connues.
  ///
  /// Servies depuis ce que l'ingestion a rangé, jamais rappelées à TMDB :
  /// ouvrir un sélecteur d'affiches ne doit pas dépendre d'un tiers
  /// joignable à l'instant du clic.
  Future<Result<AnimeArtworkSet, AppFailure>> getAnimeArtwork(String animeId);

  /// `GET /api/anime/{id}/override` — ce que ce compte a déjà corrigé.
  ///
  /// L'éditeur en a besoin pour distinguer un champ corrigé d'un champ venu
  /// du catalogue : sans cette distinction, rouvrir la boîte de dialogue et
  /// enregistrer figerait toute la fiche de TMDB en corrections manuelles,
  /// qu'aucune resynchronisation ne rafraîchirait plus.
  Future<Result<AnimeOverride, AppFailure>> getAnimeOverride(String animeId);

  /// `PATCH /api/anime/{id}/override` — corrige une fiche pour ce compte.
  ///
  /// Un champ nul ne veut pas dire « vider » mais « ne pas y toucher » :
  /// corriger un titre ne doit pas effacer l'affiche choisie la semaine
  /// d'avant. Pour vider, on nomme le champ dans [reset].
  Future<Result<void, AppFailure>> setAnimeOverride(
    String animeId, {
    String? title,
    String? synopsis,
    String? tagline,
    String? kind,
    String? status,
    int? seasonYear,
    String? seasonName,
    DateTime? startDate,
    DateTime? endDate,
    int? numberOfEpisodes,
    int? episodeRunTime,
    double? averageScore,
    List<String>? studios,
    List<String>? genres,
    String? colorHex,
    String? coverPath,
    String? bannerPath,
    String? logoPath,
    List<String> reset,
  });

  /// `DELETE /api/anime/{id}/override` — restaure la fiche d'origine.
  Future<Result<void, AppFailure>> clearAnimeOverride(String animeId);

  /// `GET /api/episodes/{id}/images` — les vignettes proposées pour un
  /// épisode, et les bannières de son œuvre.
  Future<Result<EpisodeArtworkSet, AppFailure>> getEpisodeArtwork(
    String episodeId,
  );

  /// `GET /api/episodes/{id}/override` — ce que ce compte a corrigé sur un
  /// épisode, pour que l'éditeur ne fige pas TMDB en corrections.
  Future<Result<EpisodeOverride, AppFailure>> getEpisodeOverride(
    String episodeId,
  );

  /// `PATCH /api/episodes/{id}/override` — corrige un épisode pour ce
  /// compte. Mêmes règles que [setAnimeOverride] : nul veut dire « ne pas y
  /// toucher », et l'on vide en nommant le champ dans [reset].
  ///
  /// [animeId] sert à relire la fiche : c'est elle qui porte les épisodes
  /// dans le cache, et donc la rangée « Continuer à regarder ».
  Future<Result<void, AppFailure>> setEpisodeOverride(
    String episodeId, {
    required String animeId,
    String? title,
    String? synopsis,
    DateTime? airDate,
    int? durationMinutes,
    String? stillPath,
    List<String> reset,
  });

  /// `DELETE /api/episodes/{id}/override` — restaure l'épisode d'origine.
  Future<Result<void, AppFailure>> clearEpisodeOverride(
    String episodeId, {
    required String animeId,
  });

  /// `POST /api/anime/{id}/watched` — marque toute l'œuvre vue, ou aucune.
  ///
  /// Passe par le serveur et non par la synchronisation : celle-ci traite
  /// « terminé » comme un drapeau collant, qu'aucun appareil ne peut
  /// rabaisser. Démarquer une série est pourtant une décision, pas un état
  /// déduit — elle mérite une écriture qui l'assume.
  Future<Result<int, AppFailure>> setAnimeWatched(
    String animeId, {
    required bool watched,
    int? seasonNumber,
  });
}

abstract interface class HomeRepository {
  /// Sections persistées en local. Émet **immédiatement**, y compris au
  /// démarrage à froid : c'est ce flux que l'écran d'accueil observe, jamais
  /// l'appel réseau.
  Stream<List<HomeSection>> watchHomeSections();

  /// Rangée « Continuer à regarder », reconstruite localement par jointure
  /// entre la progression synchronisée et le cache de métadonnées.
  Stream<List<ContinueWatchingItem>> watchContinueWatching();

  /// `GET /api/home` en tâche de fond, puis écriture dans le cache — ce qui
  /// fait réagir [watchHomeSections] tout seul.
  Future<Result<List<HomeSection>, AppFailure>> refreshHome();
}

class HomeSection {
  const HomeSection({
    required this.key,
    required this.title,
    this.items = const [],
    this.episodeNumbers = const {},
    this.airedAt = const {},
  });

  final String key;
  final String title;
  final List<AnimeCard> items;

  /// Numéro diffusé, indépendant du total prévu et de la reprise du profil.
  final Map<String, int> episodeNumbers;
  final Map<String, DateTime> airedAt;

  /// Les œuvres éligibles au carrousel géant : celles qui ont un bandeau.
  /// On ne compense pas avec l'affiche ici — c'est le héros qui décide de
  /// son repli, la sélection reste honnête.
  List<AnimeCard> get withBanner =>
      items.where((c) => (c.bannerImageUrl ?? '').isNotEmpty).toList();
}
