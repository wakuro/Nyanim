// Test réseau facultatif sur une base locale éphémère.
// flutter test test/benchmarks/season_navigation.dart -r expanded
import 'dart:io';

import 'package:anima/core/di/providers.dart';
import 'package:anima/data/local/database.dart';
import 'package:anima/data/sources/local_catalog.dart';
import 'package:anima/domain/series.dart';
import 'package:anima/domain/title_search.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const teekyuu = [
    15125,
    18121,
    20444,
    20833,
    21136,
    21301,
    21513,
    21896,
    98566,
  ];
  const jojo = [
    14719,
    20474,
    20799,
    21450,
    102883,
    131942,
    146722,
    190327,
    210482,
  ];
  for (final (name, start, expected) in [
    ('Teekyuu', 98566, teekyuu),
    ('Teekyuu', 21301, teekyuu),
    ('JoJo', 102883, jojo),
    ('JoJo', 210482, jojo),
    ('ARIA', 3297, [477, 962, 3297]),
    ('Tsurune', 153841, [100402, 153841]),
    ('Shadows House', 139093, [125038, 139093]),
    ('Kono Oto Tomare!', 108891, [103302, 108891]),
  ]) {
    test('$name depuis $start', () async {
      HttpOverrides.global = null;
      SharedPreferences.setMockInitialValues({});
      final db = AppDatabase.inMemory(profileKey: guestDatabaseFile);
      addTearDown(db.close);
      final app = ProviderContainer(
        overrides: [databaseProvider.overrideWithValue(db)],
      );
      addTearDown(app.dispose);
      final repo = app.read(catalogRepositoryProvider) as LocalCatalog;
      if (start == teekyuu.last) {
        final cards = await repo.metadata.search(name);
        final hits = TitleSearch(name)
            .results({for (final c in cards) c.id: c}, [], SearchKind.all);
        final mainIds = teekyuu.map((n) => 'anilist:$n').toSet();
        expect(
          hits.where((hit) => mainIds.contains(hit.animeId)),
          hasLength(1),
        );
        expect(hits.map((hit) => hit.animeId), contains('anilist:21079'));
      }
      final id = 'anilist:$start';
      final detail = await repo.metadata.detail(id);
      final choices = seasonChoices(
        id,
        detail.canonicalTitle,
        await repo.related(id),
      );
      expect(choices.map((c) => c.id), expected.map((n) => 'anilist:$n'));
      if (name == 'Teekyuu') {
        expect(choices.map((c) => c.label), [
          for (var i = 1; i <= 9; i++) 'Saison $i',
        ]);
      }
      expect(await repo.confirmedIds(), isEmpty);
    });
  }
}
