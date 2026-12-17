import 'package:anima/domain/entities/anime.dart';
import 'package:anima/domain/series.dart';
import 'package:anima/domain/title_search.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('la saison recherchée reste la porte d’entrée de la série', () {
    final cards = {
      for (final (id, title, kind) in [
        (154587, 'Frieren', 'tv'),
        (182255, 'Frieren Saison 2', 'tv'),
        (500000, 'Frieren', 'movie'),
        (500001, 'Frieren', 'tv'),
      ])
        'anilist:$id': AnimeCard(
          id: 'anilist:$id',
          canonicalTitle: title,
          kind: kind,
          status: 'finished',
        ),
    };
    final hits = TitleSearch('frieren').results(cards, [], SearchKind.all);
    expect(hits.map((h) => h.animeId), [
      'anilist:154587',
      'anilist:500000',
      'anilist:500001',
    ]);
    expect(
      TitleSearch('Frieren Saison 2')
          .results(cards, [], SearchKind.all)
          .first
          .animeId,
      'anilist:182255',
    );
    expect(seriesPart('anilist:182255')?.label, 'Saison 2');
    expect(seriesPart('anilist:104578')?.label, 'Saison 3 · Partie 2');
    expect(seriesKey('tmdb:tv:154587'), 'tmdb:tv:154587');
  });
}
