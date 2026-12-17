import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/di/providers.dart';
import '../../core/result.dart';
import '../../data/repositories/first_run_store.dart';
import '../../data/sources/local_catalog.dart';
import '../../data/sources/plugins.dart';
import '../../domain/entities/anime.dart';
import '../../domain/series.dart';
import '../../domain/entities/continue_watching.dart';
import '../../domain/entities/episode.dart';
import '../../domain/entities/user_anime_state.dart';
import '../../domain/repositories/catalog_repository.dart';

part 'home_recommendations.dart';

/// Sections de l'accueil **telles que persistées en local**.
///
/// L'écran n'observe que ce flux : il émet immédiatement, y compris au
/// démarrage à froid et hors-ligne. Un `FutureProvider` sur l'appel réseau
/// ferait réapparaître le spinner de démarrage que l'architecture
/// offline-first élimine (`app/README.md`).
final homeSectionsProvider = StreamProvider<List<HomeSection>>((ref) {
  return ref.watch(homeRepositoryProvider).watchHomeSections();
});

final viewingProvider = StreamProvider.autoDispose<Map<String, Viewing>>((ref) {
  final repo = ref.watch(homeRepositoryProvider);
  if (repo is! LocalCatalog) return Stream.value(const {});
  return repo.watchViewing();
});

/// Rafraîchissement réseau, déclenché en tâche de fond. Son résultat n'est
/// jamais attendu par un widget : il écrit dans drift, et c'est l'écriture
/// qui met l'écran à jour.
final homeRefreshProvider = FutureProvider<void>((ref) async {
  final result = await ref.watch(homeRepositoryProvider).refreshHome();
  final failure = result.errorOrNull;
  if (failure != null) throw failure;
});

/// La veille appartient à la session, y compris en lecture ou fenêtre réduite.
/// Ne pas dépendre des animations : une fenêtre masquée ne reçoit plus de frames.
final releaseUpdatesProvider = Provider<void>((ref) {
  ref.listen(homeRefreshProvider, (_, _) {});
  void refresh() {
    if (!ref.read(homeRefreshProvider).isLoading) {
      ref.refresh(homeRefreshProvider.future).ignore();
    }
  }

  var scanning = false;
  final timer = Timer.periodic(const Duration(minutes: 1), (tick) {
    if (tick.tick % 5 == 0) return refresh();
    final repo = ref.read(homeRepositoryProvider);
    if (repo is! LocalCatalog || scanning) return;
    scanning = true;
    repo.refreshReleases().whenComplete(() => scanning = false).ignore();
  });
  var suspended = false;
  final lifecycle = AppLifecycleListener(
    onStateChange: (state) {
      if (state == AppLifecycleState.paused) suspended = true;
      if (state == AppLifecycleState.resumed && suspended) {
        suspended = false;
        refresh();
      }
    },
  );
  ref.onDispose(() {
    timer.cancel();
    lifecycle.dispose();
  });
});

final continueWatchingProvider = StreamProvider<List<ContinueWatchingItem>>((
  ref,
) {
  return ref
      .watch(homeRepositoryProvider)
      .watchContinueWatching()
      .map((rows) => distinctSeries(rows, (e) => e.animeId));
});

final nextEpisodesProvider =
    StreamProvider.autoDispose<List<ContinueWatchingItem>>((ref) {
      final repo = ref.watch(homeRepositoryProvider);
      if (repo is! LocalCatalog) return Stream.value(const []);
      return repo.watchNextEpisodes();
    });

/// Les suites ont souvent leur propre fiche S01 sur AniList. La coordonnée
/// de diffusion ne change ni l'identifiant local ni la progression.
final broadcastNumberingProvider = FutureProvider.autoDispose
    .family<BroadcastNumbering?, String>((ref, id) async {
      final repo = ref.watch(homeRepositoryProvider);
      if (repo is! LocalCatalog) return null;
      return repo.metadata.numbering(id);
    });

