import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/di/providers.dart';
import '../../data/sources/local_catalog.dart';
import '../../domain/entities/anime.dart';
import 'title_search.dart';

/// Invalider les résultats des deux recherches après une correction.
final searchRevisionProvider = Provider((ref) => Object());

/// Le catalogue et la recherche lisent le même index du compte actif.
final browseIndexProvider = StreamProvider.autoDispose<Map<String, AnimeCard>>((
  ref,
) {
  final repo = ref.watch(catalogRepositoryProvider);
  if (repo is LocalCatalog) return repo.watchBrowseIndex();
  return ref.watch(catalogCacheDaoProvider).watchCardIndex();
});

/// Préparer les variantes hors du rendu, en laissant la main entre les lots.
/// Une recherche plus rapide que la préparation peut normaliser à la volée.
final titleIndexProvider = Provider.autoDispose((ref) {
  final titles = TitleIndex();
  Timer? pending;
  ref.onDispose(() => pending?.cancel());
  ref.listen(browseIndexProvider, (_, next) {
    final cards = next.asData?.value;
    if (cards == null) return;
    pending?.cancel();
    final it = cards.values.iterator;
    void prepareBatch() {
      final batch = <AnimeCard>[];
      while (batch.length < 48 && it.moveNext()) {
        batch.add(it.current);
      }
      titles.prepare(batch);
      if (batch.length == 48) pending = Timer(Duration.zero, prepareBatch);
    }

    pending = Timer(Duration.zero, prepareBatch);
  }, fireImmediately: true);
  return titles;
});
