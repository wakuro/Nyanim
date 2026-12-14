import 'dart:async';

import 'package:anima/core/di/providers.dart';
import 'package:anima/core/result.dart';
import 'package:anima/domain/entities/episode.dart';
import 'package:anima/domain/repositories/catalog_repository.dart';
import 'package:anima/features/player/player_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class _Catalog extends Mock implements CatalogRepository {}

const _pending = AppFailure(
  code: 'episode_source_search_pending',
  message: 'Recherche en cours.',
  statusCode: 503,
);

void main() {
  late _Catalog catalog;
  late ProviderContainer container;
  final provider = episodeSourcesProvider('episode');

  setUp(() {
    catalog = _Catalog();
    container = ProviderContainer(
      overrides: [catalogRepositoryProvider.overrideWithValue(catalog)],
    );
    addTearDown(container.dispose);
  });

  testWidgets('attend une recherche en cours puis retourne les sources', (
    tester,
  ) async {
    var requests = 0;
    const sources = EpisodeSources(episodeId: 'episode', totalSources: 1);
    when(
      () => catalog.getEpisodeSources(
        'episode',
        untilCancelled: any(named: 'untilCancelled'),
      ),
    ).thenAnswer((_) async {
      return ++requests == 1
          ? const Result.err(_pending)
          : const Result.ok(sources);
    });

    container.listen(provider, (_, _) {});
    final result = container.read(provider.future);
    final expectation = expectLater(result, completion(same(sources)));
    await tester.pump();
    expect(container.read(provider).isLoading, isTrue);
    await tester.pump(const Duration(seconds: 4));
    await expectation;
    expect(requests, 2);
  });

  testWidgets('cesse de consulter la file quand le lecteur disparaît', (
    tester,
  ) async {
    when(
      () => catalog.getEpisodeSources(
        'episode',
        untilCancelled: any(named: 'untilCancelled'),
      ),
    ).thenAnswer((_) async => const Result.err(_pending));

    container.listen(provider, (_, _) {});
    await tester.pump();
    container.dispose();
    await tester.pump(const Duration(seconds: 4));

    verify(
      () => catalog.getEpisodeSources(
        'episode',
        untilCancelled: any(named: 'untilCancelled'),
      ),
    ).called(1);
  });

  testWidgets('rend la main après une minute, même pendant une requête', (
    tester,
  ) async {
    final response = Completer<Result<EpisodeSources, AppFailure>>();
    var requests = 0;
    when(
      () => catalog.getEpisodeSources(
        'episode',
        untilCancelled: any(named: 'untilCancelled'),
      ),
    ).thenAnswer((invocation) {
      if (++requests == 1) return Future.value(const Result.err(_pending));
      final cancelled =
          invocation.namedArguments[#untilCancelled] as Future<void>;
      unawaited(
        cancelled.then((_) => response.complete(const Result.err(_pending))),
      );
      return response.future;
    });
    container.listen(provider, (_, _) {});
    final expectation = expectLater(
      container.read(provider.future),
      throwsA(same(_pending)),
    );

    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    await tester.pump(const Duration(seconds: 56));
    expect(container.read(provider).hasError, isTrue);
    await expectation;
    expect(requests, 2);
    expect(response.isCompleted, isTrue);
  });
}
