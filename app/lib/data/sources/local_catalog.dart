import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart'
    show BooleanExpressionOperators, ComparableExpr, Value;
import 'package:pool/pool.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/result.dart';
import '../../domain/entities/anime.dart';
import '../../domain/series.dart';
import '../../domain/entities/continue_watching.dart';
import '../../domain/entities/episode.dart';
import '../../domain/entities/simulcast_entry.dart';
import '../../domain/entities/user.dart';
import '../../domain/entities/user_anime_state.dart';
import '../../domain/repositories/catalog_repository.dart';
import '../../domain/repositories/settings_repository.dart';
import '../../domain/repositories/sync_repository.dart';
import '../../domain/version_policy.dart';
import '../../domain/title_search.dart';
import '../../features/player/skip_segments.dart';
import '../local/daos/catalog_cache_dao.dart';
import '../local/database.dart'
    show
        CachedAnimesCompanion,
        CachedEpisodesCompanion,
        CachedVersion,
        VostfrProof;
import '../remote/dto/catalog_dto.dart' show SourceDto;
import '../repositories/catalog_repository_impl.dart';
import '../repositories/first_run_store.dart';
import '../local/local_torrent_engine.dart';
import 'local_edits.dart';
import 'metadata.dart';
import 'nyaa.dart';
import 'personal_api.dart';
import 'plugins.dart';
import 'source_accounts.dart';

part 'catalog_enrichment.dart';
part 'availability.dart';
part 'release_updates.dart';
part 'version_cache.dart';
part 'viewing.dart';

const _unavailable = AppFailure(
  code: 'source_unavailable',
  message: 'Source indisponible. Vérifiez vos sources et votre connexion.',
);
const _mobile = AppFailure(
  code: 'torrent_unsupported',
  message: 'Le moteur local est indisponible sur cet appareil. Vous pouvez utiliser une API Nyanim configurée pour la lecture.',
);

/// Chaque fournisseur peut échouer indépendamment (réseau ou schéma invalide).
Future<T?> _optional<T>(Future<T> Function() work) async {
  try {
    return await work();
  } on Exception {
    return null;
  } on TypeError {
    return null;
  } on AppFailure {
    return null;
  }
}

typedef SearchPage = ({List<AnimeCard> cards, Set<String> pending});

class _SearchRequest {
  final first = Completer<Result<List<AnimeCard>, AppFailure>>();
  late final Future<Result<List<SearchHit>, AppFailure>> all;
  final _cards = <String, AnimeCard>{};
  final _preview = <String, AnimeCard>{};
  final updates = StreamController<SearchPage>.broadcast();

  SearchPage get page => (
    cards: [..._cards.values, ..._preview.values],
    pending: _preview.keys.toSet(),
  );

  // Seule la palette peut afficher les métadonnées avant la preuve VOSTFR.
  void preview(Iterable<AnimeCard> candidates) {
    final before = _preview.length;
    for (final c in candidates) {
      if (c.id.startsWith('anilist:') &&
          c.status != 'not_yet_released' &&
          !_cards.containsKey(c.id)) {
        _preview[c.id] = c;
      }
    }
    if (_preview.length != before) updates.add(page);
  }

  Future<void> publish(List<AnimeCard> cards) async {
    if (updates.isClosed || cards.isEmpty) return;
    final before = _cards.length;
    for (final card in cards) {
      _preview.remove(card.id);
      _cards[card.id] = card;
    }
    if (before == _cards.length) return;
    if (!first.isCompleted) first.complete(Result.ok(_cards.values.toList()));
    updates.add(page);
  }
}

