// Mesure facultative avec les sources publiques et une base invitée éphémère.
// flutter test test/benchmarks/search_benchmark.dart -r expanded
import 'dart:io';

import 'package:anima/core/di/providers.dart';
import 'package:anima/data/local/database.dart';
import 'package:anima/data/sources/local_catalog.dart';
import 'package:anima/domain/title_search.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('délai de recherche VOSTFR à froid puis en cache', () async {
    HttpOverrides.global = null;
    SharedPreferences.setMockInitialValues({});
    final db = AppDatabase.inMemory(profileKey: guestDatabaseFile);
    addTearDown(db.close);
    final app = ProviderContainer(
      overrides: [databaseProvider.overrideWithValue(db)],
    );
    addTearDown(app.dispose);
    final repo = app.read(catalogRepositoryProvider) as LocalCatalog;
    final query = Platform.environment['NYANIM_QUERY'] ?? 'Frieren';
    final clock = Stopwatch()..start();
    final preview = repo
        .watchSearchPage(query)
        .firstWhere((page) => page.cards.isNotEmpty);
    final first = repo
        .watchSearchCards(query)
        .firstWhere((items) => items.isNotEmpty, orElse: () => []);
    final all = repo.searchEverywhere(query);
    final page = await preview;
    debugPrint(
      'Palette ${clock.elapsedMilliseconds} ms, ${page.cards.length} fiches',
    );
    final items = await first;
    debugPrint(
      'Première réponse ${clock.elapsedMilliseconds} ms, ${items.length} fiches',
    );
    final result = await all;
    debugPrint(
      'Recherche complète ${clock.elapsedMilliseconds} ms, ${result.valueOrNull?.length} fiches',
    );
    final index = await repo.watchBrowseIndex().first;
    final titles = TitleIndex()..prepare(index.values);
    clock.reset();
    final hits = TitleSearch(query)
        .results(index, [], SearchKind.all, index: titles);
    debugPrint(
      'Index local ${clock.elapsedMicroseconds} µs, ${hits.length} œuvres',
    );
    expect(items, isNotEmpty);
    expect(hits, isNotEmpty);
  }, timeout: const Timeout(Duration(minutes: 2)));
}
