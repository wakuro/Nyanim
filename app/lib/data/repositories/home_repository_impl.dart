import 'package:dio/dio.dart';

import '../../core/result.dart';
import '../../domain/entities/anime.dart';
import '../../domain/entities/continue_watching.dart';
import '../../domain/repositories/catalog_repository.dart';
import '../local/daos/catalog_cache_dao.dart';
import '../remote/dto/catalog_dto.dart';
import '../remote/failures.dart';
import '../remote/legacy_backdrop.dart';
import '../remote/media_url.dart';
import '../remote/dto/home_dto.dart';

/// Accueil offline-first.
///
/// L'écran n'observe **que** drift ; `refreshHome` écrit dans le cache et
/// c'est l'écriture qui réveille l'interface. Aucun chemin de code ne permet
/// à un écran d'attendre la réponse réseau : c'était la faiblesse de la
/// version précédente, qui gardait la home en mémoire du processus et la
/// perdait à chaque démarrage à froid.
class HomeRepositoryImpl implements HomeRepository {
  HomeRepositoryImpl({required this._dio, required this._cache});

  final Dio _dio;
  final CatalogCacheDao _cache;
  int _revision = 0;

  @override
  Stream<List<HomeSection>> watchHomeSections() => _cache.watchHomeSections();

  @override
  Stream<List<ContinueWatchingItem>> watchContinueWatching() =>
      _cache.watchContinueWatching();

  @override
  Future<Result<List<HomeSection>, AppFailure>> refreshHome() async {
    final revision = ++_revision;
    try {
      final response = await _dio.get<Map<String, dynamic>>('/api/home');
      final dto = HomeResponseDto.fromJson(response.data!);
      final sections = [
        for (final s in dto.sections)
          HomeSection(
            key: s.key,
            title: s.title,
            items: s.items.map(_toCard).toList(),
          ),
      ];
      if (revision != _revision) return Result.ok(sections);
      await _cache.replaceHomeSections(sections);
      // Les rails sont déjà affichés. L'ancienne API exige deux appels par
      // candidat UHD ; limiter le travail et publier les résultats par paire.
      if (dto.sections.expand((s) => s.items).firstOrNull?.bannerUhd == null) {
        await _legacyHeroes(dto, revision);
      }
      return Result.ok(sections);
    } on DioException catch (e) {
      return Result.err(_toFailure(e));
    }
  }

  Future<void> _legacyHeroes(HomeResponseDto home, int revision) async {
    final seen = <String>{};
    final candidates = home.sections
        .expand((s) => s.items)
        .where(
          (c) =>
              c.bannerUhd == null &&
              c.logoImageUrl?.isNotEmpty == true &&
              ratingLabel(c.averageScore) != null &&
              seen.add(c.id),
        )
        .take(16)
        .iterator;
    var count = 0;
    for (
      var batch = 0;
      batch < 8 && count < 6 && revision == _revision;
      batch++
    ) {
      final work = [
        for (var i = 0; i < 2 && candidates.moveNext(); i++)
          _legacyCard(candidates.current),
      ];
      if (work.isEmpty) break;
      final cards = (await Future.wait(work)).whereType<AnimeCard>().toList();
      if (revision != _revision) return;
      if (cards.isNotEmpty) await _cache.upsertCards(cards);
      count += cards.length;
    }
  }

  Future<AnimeCard?> _legacyCard(AnimeCardDto card) async {
    final backdrop = await legacyBackdrop(_dio, card.id);
    if (backdrop == null || !backdrop.uhd) return null;
    try {
      final response = await _dio.get<Map<String, dynamic>>(
        '/api/anime/${card.id}',
        queryParameters: {'compact': true},
        options: Options(receiveTimeout: const Duration(seconds: 4)),
      );
      final detail = AnimeDetailDto.fromJson(response.data!);
      if (detail.id != card.id || detail.synopsis?.trim().isNotEmpty != true) {
        return null;
      }
      final durations =
          detail.episodes
              .where((e) => e.seasonNumber > 0 && (e.durationSeconds ?? 0) > 0)
              .map((e) => e.durationSeconds!)
              .toList()
            ..sort();
      final minutes =
          detail.episodeRunTime.where((n) => n > 0).firstOrNull ??
          (durations.isEmpty
              ? 0
              : (durations[(durations.length - 1) ~/ 2] / 60).round());
      if (minutes <= 0) return null;
      return _toCard(
        card.copyWith(
          bannerUhd: true,
          bannerImageUrl: backdrop.url,
          synopsis: detail.synopsis,
          durationMinutes: minutes,
          genres: detail.genres,
          numberOfEpisodes: detail.numberOfEpisodes,
        ),
      );
    } on DioException {
      return null;
    } on TypeError {
      return null;
    }
  }

  // Non statique : recomposer l'URL d'une illustration rapatriée demande de
  // savoir à quelle adresse on parle au serveur, que seul `_dio` connaît.
  AnimeCard _toCard(AnimeCardDto c) => AnimeCard(
    id: c.id,
    canonicalTitle: c.canonicalTitle,
    titleRomaji: c.titleRomaji,
    titleFr: c.titleFr,
    synopsis: c.synopsis,
    genres: c.genres.map((g) => g.nameFr).toList(),
    episodeCount: c.numberOfEpisodes,
    durationMinutes: c.durationMinutes,
    // Une ancienne API signale les corrections par une URL locale. Même
    // sans dimensions, ce choix doit remplacer le fond déjà en cache.
    bannerUhd:
        c.bannerUhd ??
        (c.bannerImageUrl?.startsWith('/media/') == true ? false : null),
    coverImageUrl: absoluteMediaUrl(c.coverImageUrl, _dio.options.baseUrl),
    bannerImageUrl: absoluteMediaUrl(c.bannerImageUrl, _dio.options.baseUrl),
    logoImageUrl: absoluteMediaUrl(c.logoImageUrl, _dio.options.baseUrl),
    colorHex: c.colorHex,
    kind: c.kind,
    status: c.status,
    seasonYear: c.seasonYear,
    averageScore: scoreOnTen(c.averageScore),
  );

  static AppFailure _toFailure(DioException e) {
    return failureFromDio(e);
  }
}
