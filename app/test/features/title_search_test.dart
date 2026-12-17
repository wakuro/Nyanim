import 'package:anima/domain/entities/anime.dart';
import 'package:anima/features/search/title_search.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const card = AnimeCard(
    id: 'a',
    canonicalTitle: '千と千尋の神隠し',
    titleRomaji: 'Sen to Chihiro no Kamikakushi',
    titleFr: 'Le Voyage de Chihiro',
    kind: 'movie',
    status: 'finished',
  );

  test('les variantes restent cherchables en japonais et avec une faute', () {
    for (final term in [
      '千尋',
      'chihro',
      'chiihiro',
      'chihiro',
      'Chihirō',
      'Le Voyage de Chihiri',
      'Sen-to-Chihiro',
    ]) {
      expect(TitleSearch(term).matches(card), isTrue, reason: term);
    }
    for (final term in ['...', 'cor', 'chihxyz', '東京']) {
      expect(TitleSearch(term).matches(card), isFalse, reason: term);
    }
  });

  test(
    'un titre corrigé remplace immédiatement les variantes déjà indexées',
    () {
      final index = TitleIndex()..prepare([card]);
      final cards = {'a': card};
      List<SearchHit> find(String q) =>
          TitleSearch(q).results(cards, [], SearchKind.all, index: index);
      expect(find('chihro').single.title, card.titleFr);
      cards['a'] = const AnimeCard(
        id: 'a',
        canonicalTitle: 'Mon voisin Totoro',
        kind: 'movie',
        status: 'finished',
      );
      expect(find('chihro'), isEmpty);
      expect(find('totoro').single.title, 'Mon voisin Totoro');
    },
  );

  test('la frappe dans un grand index retrouve le dernier alias en tête', () {
    final cards = {
      for (var i = 0; i < 5000; i++)
        '$i': AnimeCard(
          id: '$i',
          canonicalTitle: 'La légende de la lune $i',
          titleRomaji: 'Tsuki no Densetsu $i',
          titleEnglish: 'Legend of the Moon $i',
          kind: 'tv',
          status: 'finished',
        ),
      card.id: card,
    };
    final index = TitleIndex()..prepare(cards.values);
    List<SearchHit> find(String q) =>
        TitleSearch(q).results(cards, [], SearchKind.all, index: index);
    expect(find('lune'), hasLength(24));
    final times = <int>[];
    for (final query in ['c', 'ch', 'chi', 'chih', 'chihir', 'chihro']) {
      final clock = Stopwatch()..start();
      final hits = find(query);
      times.add(clock.elapsedMicroseconds);
      expect(hits.first.animeId, card.id);
    }
    // Une marge large pour le mode debug et les machines de CI partagées.
    debugPrint('Recherche locale, ${cards.length} fiches (µs) : $times');
    times.sort();
    expect(times[times.length ~/ 2], lessThan(50000));
  });

  test(
    'les homonymes restent distincts et les doublons ouvrent la fiche connue',
    () {
      final hits = TitleSearch('chihiro').results(
        const {'a': card},
        const [
          SearchHit(title: 'Chihiro', mediaType: 'movie', tmdbId: 7),
          SearchHit(
            title: 'Chihiro',
            mediaType: 'movie',
            tmdbId: 7,
            animeId: 'a',
          ),
          SearchHit(title: 'Chihiro', animeId: 'a', mediaType: 'movie'),
          SearchHit(title: 'Chihiro', tmdbId: 7),
          SearchHit(title: 'Chihiro', tmdbId: 7),
        ],
        SearchKind.all,
      );
      expect(hits.map((hit) => hit.mediaType), ['movie', 'tv']);
      expect(hits.first.animeId, 'a');
      expect(hits.first.title, card.titleFr);
      expect(hits.last.animeId, isNull);
    },
  );

  test(
    'un titre français vide ne masque pas le titre de la fiche en cache',
    () {
      const cache = {
        'a': AnimeCard(
          id: 'a',
          canonicalTitle: 'Tokyo',
          titleFr: '',
          kind: 'tv',
          status: 'finished',
        ),
      };
      final hits = TitleSearch('tokyo').results(cache, [], SearchKind.all);
      expect(hits.single.title, 'Tokyo');
    },
  );
}
