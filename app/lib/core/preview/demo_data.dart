import 'package:drift/drift.dart';

import '../../data/local/daos/catalog_cache_dao.dart';
import '../../data/local/daos/episode_progress_dao.dart';
import '../../data/local/database.dart';
import '../../domain/entities/anime.dart';
import '../../domain/entities/simulcast_entry.dart';
import '../../domain/entities/episode.dart';
import '../../domain/entities/user.dart';
import '../../domain/repositories/auth_repository.dart';
import '../../domain/repositories/catalog_repository.dart';
import '../../features/player/skip_segments.dart';
import '../result.dart';

/// Jeu de données de démonstration.
///
/// Sert **uniquement** à travailler l'interface sans serveur
/// (`--dart-define=DEMO=true`). Il alimente les vraies tables drift et passe
/// donc par les mêmes requêtes que la production : ce qui s'affiche ici est
/// bien le chemin de code réel, pas une maquette parallèle.
///
/// Les images sont volontairement absentes : les URL de vignettes viennent
/// d'AniList et n'existent qu'avec une base ingérée. Les aplats dégradés que
/// vous voyez à leur place sont les mêmes que ceux qu'affichera l'application
/// pendant le chargement d'une image réelle.
class DemoCatalog {
  const DemoCatalog._();

  static final animes = <Anime>[
    _make(
      id: 'demo-0001',
      title: 'Sengoku no Hoshi',
      english: 'Star of the Warring States',
      color: '#B84A5C',
      year: 2026,
      score: 87,
      genres: ['Action', 'Historique', 'Drame'],
      studios: ['Studio Kagerō'],
      episodes: 12,
      synopsis:
          'Au crépuscule d\'une guerre de cent ans, une cartographe apprend '
          'que les frontières qu\'elle dessine décident des batailles. Chaque '
          'trait de plume devient une sentence, chaque erreur une province '
          'rayée de la carte.',
    ),
    _make(
      id: 'demo-0002',
      title: 'Aoi Kikai',
      english: 'The Blue Machine',
      color: '#3E7FB8',
      year: 2025,
      score: 82,
      genres: ['Science-fiction', 'Psychologique'],
      studios: ['Orbit Animation'],
      episodes: 24,
      synopsis:
          'Une ingénieure répare des automates dont personne ne connaît plus '
          'la fonction. Le jour où l\'un d\'eux se souvient de son nom, elle '
          'comprend que la ville entière a été bâtie autour d\'un mensonge.',
    ),
    _make(
      id: 'demo-0003',
      title: 'Yoru no Kissaten',
      english: 'The Midnight Café',
      color: '#7A4CA8',
      year: 2026,
      score: 91,
      genres: ['Tranche de vie', 'Surnaturel'],
      studios: ['Maison Lumen'],
      episodes: 11,
      synopsis:
          'Un café n\'ouvre qu\'entre minuit et l\'aube, et n\'accepte que les '
          'clients qui ont quelque chose à oublier. Le patron, lui, n\'oublie '
          'rien du tout.',
    ),
    _make(
      id: 'demo-0004',
      title: 'Kaze to Tetsu',
      english: 'Wind and Iron',
      color: '#C87A3E',
      year: 2024,
      score: 76,
      genres: ['Aventure', 'Fantasy'],
      studios: ['Nord Studio'],
      episodes: 13,
      synopsis:
          'Deux forgerons rivaux traversent un continent pour livrer la même '
          'épée au même roi. Un seul arrivera, et l\'arme ne sera pas celle '
          'qu\'on attendait.',
    ),
    _make(
      id: 'demo-0005',
      title: 'Hakuchū no Kage',
      english: 'Shadow at Noon',
      color: '#4CA88A',
      year: 2025,
      score: 84,
      genres: ['Thriller', 'Mystère'],
      studios: ['Studio Kagerō'],
      episodes: 10,
      synopsis:
          'Dans une ville où le soleil ne se couche jamais, une inspectrice '
          'enquête sur des disparitions qui ne laissent aucune ombre.',
    ),
    _make(
      id: 'demo-0006',
      title: 'Ginga Ressha',
      english: 'Galaxy Line',
      color: '#5C5CB8',
      year: 2026,
      score: 79,
      genres: ['Science-fiction', 'Aventure'],
      studios: ['Orbit Animation'],
      episodes: 26,
      synopsis:
          'Un train relie deux étoiles en quatorze ans de voyage. Les enfants '
          'nés à bord n\'ont jamais vu de sol, et commencent à douter qu\'il '
          'en existe un.',
    ),
    _make(
      id: 'demo-0007',
      title: 'Shizuka na Umi',
      english: 'A Quiet Sea',
      color: '#B8A03E',
      year: 2023,
      score: 88,
      genres: ['Drame', 'Romance'],
      studios: ['Maison Lumen'],
      episodes: 1,
      kind: 'movie',
      synopsis:
          'Deux inconnus se croisent chaque été sur la même plage, sans jamais '
          'se parler. Le film raconte les onze étés qu\'il leur a fallu.',
    ),
    _make(
      id: 'demo-0008',
      title: 'Tetsu no Uta',
      english: 'Song of Iron',
      color: '#A83E5C',
      year: 2024,
      score: 73,
      genres: ['Action', 'Musique'],
      studios: ['Nord Studio'],
      episodes: 12,
      synopsis:
          'Une chanteuse de rue découvre que sa voix fait fondre le métal. '
          'L\'armée s\'y intéresse avant elle.',
    ),
  ];