class LocalCatalog
    with LocalEdits
    implements HomeRepository, CatalogRepository {
  LocalCatalog({
    required this.profileKey,
    required this.cache,
    required this.store,
    required this.accounts,
    required this.metadata,
    required this.nyaa,
    required this.settings,
    required this.sync,
    bool? localPlayback,
  }) : localPlayback = localPlayback ?? LocalTorrentEngine.supported;

  final bool localPlayback;
  final _resolving = <(String, String, String), Future<EpisodeSources?>>{};

  @override
  final String profileKey;
  @override
  final CatalogCacheDao cache;
  final PluginStore store;
  final SourceAccounts accounts;
  final MetadataClient metadata;
  final NyaaClient nyaa;
  final SettingsRepository settings;
  final SyncRepository sync;
  final _pending = <String, Future<Result<Anime, AppFailure>>>{};
  final _searches = <String, _SearchRequest>{};
  final _imports = <(String, int), Set<(String, String)>>{};
  // Le fichier demandé peut appartenir à une instance différente de la fiche.
  // Cette correspondance ne sort pas de la session de lecture locale.
  final _routes = <(String, String), ({String episode, String origin})>{};
  int _revision = 0;
  Future<void>? _releaseScan;

  Future<void> refreshReleases() =>
      _releaseScan ??= _scanReleases(_revision)
          .whenComplete(() => _releaseScan = null);
  final _checks = Pool(4);
  final _checking = <(String, String), Future<void>>{};

  Future<PersonalApi> _api(SourcePlugin plugin) async =>
      PersonalApi(plugin, await accounts.client(plugin), cache);
  Future<PersonalApi?> _owner(String id) async {
    final list = await store.all();
    final plugin = list
        .where((p) => p.active && !p.isNyaa && id.startsWith('api:${p.id}:'))
        .firstOrNull;
    return plugin == null ? null : await _api(plugin);
  }

  /// La liste des tâches détermine l'ordre, indépendamment de la latence.
  Future<Result<List<T>, AppFailure>> _merge<T>(
    Future<List<T>> Function() main,
    Future<List<T>> Function(PersonalApi) read, {
    Future<List<T>> Function()? withoutNyaa,
  }) async {
    final plugins = await store.all();
    final tasks = <Future<List<T>?>>[];
    if (withoutNyaa != null &&
        plugins.any((p) => p.active) &&
        !plugins.any((p) => p.isNyaa && p.active)) {
      tasks.add(_optional(withoutNyaa));
    }
    for (final plugin in plugins) {
      if (!plugin.active) continue;
      if (plugin.isNyaa) {
        tasks.add(_optional(main));
      } else {
        tasks.add(_optional(() async => read(await _api(plugin))));
      }
    }
    if (tasks.isEmpty) return Result.ok(<T>[]);
    final batches = (await Future.wait(tasks)).nonNulls;
    if (batches.isEmpty) return const Result.err(_unavailable);
    return Result.ok(batches.expand((b) => b).toList());
  }

  @override
  Stream<List<HomeSection>> watchHomeSections() =>
      _withExpiry(cache.watchHomeSections()).asyncMap((sections) async {
        final verified = await _visibleSections(sections);
        return _personalize(verified, await viewing());
      });

  Stream<Map<String, AnimeCard>> watchBrowseIndex() =>
      _withExpiry(cache.watchCardIndex()).asyncMap((index) async {
        final ids = await confirmedIds();
        return {
          for (final c in index.values)
            if (ids.contains(c.id)) c.id: c,
        };
      });

  Stream<List<ContinueWatchingItem>> watchNextEpisodes() {
    final db = store.db;
    final updates = db.customSelect(
      'SELECT 1 AS next_progress',
      readsFrom: {
        db.cachedHomeSections,
        db.cachedEpisodes,
        db.episodeProgressTable,
        db.animeStates,
        db.sourcePlugins,
      },
    );
    // Une preuve peut arriver pendant une recherche lente. Relire alors les
    // seules données locales, sans relancer la recherche qui vient de l'écrire.
    return Stream.multi((out) {
      var generation = 0;
      Future<void> publish(bool checkSources) async {
        final request = ++generation;
        try {
          final items = await _nextEpisodes(checkSources: checkSources);
          if (request == generation && !out.isClosed) out.add(items);
        } catch (error, stack) {
          if (request == generation && !out.isClosed) {
            out.addError(error, stack);
          }
        }
      }

      final proofs = db
          .customSelect('SELECT 1 AS next_proofs', readsFrom: {db.vostfrProofs})
          .watch()
          .skip(1)
          .listen((_) => publish(false), onError: out.addError);
      final changes = _withExpiry(
        updates.watch(),
      ).listen((_) => publish(true), onError: out.addError, onDone: out.close);
      out.onCancel = () async {
        generation++;
        await Future.wait([proofs.cancel(), changes.cancel()]);
      };
    });
  }

  Future<({List<AnimeCard> items, bool hasNext})> categoryPage(
    String key,
    int page,
  ) async {
    if (!(await store.all()).any((p) => p.active && p.isNyaa)) {
      return (items: <AnimeCard>[], hasNext: false);
    }
    final raw = await metadata.categoryPage(key, page);
    final items = await _verified(raw.items);
    await cache.upsertCards(items);
    return (items: items, hasNext: raw.hasNext);
  }

  @override
  Stream<List<ContinueWatchingItem>> watchContinueWatching() =>
      cache.watchContinueWatching(limit: null);

  @override
  Future<Result<List<HomeSection>, AppFailure>> refreshHome() async {
    final revision = ++_revision;
    final result = await _merge(
      metadata.home,
      (api) => api.home(),
      withoutNyaa: () async => (await metadata.home())
          .where((s) => s.key == 'latest_episodes')
          .toList(),
    );
    final sections = result.valueOrNull;
    if (sections == null) return result;
    if (revision != _revision) {
      return Result.ok(await watchHomeSections().first);
    }
    return Result.ok(await _refreshVerified(sections, revision));
  }

  @override
  Future<Result<Anime, AppFailure>> getAnime(String animeId) =>
      _pending.putIfAbsent(
        animeId,
        () => _detail(animeId).whenComplete(() {
          _pending.remove(animeId);
        }),
      );

  Future<Result<Anime, AppFailure>> _detail(String id) async {
    final portable = id.startsWith('tmdb:');
    final previous = portable ? await cache.getAnime(id, original: true) : null;
    final fresh = await _optional(() async {
      if (id.startsWith('api:')) {
        final api = await _owner(id);
        if (api == null) throw _unavailable;
        return api.detail(id);
      }
      if (portable) {
        if (!await metadata.isAnimation(id)) throw _unavailable;
        for (final plugin in await store.all()) {
          if (!plugin.active || plugin.isNyaa) continue;
          final match = await _optional(
            () async => (await _api(plugin)).detail(id),
          );
          if (match != null && match.episodes.isNotEmpty) return match;
        }
      }
      return metadata.detail(id);
    });
    final anime = fresh ?? previous ?? await cache.getAnime(id, original: true);
    if (anime == null) return const Result.err(_unavailable);
    final edited = await applyEdits(
      anime,
      previous: fresh == null ? null : previous,
    );
    return cache.transaction(() async {
      final edit = (await getAnimeOverride(id)).valueOrNull;
      await cache.upsertAnime(edited, edit: edit);
      final stored = await cache.getAnime(id);
      return Result.ok(stored == null ? edited : await applyEdits(stored));
    });
  }

  @override
  Future<Result<void, AppFailure>> cacheMissingCards(List<String> ids) async {
    final existing = await cache.cachedCardIds(ids);
    final missing = ids.toSet().difference(existing).toList();
    var failed = false;
    for (var i = 0; i < missing.length; i += 3) {
      final group = await Future.wait(missing.skip(i).take(3).map(getAnime));
      if (group.any((result) => result.isErr)) failed = true;
    }
    return failed ? const Result.err(_unavailable) : const Result.ok(null);
  }

  @override
  Future<Result<List<SearchHit>, AppFailure>> searchEverywhere(String query) =>
      _request(query).all;

  /// Abonnement à la même recherche que [searchEverywhere]. Rejouer les
  /// cartes déjà reçues si la palette se rouvre pendant les vérifications.
  Stream<List<AnimeCard>> watchSearchCards(String query) =>
      watchSearchPage(query)
          .where(
            (page) =>
                page.pending.isEmpty || page.cards.length > page.pending.length,
          )
          .map(
            (page) =>
                page.cards.where((c) => !page.pending.contains(c.id)).toList(),
          );

  Stream<SearchPage> watchSearchPage(String query) =>
      Stream<SearchPage>.multi((out) {
        final request = _request(query);
        if (request._cards.isNotEmpty || request._preview.isNotEmpty) {
          out.add(request.page);
        }
        final sub = request.updates.stream.listen(out.add, onDone: out.close);
        out.onCancel = sub.cancel;
      }).asyncMap((page) async {
        if (store.db.isClosing || page.cards.isEmpty) {
          return (cards: <AnimeCard>[], pending: <String>{});
        }
        final preview =
            page.pending.isNotEmpty &&
            (await store.all()).any((p) => p.isNyaa && p.active);
        if (preview && page.cards.length == page.pending.length) return page;
        final visible = await confirmedIds();
        final pending = preview ? page.pending.difference(visible) : <String>{};
        return (
          cards: page.cards
              .where((c) => visible.contains(c.id) || pending.contains(c.id))
              .toList(),
          pending: pending,
        );
      });

  _SearchRequest _request(String query) {
    final term = query.trim();
    return _searches.putIfAbsent(term, () {
      final request = _SearchRequest();
      request.all = _search(term, request)
          .then((result) {
            final cards = result.map(
              (hits) => [
                for (final hit in hits)
                  if (hit.isCatalogued)
                    request._cards[hit.animeId] ?? hit.toCard(),
              ],
            );
            if (!request.first.isCompleted) request.first.complete(cards);
            request.updates.add((cards: cards.valueOrNull ?? [], pending: {}));
            return result;
          })
          .whenComplete(() {
            if (!request.first.isCompleted) {
              request.first.complete(const Result.err(_unavailable));
            }
            unawaited(request.updates.close());
            _searches.remove(term);
          });
      // La première réponse peut être le seul abonné (premier démarrage).
      request.all.ignore();
      return request;
    });
  }

  Future<Result<List<SearchHit>, AppFailure>> _search(
    String query,
    _SearchRequest request,
  ) async {
    if (query.trim().isEmpty) return const Result.ok([]);
    final result = await _merge(() => _searchPublic(query, request), (
      api,
    ) async {
      final raw = await api.search(query.trim());
      final catalogued = {
        for (final h in raw)
          if (h.isCatalogued) h.animeId!,
      };
      final allowed = (await _verified(
        raw.map((h) => h.toCard()),
        owner: api.plugin,
        interactive: true,
        onPartial: (cards) => request.publish([
          for (final c in cards)
            if (catalogued.contains(c.id)) c,
        ]),
        unimported: {
          for (final h in raw)
            if (!h.isCatalogued) h.toCard().id,
        },
      )).map((c) => c.id).toSet();
      final hits = raw.where((h) => allowed.contains(h.toCard().id)).toList();
      await request.publish(
        hits.where((h) => h.isCatalogued).map((h) => h.toCard()).toList(),
      );
      for (final hit in hits.where((h) => !h.isCatalogued)) {
        (_imports[(hit.mediaType, hit.tmdbId!)] ??= {}).add((
          api.plugin.id,
          api.plugin.url!,
        ));
      }
      while (_imports.length > 1024) {
        _imports.remove(_imports.keys.first);
      }
      return hits;
    });
    if (store.db.isClosing) return const Result.err(_unavailable);
    final hits = result.valueOrNull;
    if (hits == null) {
      final cached = (await watchBrowseIndex().first).values.where(
        TitleSearch(query).matches,
      );
      return cached.isEmpty ? result : Result.ok(cached.map(_hit).toList());
    }
    final seen = <String>{};
    // Une source a pu être désactivée pendant la recherche des alias.
    final visible = await confirmedIds();
    final unique =
        [
              ...hits.where((h) => h.isCatalogued),
              ...hits.where((h) => !h.isCatalogued),
            ]
            .where((hit) => visible.contains(hit.toCard().id))
            .where(
              (hit) => seen.add(
                hit.tmdbId == null
                    ? hit.animeId!
                    : 'tmdb:${hit.mediaType}:${hit.tmdbId}',
              ),
            )
            .toList();
    await cache.upsertCards([
      for (final hit in unique)
        if (hit.isCatalogued && !hit.animeId!.startsWith('anilist:'))
          hit.toCard(),
    ], fromSearch: true);
    return Result.ok(unique);
  }

  Future<List<SearchHit>> _searchPublic(
    String query,
    _SearchRequest request,
  ) async {
    final search = TitleSearch(query);
    Future<List<AnimeCard>> verify(Iterable<AnimeCard> candidates) async {
      if (store.db.isClosing) return [];
      request.preview(candidates);
      final cards = await _verified(
        candidates,
        interactive: true,
        onPartial: request.publish,
      );
      if (store.db.isClosing) return [];
      await request.publish(cards);
      await cache.upsertCards(cards, fromSearch: true);
      return cards;
    }

    final cards = await verify(await metadata.search(query));
    if (store.db.isClosing) return [];
    bool exact(AnimeCard c) => [
      c.canonicalTitle,
      c.titleRomaji,
      c.titleEnglish,
      c.titleNative,
      c.titleFr,
    ].nonNulls.any(search.closeTitle);
    if (cards.any(exact)) return cards.map(_hit).toList();
    final words = TitleSearch.words(query);
    final active = (await store.all()).any((p) => p.isNyaa && p.active);
    final guesses = active && words.isNotEmpty
        ? await _optional(
            () => nyaa.discover(query).timeout(const Duration(seconds: 4)),
          )
        : null;
    final terms = {...?guesses}
      ..removeWhere((s) => s.toLowerCase() == query.toLowerCase());
    if (terms.isEmpty &&
        words.length > 1 &&
        (cards.isEmpty || cards.every((c) => c.isMovie))) {
      terms.addAll([words.last, words.first]);
    }
    final more = await Future.wait(
      terms.take(2).map((s) async {
        final found = await _optional(() => metadata.search(s));
        final match = TitleSearch(s);
        return (found ?? const <AnimeCard>[]).where(
          (c) => exact(c) || (guesses?.contains(s) == true && match.matches(c)),
        );
      }),
    );
    final extra = await verify(more.expand((batch) => batch));
    return [
      ...extra.where((c) => !c.isMovie),
      ...cards,
      ...extra.where((c) => c.isMovie),
    ].map(_hit).toList();
  }

  SearchHit _hit(AnimeCard c) => SearchHit(
    title: c.displayTitle,
    animeId: c.id,
    tmdbId: c.tmdbId,
    mediaType: c.mediaType ?? (c.isMovie ? 'movie' : 'tv'),
    titleRomaji: c.titleRomaji,
    year: c.seasonYear,
    coverImageUrl: c.coverImageUrl,
    bannerImageUrl: c.bannerImageUrl,
    logoImageUrl: c.logoImageUrl,
    colorHex: c.colorHex,
    kind: c.kind,
    status: c.status,
    averageScore: c.averageScore,
  );

  @override
  Future<Result<List<AnimeCard>, AppFailure>> search(String query) async {
    final request = _request(query);
    // Les écrans sans index préchargé peuvent aussi répondre hors ligne,
    // sans attendre la requête de métadonnées lancée en parallèle.
    if (!request.first.isCompleted && query.trim().isNotEmpty) {
      final local = await _optional(() => watchBrowseIndex().first);
      if (local != null && !request.first.isCompleted) {
        final hits = TitleSearch(query).results(local, [], SearchKind.all);
        if (hits.isNotEmpty) {
          return Result.ok([for (final h in hits) local[h.animeId]!]);
        }
      }
    }
    final first = await request.first.future;
    if (store.db.isClosing) return const Result.err(_unavailable);
    final visible = await confirmedIds();
    return first.map(
      (cards) => cards.where((c) => visible.contains(c.id)).toList(),
    );
  }

  @override
  Future<Result<AnimeCard, AppFailure>> importAnime(
    int tmdbId, {
    String mediaType = 'tv',
  }) async {
    final id = 'tmdb:$mediaType:$tmdbId';
    if (await _optional(() => metadata.isAnimation(id)) != true) {
      return const Result.err(_unavailable);
    }
    final candidates = _imports[(mediaType, tmdbId)];
    if (candidates != null) {
      for (final plugin in await store.all()) {
        if (!plugin.active || !candidates.contains((plugin.id, plugin.url))) {
          continue;
        }
        final imported = await _optional(
          () async => (await _api(plugin)).importCard(tmdbId, mediaType),
        );
        if (imported == null) continue;
        await cache.upsertCards([imported]);
        return Result.ok(imported);
      }
      return const Result.err(_unavailable);
    }
    await getAnime(id);
    final card = await cache.getCard(id);
    return card == null ? const Result.err(_unavailable) : Result.ok(card);
  }

  @override
  Future<Result<List<SimulcastEntry>, AppFailure>> getSimulcast({
    void Function(List<SimulcastEntry>)? onPartial,
  }) async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    // Vérifier chaque planning dès sa réception, sans attendre une autre
    // instance. Garder les homonymes dans le même lot pour la comparaison.
    Future<List<SimulcastEntry>> verify(List<SimulcastEntry> entries) async {
      if (store.db.isClosing || entries.isEmpty) return [];
      final ordered = [...entries]
        ..sort((a, b) {
          final first = a.day == today;
          if (first != (b.day == today)) return first ? -1 : 1;
          return a.airsAt.compareTo(b.airsAt);
        });
      final sent = <String>{};
      Future<void> publish(List<AnimeCard> cards) async {
        if (onPartial == null || store.db.isClosing) return;
        final added = cards.map((c) => c.id).where(sent.add).toSet();
        if (added.isNotEmpty) {
          onPartial(ordered.where((e) => added.contains(e.anime.id)).toList());
        }
      }

      final cards = await _verified(
        ordered.map((e) => e.anime),
        onPartial: onPartial == null ? null : publish,
      );
      await publish(cards);
      final ids = cards.map((c) => c.id).toSet();
      return ordered.where((e) => ids.contains(e.anime.id)).toList();
    }

    final result = await _merge(
      () async => verify(await metadata.schedule()),
      (api) async => verify(await api.schedule()),
    );
    final rows = result.valueOrNull;
    if (rows != null && rows.isNotEmpty && !store.db.isClosing) {
      // Une preuve peut avoir expiré ou sa source avoir été désactivée
      // pendant la réponse d'une autre instance.
      final ids = await confirmedIds();
      final merged = mergeAirings(rows.where((e) => ids.contains(e.anime.id)));
      rows
        ..clear()
        ..addAll(merged);
      await cache.upsertCards(
        {for (final e in rows) e.anime.id: e.anime}.values.toList(),
      );
    }
    return result;
  }

  @override
  Future<Result<EpisodeSources, AppFailure>> getEpisodeSources(
    String episodeId, {
    Future<void>? untilCancelled,
    void Function(EpisodeSources)? onUpdated,
  }) async {
    final db = store.db;
    var stopped = false;
    final cancellation = untilCancelled?.then((_) {
      stopped = true;
      return const Result<EpisodeSources, AppFailure>.err(
        AppFailure(
          code: 'episode_source_search_cancelled',
          message: 'Recherche annulée.',
        ),
      );
    });
    final cached = await (db.select(
      db.cachedEpisodes,
    )..where((t) => t.id.equals(episodeId))).getSingleOrNull();
    if (stopped) return cancellation!;
    final id =
        cached?.animeId ??
        RegExp(r'^(.+):s\d+:e\d+$').firstMatch(episodeId)?.group(1);
    if (id == null) return const Result.err(_unavailable);
    var anime = await cache.getAnime(id, onlyEpisode: episodeId);
    if (anime == null && id.startsWith('anilist:')) {
      final card = await cache.getCard(id);
      final n = int.tryParse(episodeId.split(':e').last);
      if (card != null &&
          n != null &&
          episodeId == _episodeKey(id, n) &&
          (await _proofs()).any((p) => p.episodeId == episodeId)) {
        anime = _forEpisode(card, n);
      }
    }
    anime ??= (await getAnime(id)).valueOrNull;
    final episode = anime?.episodes.where((e) => e.id == episodeId).firstOrNull;
    if (anime == null || episode == null) return const Result.err(_unavailable);
    final preferences =
        (await settings.getPreferences()).valueOrNull ?? const Preferences();
    if (stopped) return cancellation!;
    final active = (await store.all())
        .where((p) => p.active && (localPlayback || !p.isNyaa))
        .toList();
    if (active.length > 1) {
      final saved = await _cachedBatches(id, episodeId, active);
      if (stopped) return cancellation!;
      if (saved.isNotEmpty) {
        final ready = await _combine(
          episode,
          preferences,
          saved.entries.map((e) => (e.key, e.value)),
          null,
        );
        final best = ready.valueOrNull?.defaultSource;
        final dub =
            Preferences.preferredVersion(preferences.preferredLangs) == 'vf';
        if (best != null &&
            (saved.length == active.length ||
                (dub ? best.audioLangs.contains('fr') : hasVostfr(best)))) {
          if (onUpdated != null &&
              saved.length < active.length &&
              !db.isClosing) {
            final loading = _resolve(
              anime,
              episode,
              preferences,
              plugins: active,
            );
            unawaited(
              _optional(() => loading).then((result) {
                final all = result?.valueOrNull;
                if (!db.isClosing && all != null && all.defaultSource != null) {
                  onUpdated(all);
                }
              }),
            );
          }
          return ready;
        }
      }
    }
    return Future.any([_resolve(anime, episode, preferences), ?cancellation]);
  }

  Future<Result<EpisodeSources, AppFailure>> _resolve(
    Anime anime,
    Episode episode,
    Preferences preferences, {
    List<SourcePlugin>? plugins,
  }) async {
    if (store.db.isClosing) return const Result.err(_unavailable);
    final id = anime.id;
    final episodeId = episode.id;
    final active =
        plugins ?? (await store.all()).where((p) => p.active).toList();
    Future<EpisodeReference?> identify() async {
      if (id.startsWith('anilist:')) return metadata.reference(episodeId);
      final type = anime.mediaType;
      final tmdb = anime.tmdbId;
      if (tmdb == null ||
          tmdb <= 0 ||
          type == null ||
          !['tv', 'movie'].contains(type)) {
        return null;
      }
      return (
        tmdb: tmdb,
        type: type,
        season: episode.seasonNumber,
        episode: episode.episodeNumber,
      );
    }

    Future<EpisodeReference?>? reference;
    final tasks = <Future<(String, EpisodeSources)?>>[];
    AppFailure? failure;
    for (final plugin in active) {
      if (plugin.isNyaa && !localPlayback) {
        failure = _mobile;
        continue;
      }
      tasks.add(
        _optional<(String, EpisodeSources)?>(() async {
          try {
            final batch = await _versions(plugin, id, episodeId, () async {
              if (plugin.isNyaa) {
                return _nyaaSources(anime, episode, preferences);
              }
              final api = await _api(plugin);
              var target = id.startsWith('tmdb:')
                  ? await api.alias(episodeId) ?? episodeId
                  : episodeId;
              if (!target.startsWith(api.prefix)) {
                final key = await (reference ??= identify());
                if (key == null || store.db.isClosing) return null;
                final match = await api.matchEpisode(
                  anime.titleRomaji ?? anime.canonicalTitle,
                  key,
                );
                if (match == null || store.db.isClosing) return null;
                target = match;
              }
              return api.sources(target, null);
            });
            if (batch == null) return null;
            return (_sourceKey(plugin), batch);
          } on AppFailure catch (error) {
            if (failure?.code != 'episode_source_search_pending') {
              failure = error;
            }
            rethrow;
          }
        }),
      );
    }
    // Les flux RSS peuvent aussi être attendus par une autre fiche. Une
    // annulation libère ce lecteur sans annuler leur requête partagée.
    final results = await Future.wait(tasks);
    return _combine(episode, preferences, results.nonNulls, failure);
  }

  Future<Result<EpisodeSources, AppFailure>> _combine(
    Episode episode,
    Preferences preferences,
    Iterable<(String, EpisodeSources)> results,
    AppFailure? failure,
  ) async {
    if (store.db.isClosing) return const Result.err(_unavailable);
    final episodeId = episode.id;
    final enabled = {
      for (final p in await store.all())
        if (p.active) _sourceKey(p): p,
    };
    final batches = <EpisodeSources>[];
    for (final (key, batch) in results) {
      final plugin = enabled[key];
      if (plugin == null) continue;
      batches.add(batch);
      if (!plugin.isNyaa) {
        for (final source in batch.candidates) {
          _routes[(episodeId, source.id)] = (
            episode: batch.episodeId,
            origin: plugin.url!,
          );
        }
      }
    }
    while (_routes.length > 1024) {
      _routes.remove(_routes.keys.first);
    }
    if (batches.isEmpty) return Result.err(failure ?? _unavailable);
    // Seul le moteur local utilise ces coordonnées pour choisir un fichier du lot.
    final local = batches
        .where((b) => b.candidates.any((s) => s.id.startsWith('nyaa:')))
        .firstOrNull;
    final versions = selectVersions(
      episodeId: episodeId,
      season: local?.seasonNumber ?? episode.seasonNumber,
      episode: local?.episodeNumber ?? episode.episodeNumber,
      absolute: local?.absoluteNumber,
      sources: batches.expand((batch) => batch.candidates),
      preferences: preferences,
    );
    if (versions.defaultSource == null &&
        failure != null &&
        failure.code != _mobile.code) {
      return Result.err(failure);
    }
    return Result.ok(versions);
  }

  Future<(PersonalApi, String)?> _resolveVersion(
    String episodeId,
    String? releaseId,
  ) async {
    final route = _routes[(episodeId, releaseId ?? '')];
    final target = route?.episode ?? episodeId;
    final api = await _owner(target);
    if (api == null || (route != null && route.origin != api.plugin.url)) {
      return null;
    }
    return (api, target);
  }

  @override
  Future<Result<EpisodeStream, AppFailure>> prepareStream(
    String episodeId, {
    String? releaseId,
    int? fileIndex,
    double? position,
  }) async {
    final version = await _resolveVersion(episodeId, releaseId);
    if (version == null) return const Result.err(_unavailable);
    final (api, target) = version;
    return await _optional(
          () => api.stream(target, releaseId, fileIndex, position),
        ) ??
        const Result.err(_unavailable);
  }

  @override
  Future<Result<List<SkipSegment>, AppFailure>> getEpisodeSkips(
    String episodeId, {
    String? releaseId,
  }) async {
    final version = await _resolveVersion(episodeId, releaseId);
    if (version == null) return const Result.ok([]);
    final (api, target) = version;
    return api.repository.getEpisodeSkips(target.substring(api.prefix.length));
  }

  @override
  Future<Result<int, AppFailure>> setAnimeWatched(
    String animeId, {
    required bool watched,
    int? seasonNumber,
  }) async {
    final anime =
        await cache.getAnime(animeId) ?? (await getAnime(animeId)).valueOrNull;
    if (anime == null) return const Result.err(_unavailable);
    final episodes = anime.episodes.where(
      (e) => seasonNumber == null || e.seasonNumber == seasonNumber,
    );
    final now = DateTime.now().toUtc();
    await store.db.transaction(() async {
      for (final e in episodes) {
        await sync.upsertEpisodeProgress(
          UserEpisodeProgress(
            episodeId: e.id,
            animeId: animeId,
            updatedAt: now,
            durationSeconds: e.durationSeconds,
            isCompleted: watched,
            completedAt: watched ? now : null,
            isDeleted: !watched,
          ),
        );
      }
    });
    return Result.ok(episodes.length);
  }

  @override
  Future<Result<TasteSelection, AppFailure>> getTaste() async {
    final prefs = await SharedPreferences.getInstance();
    final ids = prefs.getStringList('local.taste.$profileKey') ?? [];
    final index = {
      ...FirstRunStore.cards(prefs, profileKey),
      ...await cache.watchCardIndex().first,
    };
    final missing = {
      for (final key in ids)
        if (key.length > 1 && !index.containsKey(key.substring(1)))
          key.substring(1),
    };
    if (missing.isNotEmpty) {
      // Les goûts restaurés peuvent précéder le catalogue sur cet appareil.
      // Charger les fiches ne confirme aucune source de lecture.
      await cacheMissingCards(missing.toList());
      index.addAll(await cache.watchCardIndex().first);
    }
    List<AnimeCard> cards(String sign) => [
      for (final key in ids)
        if (key.startsWith(sign) && key.length > 1)
          index[key.substring(1)] ??
              AnimeCard(
                id: key.substring(1),
                canonicalTitle: 'Titre indisponible',
                kind: 'unknown',
                status: 'unknown',
              ),
    ];
    return Result.ok(TasteSelection(loved: cards('+'), disliked: cards('-')));
  }

  @override
  Future<Result<TasteSelection, AppFailure>> setTaste({
    required List<String> lovedIds,
    required List<String> dislikedIds,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final saved = await prefs.setStringList('local.taste.$profileKey', [
      for (final id in lovedIds) '+$id',
      for (final id in dislikedIds) '-$id',
    ]);
    if (!saved) {
      return Result.err(
        AppFailure.unknown(
          'Impossible de conserver les goûts sur cet appareil.',
        ),
      );
    }
    return getTaste();
  }

  @override
  Future<Result<List<TasteSuggestion>, AppFailure>> searchTaste(
    String query,
  ) async => (await searchEverywhere(query)).map(
    (hits) => [
      for (final h in hits)
        if (h.isCatalogued || h.mediaType == 'tv')
          TasteSuggestion(
            tmdbId: h.tmdbId ?? 0,
            title: h.title,
            animeId: h.animeId,
            year: h.year,
            coverImageUrl: h.coverImageUrl,
          ),
    ],
  );

  @override
  Future<Result<AnimeCard, AppFailure>> pickTaste(int tmdbId) =>
      importAnime(tmdbId);
}
