import '../../domain/entities/anime.dart';
import '../home/home_controller.dart' show HeroTaste;

/// Les candidats viennent de l’index du profil, déjà filtré sur la VOSTFR.
List<AnimeCard> rankSimilarFilms(
  Anime film,
  Iterable<AnimeCard> candidates,
  List<AnimeCard> exclusions,
  HeroTaste taste,
) {
  final reference = genreKeys(film.genres);
  if (!isMovieKind(film.kind) || reference.isEmpty) return [];

  // Regrouper les alias avant de classer : le film préféré ou rejeté peut
  // être enregistré sous un autre identifiant que sa meilleure fiche.
  final movies = candidates.where((c) => c.isMovie).toList();
  final aliases = <String, Set<String>>{};
  void register(
    String id,
    int? tmdbId,
    int? year,
    String title,
    String? romaji,
  ) {
    final keys = {
      id,
      if (tmdbId != null && tmdbId > 0) 'tmdb:movie:$tmdbId',
      if (year != null && year > 0)
        for (final name in [title, romaji].nonNulls)
          if (name.trim().isNotEmpty)
            'title:$year:${name.trim().toLowerCase()}',
    };
    final group = {for (final key in keys) ...?aliases[key], ...keys};
    for (final key in group) {
      aliases[key] = group;
    }
  }

  register(
    film.id,
    film.tmdbId,
    film.seasonYear,
    film.canonicalTitle,
    film.titleRomaji,
  );
  for (final c in exclusions.where((c) => c.isMovie).followedBy(movies)) {
    register(c.id, c.tmdbId, c.seasonYear, c.canonicalTitle, c.titleRomaji);
  }
  final excluded = {
    film.id,
    ...taste.disliked,
    for (final c in exclusions) c.id,
  };
  final ranked = <({AnimeCard card, double similarity, int love, int index})>[];
  for (final (index, card) in movies.indexed) {
    final group = aliases[card.id]!;
    if (group.any(excluded.contains) ||
        card.status == 'not_yet_released' ||
        card.status == 'cancelled') {
      continue;
    }
    final genres = genreKeys(card.genres);
    final common = reference.intersection(genres).length;
    if (common == 0) continue;
    ranked.add((
      card: card,
      similarity: common / (reference.length + genres.length - common),
      love: group.any(taste.loved.contains) ? 1 : 0,
      index: index,
    ));
  }
  ranked.sort((a, b) {
    final proximity = b.similarity.compareTo(a.similarity);
    if (proximity != 0) return proximity;
    final preference = b.love.compareTo(a.love);
    if (preference != 0) return preference;
    final score = (b.card.averageScore ?? 0).compareTo(
      a.card.averageScore ?? 0,
    );
    return score != 0 ? score : a.index.compareTo(b.index);
  });

  // Garder la version la mieux classée avant d’appliquer la limite.
  final result = <AnimeCard>[];
  final seen = Set<Set<String>>.identity();
  for (final entry in ranked) {
    final card = entry.card;
    if (!seen.add(aliases[card.id]!)) continue;
    result.add(card);
    if (result.length == 12) break;
  }
  return result;
}
