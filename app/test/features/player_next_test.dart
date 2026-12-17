import 'package:anima/core/di/providers.dart';
import 'package:anima/data/sources/local_catalog.dart';
import 'package:anima/domain/entities/anime.dart';
import 'package:anima/domain/entities/continue_watching.dart';
import 'package:anima/domain/entities/episode.dart';
import 'package:anima/features/catalog/catalog_controller.dart';
import 'package:anima/features/player/playback_next.dart';
import 'package:anima/features/player/player_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class _Catalog extends Mock implements LocalCatalog {}

void main() {
  const current = Episode(id: 'one', seasonNumber: 1, episodeNumber: 1);
  const next = Episode(id: 'two', seasonNumber: 1, episodeNumber: 2);
  const later = Episode(id: 'three', seasonNumber: 1, episodeNumber: 3);
  const season = Episode(id: 'season', seasonNumber: 2, episodeNumber: 1);
  Anime series(
    List<Episode> episodes, {
    String id = 'series',
    int? total,
    int? count,
    String status = 'finished',
  }) => Anime(
    id: id,
    canonicalTitle: 'Série',
    kind: 'tv',
    status: status,
    episodes: episodes,
    numberOfEpisodes: total,
    seasons: [AnimeSeasonInfo(seasonNumber: 1, episodeCount: count)],
  );

  test(
    'seul le numéro immédiatement suivant est admissible, même hors ordre',
    () {
      expect(
        immediateEpisode(series([season, later, current, next]), current),
        next,
      );
      expect(
        immediateEpisode(series([season, later, current]), current),
        isNull,
      );
      final future = Episode(
        id: 'future',
        seasonNumber: 1,
        episodeNumber: 2,
        airDate: DateTime.utc(3000),
      );
      expect(
        immediateEpisode(series([future, later, current]), current),
        isNull,
      );
    },
  );

  test('passage de saison sur une même fiche sans franchir de trou', () {
    expect(immediateEpisode(series([later, season]), later), isNull);
    expect(
      immediateEpisode(series([current, season], count: 1), current),
      season,
    );
    expect(
      immediateEpisode(series([current, season], count: 2), current),
      isNull,
    );
    for (final candidate in [
      const Episode(id: 's3', seasonNumber: 3, episodeNumber: 1),
      const Episode(id: 's2e2', seasonNumber: 2, episodeNumber: 2),
    ]) {
      expect(
        immediateEpisode(series([current, candidate], count: 1), current),
        isNull,
      );
    }
  });

  test(
    'seule une fiche terminée au dernier numéro ouvre la fiche consécutive',
    () {
      Anime part({int? total, String status = 'finished'}) =>
          series([current], id: 'anilist:8', total: total, status: status);
      expect(followingPart(part(total: 1), current)?.id, 'anilist:1123');
      expect(followingPart(part(), current), isNull);
      expect(followingPart(part(total: 2), current), isNull);
      expect(
        followingPart(part(total: 1, status: 'releasing'), current),
        isNull,
      );
      expect(
        followingPart(series([current], id: 'anilist:444', total: 1), current),
        isNull,
      );
    },
  );

  for (final cached in [null, 0, 1, 2]) {
    test(
      'la fiche suivante exige une version exacte du premier épisode (cache $cached)',
      () async {
        final first = series([current], id: 'anilist:8', total: 1);
        const start = Episode(
          id: 'anilist:1123:s1:e1',
          seasonNumber: 1,
          episodeNumber: 1,
        );
        final second = series([later, start], id: 'anilist:1123');
        final queries = <(String, String)>[];
        final container = ProviderContainer(
          overrides: [
            catalogRepositoryProvider.overrideWithValue(_Catalog()),
            playableVostfrProvider.overrideWith(
              (_, key) => Stream.value(cached != 2),
            ),
            animeDetailProvider(second.id).overrideWith((_) => second),
            cachedSourceCountProvider.overrideWith((_, key) {
              queries.add(key);
              return cached;
            }),
            warmEpisodeProvider.overrideWith((_, key) {
              queries.add((key.$1.id, key.$2.id));
              return 1;
            }),
          ],
        );
        addTearDown(container.dispose);
        final result = container.listen(
          nextEpisodeProvider((first, current)),
          (_, _) {},
        );
        await container.pump();
        expect(queries, [
          (second.id, start.id),
          if (cached == null) (second.id, start.id),
        ]);
        if (cached == 0 || cached == 2) {
          expect(result.read(), isNull);
        } else {
          expect(result.read()?.card.id, second.id);
          expect(result.read()?.episodeId, start.id);
          expect(result.read()?.label, 'Saison 2 · Épisode 1');
        }
      },
    );
  }

  ContinueWatchingItem item(String id, [int episode = 1]) =>
      ContinueWatchingItem(
        animeId: id,
        episodeId: '$id:s1:e$episode',
        animeTitle: id,
        seasonNumber: 1,
        episodeNumber: episode,
        progressSeconds: 0,
        updatedAt: DateTime.utc(2026),
      );
  test('À suivre respecte le point de départ et écarte les entrées retirées et la même série', () {
    final playing = item('anilist:8');
    final before = item('before');
    final removed = item('removed');
    final same = item('anilist:1123');
    final other = item('other', 4);
    final initial = [before, playing, removed, same, other];
    final live = [before, same, other];
    expect(
      followingTitle(initial, live, playing.animeId, playing.episodeId),
      other,
    );
    expect(
      followingTitle(initial, live, playing.animeId, 'other episode'),
      isNull,
    );
    expect(
      followingTitle(
        [before, playing],
        live,
        playing.animeId,
        playing.episodeId,
      ),
      isNull,
    );
  });
}