/// Une nouvelle diffusion n'est pas forcément dans la dernière fiche ouverte.
/// Ne préparer les images que pour les tuiles de suivi visibles.
final nextArtworkProvider = FutureProvider.autoDispose
    .family<void, (String, String)>((ref, key) async {
      final repo = ref.watch(homeRepositoryProvider);
      if (repo is! LocalCatalog) return;
      final (id, ep) = key;
      final local = await repo.cache.getAnime(id, onlyEpisode: ep);
      final anime = local ?? (await repo.getAnime(id)).valueOrNull;
      final episode = anime?.episodes.where((e) => e.id == ep).firstOrNull;
      if (episode == null ||
          episode.stillImageUrl != null ||
          episode.thumbnailUrl != null) {
        return;
      }
      await repo.enrichEpisodes(id).drain<void>();
    });

typedef HeroTaste = ({Set<String> loved, Set<String> disliked});

/// Les identifiants sont propres au couple serveur/compte. Une sauvegarde
/// dans l'éditeur prévaut sur une lecture réseau commencée avant celle-ci.
final heroTasteProvider =
    StateNotifierProvider<HeroTasteController, HeroTaste?>((ref) {
      return HeroTasteController(
        ref.watch(profileKeyProvider),
        ref.watch(catalogRepositoryProvider),
        local: true,
      );
    });

class HeroTasteController extends StateNotifier<HeroTaste?> {
  HeroTasteController(String? account, this._catalog, {this.local = false})
    : _key = account == null
          ? null
          : '${local ? 'local' : 'hero'}.taste.$account',
      super(
        account == null ? (loved: <String>{}, disliked: <String>{}) : null,
      ) {
    if (_key != null) _load();
  }

  final String? _key;
  final bool local;
  final CatalogRepository _catalog;
  SharedPreferences? _cachedPreferences;
  Map<String, AnimeCard> _references = const {};
  Set<String> genresFor(Set<String> ids) => {
    for (final id in ids) ...genreKeys(_references[id]?.genres ?? const []),
  };
  bool _saved = false;
  Future<Result<TasteSelection, AppFailure>>? _pending;
  TasteSelection? _selection;
  DateTime? _received;

  // Ne jamais initialiser un formulaire remplaçant les deux listes avec les
  // seuls identifiants locaux (qui ne contiennent ni titre ni illustration).
  TasteSelection? get recentSelection =>
      _received != null &&
          DateTime.now().difference(_received!) < const Duration(minutes: 1)
      ? _selection
      : null;

  Future<Result<TasteSelection, AppFailure>> loadSelection() =>
      _pending ??= _catalog.getTaste().whenComplete(() => _pending = null);

  Future<void> preload() async {
    if (recentSelection != null) return;
    final previous = _selection;
    final taste = (await loadSelection()).valueOrNull;
    if (mounted && identical(previous, _selection) && taste != null) {
      await updateTaste(taste);
    }
  }

  Future<void> _load() async {
    final cached = await _preferences();
    if (!mounted || _saved) return;
    _cachedPreferences = cached;
    final ids = cached?.getStringList(_key!) ?? const <String>[];
    if (local && cached != null) {
      _references = FirstRunStore.cards(
        cached,
        _key!.substring('local.taste.'.length),
      );
    }
    state = (
      loved: {
        for (final id in ids)
          if (id.startsWith('+')) id.substring(1),
      },
      disliked: {
        for (final id in ids)
          if (id.startsWith('-')) id.substring(1),
      },
    );
    if (local && state!.loved.every(_references.containsKey)) {
      return;
    }
    final result = await loadSelection();
    final taste = result.valueOrNull;
    // Un profil modifié sur un autre appareil remplace le cache, sauf si
    // l'utilisateur a enregistré ses goûts depuis le début de la requête.
    if (mounted && !_saved && taste != null) {
      await updateTaste(taste);
    }
  }

  Future<SharedPreferences?> _preferences() async {
    try {
      return await SharedPreferences.getInstance();
    } on Exception {
      return null;
    }
  }