  static Anime _make({
    required String id,
    required String title,
    required String english,
    required String color,
    required int year,
    required int score,
    required List<String> genres,
    required List<String> studios,
    required int episodes,
    required String synopsis,
    String kind = 'tv',
  }) {
    return Anime(
      id: id,
      canonicalTitle: english,
      titleRomaji: title,
      titleEnglish: english,
      synopsis: synopsis,
      colorHex: color,
      kind: kind,
      status: year >= 2026 ? 'releasing' : 'finished',
      seasonYear: year,
      seasonName: 'winter',
      averageScore: score / 10,
      studios: studios,
      genres: genres,
      // Un bandeau non nul suffit à rendre l'œuvre éligible au carrousel
      // géant ; l'image elle-même est absente et laisse place au dégradé.
      bannerImageUrl: 'demo://banner/$id',
      episodes: [
        for (var i = 1; i <= episodes; i++)
          Episode(
            id: '$id-ep$i',
            seasonNumber: 1,
            episodeNumber: i,
            titleFr: 'Épisode $i',
            durationSeconds: kind == 'movie' ? 6420 : 1420,
            // Une œuvre sur deux a plusieurs sources : c'est ce qui fait
            // apparaître « Changer de source » sur une ligne et pas l'autre.
            sourceCount: i.isEven ? 3 : 1,
          ),
      ],
    );
  }

  static List<AnimeCard> get cards => [
    for (final a in animes)
      AnimeCard(
        id: a.id,
        canonicalTitle: a.canonicalTitle,
        titleRomaji: a.titleRomaji,
        coverImageUrl: a.coverImageUrl,
        bannerImageUrl: a.bannerImageUrl,
        colorHex: a.colorHex,
        kind: a.kind,
        status: a.status,
        seasonYear: a.seasonYear,
        averageScore: a.averageScore,
        synopsis: a.synopsis,
        genres: a.genres,
        episodeCount: a.episodes.length,
      ),
  ];

  static List<HomeSection> get sections => [
    HomeSection(
      key: 'top_month',
      title: 'Top du mois',
      items: cards.take(6).toList(),
    ),
    HomeSection(
      key: 'current_season',
      title: 'Saison en cours',
      items: cards.where((c) => c.status == 'releasing').toList(),
    ),
    HomeSection(
      key: 'latest_episodes',
      title: 'Derniers épisodes',
      items: cards.reversed.toList(),
    ),
  ];

  /// Écrit le jeu de démonstration dans drift, puis pose deux reprises en
  /// cours pour que la rangée « Continuer à regarder » ait quelque chose à
  /// montrer dès le premier lancement.
  static Future<void> seed(
    CatalogCacheDao cache,
    EpisodeProgressDao progress,
  ) async {
    for (final anime in animes) {
      await cache.upsertAnime(anime);
    }
    await cache.replaceHomeSections(sections);

    final now = DateTime.now().toUtc();
    await progress.upsert(
      EpisodeProgressTableCompanion.insert(
        episodeId: 'demo-0003-ep4',
        animeId: 'demo-0003',
        progressSeconds: const Value(742),
        durationSeconds: const Value(1420),
        updatedAt: now,
      ),
    );
    await progress.upsert(
      EpisodeProgressTableCompanion.insert(
        episodeId: 'demo-0002-ep9',
        animeId: 'demo-0002',
        progressSeconds: const Value(1180),
        durationSeconds: const Value(1420),
        updatedAt: now.subtract(const Duration(hours: 6)),
      ),
    );
    await progress.upsert(
      EpisodeProgressTableCompanion.insert(
        episodeId: 'demo-0006-ep2',
        animeId: 'demo-0006',
        progressSeconds: const Value(310),
        durationSeconds: const Value(1420),
        updatedAt: now.subtract(const Duration(days: 2)),
      ),
    );
  }
}

/// Catalogue en mémoire — remplace l'appel réseau en mode démonstration.
class DemoCatalogRepository implements CatalogRepository {
  @override
  Future<Result<void, AppFailure>> cacheMissingCards(List<String> ids) async =>
      const Result.ok(null);

