import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/repositories/local_settings.dart';
import '../../data/local/daos/catalog_cache_dao.dart';
import '../../domain/entities/continue_watching.dart';
import '../../domain/repositories/catalog_repository.dart';
import '../result.dart';
import '../di/providers.dart';
import 'demo_data.dart';
import 'demo_settings_repository.dart';

/// Substitutions du mode démonstration.
///
/// Le compte, ses préférences et le catalogue sont fictifs. La base locale,
/// la jointure « Continuer à regarder » et l'outbox utilisent le code de production.
List<Override> demoOverrides() => [
  authRepositoryProvider.overrideWithValue(DemoAuthRepository()),
  catalogRepositoryProvider.overrideWithValue(DemoCatalogRepository()),
  homeRepositoryProvider.overrideWith(
    (ref) => _DemoHome(ref.watch(catalogCacheDaoProvider)),
  ),
  settingsRepositoryProvider.overrideWith(
    (ref) => DemoSettingsRepository(
      preview: (url, {limit = 10}) =>
          LocalSettingsRepository('anima-demo.sqlite')
              .previewFeed(url, limit: limit),
    ),
  ),
];

class _DemoHome implements HomeRepository {
  _DemoHome(this.cache);
  final CatalogCacheDao cache;
  @override
  Stream<List<HomeSection>> watchHomeSections() => cache.watchHomeSections();
  @override
  Stream<List<ContinueWatchingItem>> watchContinueWatching() =>
      cache.watchContinueWatching();
  @override
  Future<Result<List<HomeSection>, AppFailure>> refreshHome() async =>
      Result.ok(DemoCatalog.sections);
}

/// Remplit les tables locales une fois au démarrage.
Future<void> seedDemo(ProviderContainer container) {
  return DemoCatalog.seed(
    container.read(catalogCacheDaoProvider),
    container.read(episodeProgressDaoProvider),
  );
}