  Future<void> updateTaste(TasteSelection selection) async {
    _references = {for (final c in selection.loved) c.id: c};
    _saved = true;
    _selection = selection;
    _received = DateTime.now();
    final next = (
      loved: selection.loved.map((c) => c.id).toSet(),
      disliked: selection.disliked.map((c) => c.id).toSet(),
    );
    state = next;
    if (_key == null || local) return;
    final prefs = await _preferences();
    if (!mounted || state != next) return;
    try {
      await prefs?.setStringList(_key, [
        for (final id in next.loved) '+$id',
        for (final id in next.disliked) '-$id',
      ]);
    } on Exception {
      // Le profil reste utilisable en mémoire si le disque est indisponible.
    }
  }
}

final heroItemsProvider = Provider.autoDispose<List<AnimeCard>>((ref) {
  final visit = ref.watch(_visitProvider);
  if (visit == null) return const [];
  return visit.banners.select(_heroItems(ref, posters: false), galleryLimit);
});
final galleryItemsProvider = Provider.autoDispose<List<AnimeCard>>(
  (ref) => _heroItems(ref, posters: true),
);

const galleryLimit = 6;
const galleryDiscoveries = 'gallery_discoveries';

final galleryFailuresProvider = StateProvider.autoDispose<Set<String>>((ref) {
  ref.listen(homeRefreshProvider, (_, next) {
    if (next is AsyncData<void>) ref.invalidateSelf();
  });
  return const {};
});

final _availablePostersProvider = Provider.autoDispose<List<AnimeCard>>((ref) {
  final candidates = ref.watch(galleryItemsProvider);
  final failed = ref.watch(galleryFailuresProvider);
  final plugins =
      candidates.any((c) => c.coverImageUrl?.startsWith('nyanim-art:') == true)
      ? ref.watch(sourcePluginsProvider).valueOrNull ?? const <SourcePlugin>[]
      : const <SourcePlugin>[];
  return candidates.where((card) {
    final url = resolveArtwork(card.coverImageUrl, plugins);
    return url != null && url.isNotEmpty && !failed.contains(url);
  }).toList();
});

/// Partagée avec « Voir tout » : une remplaçante ne doit pas aussi apparaître
/// dans la sélection locale sous le carrousel.
final visibleGalleryProvider = Provider.autoDispose<List<AnimeCard>>((ref) {
  final visit = ref.watch(_visitProvider);
  if (visit == null) return const [];
  return visit.posters.select(
    ref.watch(_availablePostersProvider),
    galleryLimit,
  );
});

/// Le catalogue local ne fournit pas de section personnalisée. Compléter la
/// galerie avec les affiches restantes du même flux VOSTFR, sans élargir
/// la sélection à l’index de recherche (qui inclut les séries terminées).
final forYouProvider = Provider.autoDispose<HomeSection>(
  (ref) => _forYou(ref, phone: true),
);
final desktopForYouProvider = Provider.autoDispose<HomeSection>(
  (ref) => _forYou(ref, phone: false),
);

List<AnimeCard> _heroItems(Ref ref, {required bool posters}) {
  final sections = ref.watch(homeSectionsProvider).valueOrNull ?? const [];
  if (sections.isEmpty) return const <AnimeCard>[];
  final taste = ref.watch(heroTasteProvider);
  // Attendre uniquement les exclusions locales avant la première image.
  if (taste == null) return const [];
  final watching = ref.watch(continueWatchingProvider).valueOrNull ?? const [];
  return rankHeroItems(
    sections,
    posters: posters,
    loved: taste.loved,
    preferredGenres: ref
        .read(heroTasteProvider.notifier)
        .genresFor(taste.loved),
    disliked: taste.disliked,
    watching: {for (final item in watching) item.animeId},
    includeReserves: true,
  );
}