  @override
  Future<Result<Anime, AppFailure>> getAnime(String animeId) async {
    final anime = DemoCatalog.animes.where((a) => a.id == animeId).firstOrNull;
    if (anime == null) {
      return const Result.err(
        AppFailure(code: 'not_found', message: 'Œuvre inconnue'),
      );
    }
    return Result.ok(anime);
  }

  @override
  Future<Result<TasteSelection, AppFailure>> getTaste() async =>
      const Result.ok(TasteSelection());

  // Les corrections manuelles n'ont pas de sens en démonstration : le
  // catalogue y est une constante du code. On répond « rien à corriger »
  // plutôt que d'échouer, pour que le menu contextuel reste explorable.
  @override
  Future<Result<List<SkipSegment>, AppFailure>> getEpisodeSkips(
    String episodeId, {
    String? releaseId,
  }) async => const Result.ok(<SkipSegment>[]);

  @override
  Future<Result<AnimeArtworkSet, AppFailure>> getAnimeArtwork(
    String animeId,
  ) async => Result.ok(AnimeArtworkSet(animeId: animeId, images: const []));

  @override
  Future<Result<AnimeOverride, AppFailure>> getAnimeOverride(
    String animeId,
  ) async => Result.ok(AnimeOverride(animeId: animeId));

