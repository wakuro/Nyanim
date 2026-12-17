import 'dart:async';

import 'package:anima/core/di/providers.dart';
import 'package:anima/data/local/database.dart';
import 'package:anima/data/sources/metadata.dart';
import 'package:anima/data/sources/nyaa.dart';
import 'package:anima/data/sources/plugins.dart';
import 'package:anima/domain/entities/anime.dart';
import 'package:anima/domain/entities/episode.dart';
import 'package:anima/domain/entities/simulcast_entry.dart';
import 'package:anima/features/simulcast/simulcast_controller.dart';
import 'package:anima/main.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Metadata extends Mock implements MetadataClient {}

class _Nyaa extends Fake implements NyaaClient {
  final first = Completer<void>();
  final week = Completer<void>();
  final requests = <List<String>>[];

  @override
  Future<Set<String>> availableProgressive(
    List<AnimeCard> cards,
    Future<BroadcastNumbering?> Function(String) numbering, {
    required Future<void> Function(Set<String>) onPartial,
    bool interactive = false,
  }) async {
    expect(interactive, isFalse);
    requests.add(cards.map((c) => c.id).toList());
    await onPartial({'anilist:2'});
    first.complete();
    await week.future;
    await onPartial({'anilist:1'});
    return {'anilist:1', 'anilist:2'};
  }
}

SimulcastEntry _entry(int id, int offset) {
  final now = DateTime.now();
  return SimulcastEntry(
    anime: AnimeCard(
      id: 'anilist:$id',
      canonicalTitle: 'Série $id',
      kind: 'tv',
      status: 'releasing',
    ),
    airsAt: DateTime(now.year, now.month, now.day + offset, 15),
    episodeNumber: 8,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ProviderContainer app;
  late _Nyaa nyaa;
  late _Metadata metadata;
  late AppDatabase db;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    db = AppDatabase.inMemory(profileKey: guestDatabaseFile);
    addTearDown(db.close);
    metadata = _Metadata();
    nyaa = _Nyaa();
    when(metadata.schedule)
        .thenAnswer((_) async => [_entry(1, -1), _entry(2, 0), _entry(3, 1)]);
    app = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        metadataProvider.overrideWithValue(metadata),
        nyaaProvider.overrideWithValue(nyaa),
      ],
    );
    addTearDown(app.dispose);
  });

  Iterable<String> visible() =>
      app.read(simulcastProvider).requireValue.map((e) => e.anime.id);

  test('deux horaires du même épisode donnent une seule diffusion', () async {
    final today = _entry(2, 0);
    final timed = SimulcastEntry(
      anime: today.anime,
      episodeNumber: 8,
      airsAt: today.airsAt.add(const Duration(hours: 1)),
      timeIsEstimated: true,
    );
    when(metadata.schedule).thenAnswer((_) async => [timed, today]);
    nyaa.week.complete();
    await app.read(simulcastProvider.notifier).refresh();
    expect(visible(), ['anilist:2']);
    expect(
      app.read(simulcastProvider).requireValue.single.airsAt,
      timed.airsAt,
    );
  });

  test('aujourd’hui vérifié avant la semaine, tri final et instantané filtré au redémarrage', () async {
    final prefs = await SharedPreferences.getInstance();
    final controller = app.read(simulcastProvider.notifier);
    final done = controller.refresh();
    await nyaa.first.future.timeout(const Duration(seconds: 3));
    expect(nyaa.requests.single.first, 'anilist:2');
    expect(visible(), ['anilist:2']);
    expect(app.read(simulcastProvider).isLoading, isTrue);
    expect(prefs.getString('simulcast.v2.$guestDatabaseFile'), isNull);
    nyaa.week.complete();
    await done;
    expect(visible(), ['anilist:1', 'anilist:2']);
    expect(app.read(simulcastProvider).isLoading, isFalse);
    expect(await db.catalogCacheDao.getCard('anilist:3'), isNull);
    verify(metadata.schedule).called(1);

    await (db.delete(
      db.vostfrProofs,
    )..where((p) => p.animeId.equals('anilist:1'))).go();
    final pending = Completer<List<SimulcastEntry>>();
    when(metadata.schedule).thenAnswer((_) => pending.future);
    app.invalidate(simulcastProvider);
    final restored = Completer<void>();
    app.listen(simulcastProvider, (_, next) {
      if (next.hasValue && !restored.isCompleted) restored.complete();
    });
    await restored.future.timeout(const Duration(seconds: 3));
    expect(visible(), ['anilist:2']);
    pending.complete([]);
    await app.read(simulcastProvider.notifier).refresh();
    expect(visible(), isEmpty);
  });

  test('désactiver la source retire les lots affichés et écarte toute réponse tardive', () async {
    app.read(sourceRefreshProvider);
    await app.read(sourcePluginsProvider.future);
    app.listen(simulcastProvider, (_, _) {});
    final done = app.read(simulcastProvider.notifier).refresh();
    await nyaa.first.future.timeout(const Duration(seconds: 3));
    expect(visible(), ['anilist:2']);
    final disabled = Completer<void>();
    app.listen(sourcePluginsProvider, (_, next) {
      if (next.valueOrNull?.single.enabled == false) disabled.complete();
    });
    await app
        .read(pluginStoreProvider)
        .save(SourcePlugin.nyaa().change(enabled: false));
    await disabled.future;
    await app.pump();
    await app.read(simulcastProvider.notifier).refresh();
    expect(visible(), isEmpty);
    nyaa.week.complete();
    await done;
    expect(visible(), isEmpty);
    expect(nyaa.requests, hasLength(1));
  });
}
