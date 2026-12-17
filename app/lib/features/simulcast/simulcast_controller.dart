import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/di/providers.dart';
import '../../data/sources/local_catalog.dart';
import '../../domain/entities/anime.dart';
import '../../domain/entities/simulcast_entry.dart';
import '../../domain/repositories/catalog_repository.dart';

/// Une instance par session, y compris lorsque la route est démontée.
final simulcastProvider =
    StateNotifierProvider<
      SimulcastController,
      AsyncValue<List<SimulcastEntry>>
    >((ref) {
      return SimulcastController(
        ref.watch(catalogRepositoryProvider),
        ref.watch(appConfigProvider).demo
            ? null
            : 'simulcast.v2.${ref.watch(profileKeyProvider)}',
      );
    });

/// Vérifier la fraîcheur à l'ouverture, jamais à chaque reconstruction du rail.
final simulcastScreenProvider = Provider.autoDispose((ref) {
  ref.watch(simulcastProvider.notifier).refreshIfStale();
  return ref.watch(simulcastProvider);
});

class SimulcastController
    extends StateNotifier<AsyncValue<List<SimulcastEntry>>> {
  SimulcastController(this._catalog, this._key) : super(const AsyncLoading()) {
    _restored = _restore();
    refresh();
  }

  final CatalogRepository _catalog;
  final String? _key;
  late final Future<void> _restored;
  Future<void>? _pending;
  DateTime? _received;

  void refreshIfStale() {
    // Même durée de fraîcheur que le cache du serveur. L'erreur reste
    // visible jusqu'au réessai, même si l'accueil vient d'être actualisé.
    final last = _received;
    final now = DateTime.now();
    if (last != null &&
        !state.hasError &&
        (now.day != last.day ||
            now.isBefore(last) ||
            now.difference(last) >= const Duration(minutes: 15))) {
      refresh();
    }
  }

  Future<void> refresh() =>
      _pending ??= _refresh().whenComplete(() => _pending = null);

  // Compléter l'instantané pendant les vérifications. Une correction d'heure
  // remplace le même épisode et un retour disque tardif reste secondaire.
  void _preview(List<SimulcastEntry> entries, {bool fromDisk = false}) {
    if (!mounted || entries.isEmpty) return;
    final previous = state.valueOrNull ?? const <SimulcastEntry>[];
    final merged = mergeAirings(
      fromDisk ? [...entries, ...previous] : [...previous, ...entries],
    );
    state = const AsyncLoading<List<SimulcastEntry>>().copyWithPrevious(
      AsyncData(merged),
    );
  }

  Future<void> _refresh() async {
    if (state.hasError) {
      final previous = state.valueOrNull;
      state = previous == null ? const AsyncLoading() : AsyncData(previous);
    }
    try {
      final result = _catalog is LocalCatalog
          ? await _catalog.getSimulcast(onPartial: _preview)
          : await _catalog.getSimulcast();
      if (!mounted) return;
      final entries = result.valueOrNull;
      if (entries == null) throw result.errorOrNull!;
      _received = DateTime.now();
      state = AsyncData(entries);
      if (_key != null) unawaited(_save(entries));
    } catch (error, stack) {
      // Une panne immédiate peut arriver avant la lecture du disque.
      await _restored;
      if (mounted) {
        state = AsyncError<List<SimulcastEntry>>(
          error,
          stack,
        ).copyWithPrevious(state);
      }
    }
  }

  Future<void> _restore() async {
    if (_key == null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted || _received != null) return;
      final raw = prefs.getString(_key);
      if (raw != null) {
        final ids = _catalog is LocalCatalog
            ? await _catalog.confirmedIds()
            : null;
        if (!mounted || _received != null) return;
        final restored = [
          for (final item in jsonDecode(raw) as List)
            if (ids == null || ids.contains(item['id']))
              _decode(item as Map<String, dynamic>),
        ];
        if (ids == null) {
          state = AsyncData(restored);
        } else {
          _preview(restored, fromDisk: true);
        }
      }
    } on Exception {
      // Cache illisible ou stockage indisponible : la requête continue.
    } on TypeError {
      // Instantané incompatible, à remplacer au prochain succès.
    } on RangeError {
      // Date hors de la plage de DateTime.
    }
  }

  Future<void> _save(List<SimulcastEntry> entries) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted || !identical(state.valueOrNull, entries)) return;
      await prefs.setString(_key!, jsonEncode(entries.map(_encode).toList()));
    } on Exception {
      // Le planning reçu reste disponible en mémoire.
    }
  }
}

// Instantané autonome : le cache des fiches ne contient pas l'heure ni sa
// précision et l'écriture des affiches peut encore être en cours.
Map<String, Object?> _encode(SimulcastEntry entry) {
  final card = entry.anime;
  return {
    'at': entry.airsAt.millisecondsSinceEpoch,
    'episode': entry.episodeNumber,
    'estimated': entry.timeIsEstimated,
    'id': card.id,
    'title': card.canonicalTitle,
    'romaji': card.titleRomaji,
    'fr': card.titleFr,
    'kind': card.kind,
    'status': card.status,
    'year': card.seasonYear,
    'score': card.averageScore,
    'cover': card.coverImageUrl,
    'banner': card.bannerImageUrl,
    'uhd': card.bannerUhd,
    'duration': card.durationMinutes,
    'count': card.episodeCount,
    'logo': card.logoImageUrl,
    'color': card.colorHex,
    'synopsis': card.synopsis,
    'genres': card.genres,
  };
}

SimulcastEntry _decode(Map<String, dynamic> item) => SimulcastEntry(
  airsAt: DateTime.fromMillisecondsSinceEpoch(item['at'] as int),
  episodeNumber: item['episode'] as int?,
  timeIsEstimated: item['estimated'] as bool,
  anime: AnimeCard(
    id: item['id'] as String,
    canonicalTitle: item['title'] as String,
    titleRomaji: item['romaji'] as String?,
    titleFr: item['fr'] as String?,
    kind: item['kind'] as String,
    status: item['status'] as String,
    seasonYear: item['year'] as int?,
    averageScore: (item['score'] as num?)?.toDouble(),
    coverImageUrl: item['cover'] as String?,
    bannerImageUrl: item['banner'] as String?,
    bannerUhd: item['uhd'] as bool?,
    durationMinutes: item['duration'] as int?,
    episodeCount: item['count'] as int?,
    logoImageUrl: item['logo'] as String?,
    colorHex: item['color'] as String?,
    synopsis: item['synopsis'] as String?,
    genres: List<String>.from(item['genres'] as List),
  ),
);