  @override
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
    List<String> reset = const [],
  }) async => const Result.ok(null);

  @override
  Future<Result<void, AppFailure>> clearAnimeOverride(String animeId) async =>
      const Result.ok(null);

  @override
  Future<Result<EpisodeArtworkSet, AppFailure>> getEpisodeArtwork(
    String episodeId,
  ) async =>
      Result.ok(EpisodeArtworkSet(episodeId: episodeId, images: const []));

  @override
  Future<Result<EpisodeOverride, AppFailure>> getEpisodeOverride(
    String episodeId,
  ) async => Result.ok(EpisodeOverride(episodeId: episodeId));

  @override
  Future<Result<void, AppFailure>> setEpisodeOverride(
    String episodeId, {
    required String animeId,
    String? title,
    String? synopsis,
    DateTime? airDate,
    int? durationMinutes,
    String? stillPath,
    List<String> reset = const [],
  }) async => const Result.ok(null);

  @override
  Future<Result<void, AppFailure>> clearEpisodeOverride(
    String episodeId, {
    required String animeId,
  }) async => const Result.ok(null);

  @override
  Future<Result<int, AppFailure>> setAnimeWatched(
    String animeId, {
    required bool watched,
    int? seasonNumber,
  }) async => const Result.ok(0);

  @override
  Future<Result<List<SimulcastEntry>, AppFailure>> getSimulcast() async {
    final base = DateTime.now();
    return Result.ok([
      for (var i = 0; i < DemoCatalog.cards.length && i < 8; i++)
        SimulcastEntry(
          anime: DemoCatalog.cards[i],
          // Étalé sur la semaine, à une heure ronde : de quoi voir la
          // grille se remplir en mode démonstration.
          airsAt: DateTime(
            base.year,
            base.month,
            base.day + (i % 7) - 2,
            14 + (i % 3),
          ),
          episodeNumber: 3 + i,
          timeIsEstimated: true,
        ),
    ]);
  }

  @override
  Future<Result<List<TasteSuggestion>, AppFailure>> searchTaste(
    String query,
  ) async {
    final term = query.trim().toLowerCase();
    return Result.ok([
      for (final card in DemoCatalog.cards)
        if (card.canonicalTitle.toLowerCase().contains(term))
          TasteSuggestion(
            // Aucun identifiant TMDB en démonstration : tout est déjà « au
            // catalogue », donc rien n'a jamais à être importé.
            tmdbId: 0,
            title: card.canonicalTitle,
            year: card.seasonYear,
            coverImageUrl: card.coverImageUrl,
            animeId: card.id,
          ),
    ]);
  }

  @override
  Future<Result<AnimeCard, AppFailure>> pickTaste(int tmdbId) async =>
      const Result.err(
        AppFailure(
          code: 'demo',
          message: 'L\'import d\'œuvres est indisponible en démonstration.',
        ),
      );

  @override
  Future<Result<TasteSelection, AppFailure>> setTaste({
    required List<String> lovedIds,
    required List<String> dislikedIds,
  }) async {
    final byId = {for (final card in DemoCatalog.cards) card.id: card};
    return Result.ok(
      TasteSelection(
        loved: [
          for (final id in lovedIds)
            if (byId[id] != null) byId[id]!,
        ],
        disliked: [
          for (final id in dislikedIds)
            if (byId[id] != null) byId[id]!,
        ],
      ),
    );
  }

  @override
  Future<Result<EpisodeStream, AppFailure>> prepareStream(
    String episodeId, {
    String? releaseId,
    int? fileIndex,
    double? position,
  }) async {
    // Aucun essaim en démonstration : une URL de test, lisible telle quelle.
    return Result.ok(
      EpisodeStream(
        url: 'https://example.invalid/demo/$episodeId.mp4',
        infoHash: '0' * 40,
        fileName: 'demo.mp4',
      ),
    );
  }

  @override
  Future<Result<EpisodeSources, AppFailure>> getEpisodeSources(
    String episodeId, {
    Future<void>? untilCancelled,
  }) async {
    return Result.ok(
      EpisodeSources(
        episodeId: episodeId,
        defaultSource: _source('1080p', 'SubsPlease', 'h264', 82, true),
        sourcesByResolution: {
          '1080p': [
            _source('1080p', 'SubsPlease', 'h264', 82, true),
            _source('1080p', 'Erai-raws', 'h265', 41, false),
          ],
          '720p': [_source('720p', 'SubsPlease', 'h264', 23, false)],
        },
        inlineAudioTracks: const ['jpn', 'fra'],
        languagesRequiringSwitch: const ['eng'],
        totalSources: 4,
      ),
    );
  }

  /// Le mode démonstration n'a pas de TMDB derrière lui : tout ce qu'il
  /// trouve est, par construction, déjà « catalogué ». Aucun résultat ne
  /// demandera donc d'import — ce qui est la bonne réponse ici, pas un
  /// raccourci : il n'y a rien à importer depuis un jeu de données figé.
  @override
  Future<Result<List<SearchHit>, AppFailure>> searchEverywhere(
    String query,
  ) async {
    final result = await search(query);
    return result.map(
      (cards) => [
        for (final card in cards)
          SearchHit(
            title: card.displayTitle,
            animeId: card.id,
            titleRomaji: card.titleRomaji,
            year: card.seasonYear,
            coverImageUrl: card.coverImageUrl,
            bannerImageUrl: card.bannerImageUrl,
            logoImageUrl: card.logoImageUrl,
            colorHex: card.colorHex,
            kind: card.kind,
            status: card.status,
            averageScore: card.averageScore,
          ),
      ],
    );
  }

  @override
  Future<Result<AnimeCard, AppFailure>> importAnime(
    int tmdbId, {
    String mediaType = 'tv',
  }) async => Result.err(
    const AppFailure(
      code: 'demo_mode',
      message: 'L\'import est indisponible en mode démonstration.',
    ),
  );

  @override
  Future<Result<List<AnimeCard>, AppFailure>> search(String query) async {
    final q = query.toLowerCase();
    return Result.ok(
      DemoCatalog.cards
          .where(
            (c) =>
                c.canonicalTitle.toLowerCase().contains(q) ||
                (c.titleRomaji ?? '').toLowerCase().contains(q),
          )
          .toList(),
    );
  }

  EpisodeSource _source(
    String resolution,
    String group,
    String codec,
    int seeders,
    bool isDefault,
  ) {
    return EpisodeSource(
      id: '$group-$resolution-$codec',
      infoHash: '0' * 40,
      magnetUri: 'magnet:?xt=urn:btih:${'0' * 40}',
      resolution: resolution,
      videoCodec: codec,
      audioCodec: 'aac',
      languageKind: 'vostfr',
      audioLangs: const ['jpn'],
      subLangs: const ['fra'],
      sourcePlatform: 'nyaa',
      sizeBytes: resolution == '1080p' ? 1_400_000_000 : 620_000_000,
      seeders: seeders,
      leechers: 4,
      releaseGroup: group,
      isDefault: isDefault,
      swarmHealth: seeders > 60
          ? 'excellent'
          : (seeders > 30 ? 'good' : (seeders > 10 ? 'fair' : 'poor')),
      supportsInlineLanguageSwitch: codec == 'h264',
    );
  }
}

/// Authentification factice : l'utilisateur est toujours connecté.
class DemoAuthRepository implements AuthRepository {
  static const _user = User(
    id: 'demo-user',
    email: 'demo@anima.local',
    displayName: 'Démo',
    role: 'user',
    isEmailVerified: true,
  );

  static const _tokens = AuthTokens(
    accessToken: 'demo',
    refreshToken: 'demo',
    expiresIn: 3600,
    deviceId: 'demo-device',
  );

  @override
  Stream<bool> get authStateChanges => Stream.value(true);

  @override
  Future<bool> get isAuthenticated async => true;

  @override
  Future<Result<(User, AuthTokens, bool), AppFailure>> login(
    String email,
    String password,
  ) async => const Result.ok((_user, _tokens, false));

  @override
  Future<Result<(User, AuthTokens, bool), AppFailure>> register(
    String email,
    String password,
    String? displayName, {
    bool useGuestChoices = false,
  }) async => const Result.ok((_user, _tokens, false));

  @override
  Future<Result<Unit, AppFailure>> logout() async =>
      const Result.ok(Unit.value);
}