/// L'affinité fait gagner jusqu'à quatre places dans chaque groupe. La
/// rotation peut ensuite piocher au-delà des tendances déjà présentées.
List<AnimeCard> rankHeroItems(
  List<HomeSection> sections, {
  bool posters = false,
  bool includeReserves = false,
  Set<String> preferredGenres = const {},
  required Set<String> loved,
  required Set<String> disliked,
  required Set<String> watching,
}) {
  final top = sections
      .where((s) => s.key == 'top_month')
      .expand((s) => s.items);
  final suggestions = sections
      .where((s) => s.key == 'for_you')
      .expand((s) => s.items);
  final known = loved.map(seriesKey).toSet();
  final ongoing = watching.map(seriesKey).toSet();
  final preferred = {
    ...preferredGenres,
    for (final card in sections.expand((s) => s.items))
      if (known.contains(seriesKey(card.id)) ||
          ongoing.contains(seriesKey(card.id)))
        ...genreKeys(card.genres),
  };
  final affinity = {
    for (final (rank, card) in suggestions.indexed)
      seriesKey(card.id): (4 - rank * .25).clamp(1.0, 4.0),
  };
  double boost(AnimeCard card) => known.contains(seriesKey(card.id))
      ? 4
      : ongoing.contains(seriesKey(card.id))
      ? 3
      : affinity[seriesKey(card.id)] ??
            (preferred.isEmpty
                ? 0
                : genreKeys(card.genres)
                          .intersection(preferred)
                          .length
                          .clamp(0, 3) *
                      1.25);
  Iterable<AnimeCard> rank(Iterable<AnimeCard> cards) {
    final ranked =
        [
          for (final (i, card) in cards.indexed)
            (card: card, rank: i, position: i - boost(card)),
        ]..sort((a, b) {
          final order = a.position.compareTo(b.position);
          return order != 0 ? order : a.rank.compareTo(b.rank);
        });
    return ranked.map((entry) => entry.card);
  }

  final ordered = [
    ...rank(top),
    ...rank(suggestions),
    ...rank(
      sections
          .where((s) => s.key != 'top_month' && s.key != 'for_you')
          .expand((s) => s.items),
    ),
  ];
  final seen = disliked.map(seriesKey).toSet();
  if (posters) {
    // Garder les remplaçantes après les six premières : une source peut
    // disparaître ou une affiche échouer au décodage sur l’appareil.
    return ordered
        .where(
          (card) =>
              card.displayTitle.trim().isNotEmpty &&
              card.coverImageUrl?.trim().isNotEmpty == true &&
              seen.add(seriesKey(card.id)),
        )
        .toList();
  }
  final eligible = ordered
      .where(
        (card) =>
            (card.id.startsWith('anilist:') ||
                card.id.startsWith('tmdb:') ||
                (card.bannerUhd == true &&
                    card.logoImageUrl?.trim().isNotEmpty == true)) &&
            card.bannerImageUrl?.trim().isNotEmpty == true &&
            card.synopsis?.trim().isNotEmpty == true &&
            card.displayTitle.trim().isNotEmpty &&
            card.status.trim().isNotEmpty &&
            card.status != 'unknown' &&
            (card.durationMinutes ?? 0) > 0 &&
            ratingLabel(card.averageScore) != null,
      )
      .where((card) => seen.add(seriesKey(card.id)))
      .toList();
  // Ne pas faire passer une bannière AniList devant un fond natif UHD.
  final banners = [
    ...eligible.where((c) => c.bannerUhd == true),
    ...eligible.where((c) => c.bannerUhd != true),
  ];
  return includeReserves ? banners : banners.take(galleryLimit).toList();
}

/// Marque un épisode comme vu depuis la rangée « Continuer à regarder ».
///
/// Passe par le dépôt de synchronisation, donc par l'outbox : le geste
/// fonctionne hors-ligne et remontera au serveur au retour du réseau.
final markEpisodeWatchedProvider =
    Provider<Future<void> Function(ContinueWatchingItem)>((ref) {
      return (item) async {
        final now = DateTime.now().toUtc();
        await ref
            .read(syncRepositoryProvider)
            .upsertEpisodeProgress(
              UserEpisodeProgress(
                episodeId: item.episodeId,
                animeId: item.animeId,
                progressSeconds: item.durationSeconds ?? item.progressSeconds,
                durationSeconds: item.durationSeconds,
                isCompleted: true,
                completedAt: now,
                updatedAt: now,
              ),
            );
      };
    });
