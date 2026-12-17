import 'dart:async';

import 'package:anima/core/di/providers.dart';
import 'package:anima/domain/entities/anime.dart';
import 'package:anima/domain/repositories/catalog_repository.dart';
import 'package:anima/domain/series.dart';
import 'package:anima/features/home/home_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Catalog extends Mock implements CatalogRepository {}

AnimeCard card(String id, {String genre = 'Sport', String? title}) => AnimeCard(
  id: id,
  canonicalTitle: title ?? id,
  kind: 'tv',
  status: 'finished',
  genres: [genre],
  coverImageUrl: 'demo://cover/$id',
  bannerImageUrl: 'demo://banner/$id',
  bannerUhd: true,
  logoImageUrl: 'demo://logo/$id',
  durationMinutes: 24,
  averageScore: 8,
  synopsis: 'Une aventure.',
);

HomeSection top(List<AnimeCard> cards) =>
    HomeSection(key: 'top_month', title: 'Top', items: cards);

List<String> ids(Iterable<AnimeCard> cards) =>
    cards.map((c) => seriesKey(c.id)).toList();

Future<ProviderContainer> visit(
  Stream<List<HomeSection>> sections, {
  String profile = 'A',
  TasteSelection taste = const TasteSelection(),
}) async {
  final controller = HeroTasteController(null, _Catalog());
  await controller.updateTaste(taste);
  final container = ProviderContainer(
    overrides: [
      profileKeyProvider.overrideWithValue(profile),
      heroTasteProvider.overrideWith((_) => controller),
      continueWatchingProvider.overrideWith((_) => Stream.value([])),
      homeSectionsProvider.overrideWith((_) => sections),
      homeRefreshProvider.overrideWith((_) async {}),
    ],
  );
  addTearDown(container.dispose);
  container.listen(heroItemsProvider, (_, _) {});
  container.listen(forYouProvider, (_, _) {});
  await container.read(homeSectionsProvider.future);
  await container.pump();
  return container;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'trois ouvertures renouvellent les deux carrousels et le rail par profil',
    () async {
      final section = top(List.generate(90, (i) => card('$i')));
      final posters = <String>{}, banners = <String>{}, rail = <String>{};
      for (var i = 0; i < 3; i++) {
        final home = await visit(Stream.value([section]));
        final gallery = ids(home.read(visibleGalleryProvider));
        final hero = ids(home.read(heroItemsProvider));
        final forYou = ids(home.read(forYouProvider).items.take(20));
        expect(gallery, hasLength(6));
        expect(hero, hasLength(6));
        expect(forYou, hasLength(20));
        expect(gallery.toSet().intersection(forYou.toSet()), isEmpty);
        expect(posters.intersection(gallery.toSet()), isEmpty);
        expect(banners.intersection(hero.toSet()), isEmpty);
        expect(rail.intersection(forYou.toSet()), isEmpty);
        posters.addAll(gallery);
        banners.addAll(hero);
        rail.addAll(forYou);
      }
      final other = await visit(Stream.value([section]), profile: 'B');
      expect(ids(other.read(visibleGalleryProvider)), posters.take(6));
      expect(ids(other.read(heroItemsProvider)), banners.take(6));
      expect(ids(other.read(forYouProvider).items.take(20)), rail.take(20));
    },
  );

  test(
    'un petit catalogue change de première œuvre et ne perd aucun titre',
    () async {
      final section = top([card('a'), card('b'), card('c')]);
      final heads = <String>{};
      for (var i = 0; i < 3; i++) {
        final home = await visit(Stream.value([section]));
        final gallery = ids(home.read(visibleGalleryProvider));
        expect(gallery, unorderedEquals(['a', 'b', 'c']));
        heads.add(gallery.first);
      }
      expect(heads, hasLength(3));
    },
  );

  test('les découvertes ne restent pas bloquées sur les premières pages du catalogue', () async {
    final section = top(List.generate(90, (i) => card('$i')));
    final seen = <String>{};
    for (var i = 0; i < 15; i++) {
      final home = await visit(Stream.value([section]));
      seen.addAll(ids(home.read(visibleGalleryProvider)));
    }
    expect(seen, hasLength(90));
  });

  test(
    'le rail bureau exclut ses bannières et conserve les affiches mobiles',
    () async {
      final section = top([
        for (var i = 0; i < 6; i++)
          AnimeCard(
            id: 'poster$i',
            canonicalTitle: 'Affiche $i',
            kind: 'tv',
            status: 'finished',
            coverImageUrl: 'demo://$i',
          ),
        for (var i = 0; i < 12; i++) card('banner$i'),
      ]);
      final home = await visit(Stream.value([section]));
      final desktop = ids(home.read(desktopForYouProvider).items);
      final mobile = ids(home.read(forYouProvider).items);
      expect(desktop, containsAll(ids(home.read(visibleGalleryProvider))));
      expect(mobile, containsAll(ids(home.read(heroItemsProvider))));
      expect(
        desktop.toSet().intersection(ids(home.read(heroItemsProvider)).toSet()),
        isEmpty,
      );
      expect(
        mobile.toSet().intersection(
          ids(home.read(visibleGalleryProvider)).toSet(),
        ),
        isEmpty,
      );
    },
  );

  test(
    'les goûts orientent aussi les deux carrousels hors top du mois',
    () async {
      final home = await visit(
        Stream.value([
          HomeSection(
            key: 'current_season',
            title: 'Saison',
            items: [
              card('sport'),
              card('film', genre: 'Aventure'),
            ],
          ),
        ]),
        taste: TasteSelection(loved: [card('favorite', genre: 'Adventure')]),
      );
      expect(home.read(heroItemsProvider).first.id, 'film');
      expect(home.read(visibleGalleryProvider).first.id, 'film');
    },
  );

  test(
    'un nouveau favori reclasse les suggestions pendant la visite',
    () async {
      final home = await visit(
        Stream.value([
          top([
            card('sport'),
            card('film', genre: 'Aventure'),
            for (var i = 0; i < 5; i++) card('s$i'),
            card('aventure', genre: 'Aventure'),
          ]),
        ]),
      );
      expect(home.read(heroItemsProvider).first.id, 'sport');
      expect(home.read(forYouProvider).items.first.id, 's4');
      await home
          .read(heroTasteProvider.notifier)
          .updateTaste(
            TasteSelection(loved: [card('favorite', genre: 'Adventure')]),
          );
      await home.pump();
      expect(home.read(heroItemsProvider).first.id, 'film');
      expect(home.read(visibleGalleryProvider).first.id, 'film');
      expect(home.read(forYouProvider).items.first.id, 'aventure');
    },
  );

  test('les flux remplacent les métadonnées et retirent les exclusions sans reclasser', () async {
    final stream = StreamController<List<HomeSection>>();
    addTearDown(stream.close);
    final cards = List.generate(15, (i) => card('$i'));
    stream.add([top(cards)]);
    final home = await visit(stream.stream);
    final gallery = ids(home.read(visibleGalleryProvider));
    final hero = ids(home.read(heroItemsProvider));
    final rail = ids(home.read(forYouProvider).items);
    stream.add([
      top([
        card('new'),
        for (final c in cards.reversed) card(c.id, title: 'Corrigé'),
      ]),
    ]);
    await home.pump();
    expect(ids(home.read(heroItemsProvider)), hero);
    expect(ids(home.read(visibleGalleryProvider)), gallery);
    expect(home.read(visibleGalleryProvider).first.displayTitle, 'Corrigé');
    expect(ids(home.read(forYouProvider).items), [...rail, 'new']);
    stream.add([top(cards.skip(1).take(12).toList())]);
    await home.pump();
    expect(
      ids(home.read(visibleGalleryProvider)),
      gallery.skip(1).followedBy([rail.first]),
    );
    expect(ids(home.read(heroItemsProvider)), isNot(contains('0')));
    expect(ids(home.read(forYouProvider).items), rail.skip(1).take(6));
  });

  test('les suggestions reçues respectent les exclusions de série, les goûts et la galerie', () async {
    final home = await visit(
      Stream.value([
        top([card('anilist:1123'), ...List.generate(6, (i) => card('$i'))]),
        HomeSection(
          key: 'for_you',
          title: 'Pour toi',
          items: [
            card('anilist:1123'),
            card('0'),
            card('sport'),
            card('aventure', genre: 'Aventure'),
            card('aventure'),
            card('anilist:1142'),
          ],
        ),
      ]),
      taste: TasteSelection(
        loved: [card('anilist:16', genre: 'Adventure')],
        disliked: [card('anilist:8')],
      ),
    );
    expect(
      ids(home.read(visibleGalleryProvider)),
      isNot(contains('anilist:8')),
    );
    expect(ids(home.read(heroItemsProvider)), isNot(contains('anilist:8')));
    expect(ids(home.read(forYouProvider).items), ['aventure', 'sport']);
  });
}
