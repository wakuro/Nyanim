import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/di/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../data/sources/local_catalog.dart';
import '../../domain/entities/anime.dart';
import '../../shared/widgets/clay/clay_button.dart';
import '../../shared/widgets/clay/clay_chip.dart';
import '../../shared/widgets/clay/clay_field.dart';
import '../../shared/widgets/clay/clay_surface.dart';
import '../../shared/widgets/nyanim_loading.dart';
import '../../shared/widgets/nyanim_state.dart';
import 'browse_index.dart';
import 'search_result_tile.dart';
import 'title_search.dart';

/// Libellé du raccourci, affiché dans la barre de navigation.
final String kSearchShortcutLabel = Platform.isMacOS ? '⌘ K' : 'Ctrl K';

/// Une surcouche pour retrouver le focus et le défilement d'origine à Échap.
Future<void> showSearchOverlay(BuildContext context) {
  final reduceMotion = Motion.reduced(context);
  return showGeneralDialog(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Fermer la recherche',
    barrierColor: context.palette.voidBg.withValues(alpha: 0.55),
    transitionDuration: reduceMotion ? Duration.zero : Motion.instant,
    pageBuilder: (_, _, _) => const _SearchOverlay(),
    transitionBuilder: (context, anim, _, child) {
      if (reduceMotion) return child;
      final curved = anim.drive(CurveTween(curve: Motion.emphasized));
      return FadeTransition(opacity: curved, child: child);
    },
  );
}

class _SearchOverlay extends ConsumerStatefulWidget {
  const _SearchOverlay();

  @override
  ConsumerState<_SearchOverlay> createState() => _SearchOverlayState();
}

class _SearchOverlayState extends ConsumerState<_SearchOverlay> {
  final _controller = TextEditingController();
  final _scroll = ScrollController(keepScrollOffset: false);
  final _headerKey = GlobalKey();
  final _field = FocusNode();
  final _rows = <String, FocusNode>{};
  Timer? _debounce;
  String _query = '';
  SearchKind _kind = SearchKind.all;
  int _revision = 0;
  SearchHit? _opening;
  SearchHit? _failed;

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    _scroll.dispose();
    _field.dispose();
    for (final node in _rows.values) {
      node.dispose();
    }
    super.dispose();
  }

  // Temporiser la requête, mais retirer immédiatement les anciens résultats.
  void _onChanged(String value) {
    final query = value.trim();
    if (query == _query) {
      setState(() {});
      return;
    }
    _debounce?.cancel();
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() {
      _revision++;
      _query = query;
      _opening = _failed = null;
      _debounce = null;
      if (query.length >= 2) {
        _debounce = Timer(const Duration(milliseconds: 110), () {
          setState(() => _debounce = null);
        });
      }
    });
  }

  void _filter(SearchKind kind) {
    if (_scroll.hasClients) _scroll.jumpTo(0);
    if (kind != _kind) {
      setState(() {
        _kind = kind;
        _revision++;
        _opening = _failed = null;
      });
    }
    _field.requestFocus();
  }

  bool get _current => mounted && ModalRoute.isCurrentOf(context) == true;

  void _close() {
    if (_current) Navigator.pop(context);
  }

  String _rowId(SearchHit hit) =>
      hit.animeId ?? '${hit.mediaType}:${hit.tmdbId}';

  void _focusFirst(SearchHit hit) {
    // Après un défilement à la souris, la première ligne peut être démontée.
    if (_scroll.hasClients) _scroll.jumpTo(0);
    final node = _rows[_rowId(hit)]!;
    node.requestFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final row = node.context;
      if (mounted && row != null && node.hasFocus) {
        Scrollable.ensureVisible(
          row,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        );
      }
    });
  }

  Future<void> _open(SearchHit hit, int revision) async {
    // Deux activations peuvent précéder le prochain rendu du bouton désactivé.
    if (!_current || revision != _revision || _opening != null) return;
    var id = hit.animeId;
    AnimeCard? initial;
    if (id == null) {
      final tmdbId = hit.tmdbId;
      if (tmdbId == null) return;
      setState(() {
        _opening = hit;
        _failed = null;
      });
      try {
        final card = await ref.read(
          _importProvider((tmdbId, hit.mediaType)).future,
        );
        id = card.id;
        initial = card;
      } catch (_) {
        if (mounted && revision == _revision) {
          setState(() {
            _opening = null;
            _failed = hit;
          });
        }
        return;
      }
      // La route reste montée pendant son animation de fermeture. Et même si
      // la personne retape les mêmes termes, c'est une nouvelle recherche.
      if (!_current || revision != _revision) return;
    }
    if (!mounted) return;
    final router = GoRouter.of(context);
    final card =
        initial ??
        ref.read(browseIndexProvider).valueOrNull?[id] ??
        hit.toCard();
    Navigator.pop(context);
    router.push('/catalog/$id', extra: card);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final media = MediaQuery.of(context);
    final compact =
        media.size.width < media.textScaler.scale(600) ||
        media.viewInsets.bottom > 0;
    final index = ref.watch(browseIndexProvider);
    // Une requête déjà en cours ou récente est disponible sans temporisation.
    final remote = searchResultsProvider(_query);
    final quick = _catalogResultsProvider(_query);
    final ready = _query.length >= 2 && _debounce == null;
    final results = ready || ref.exists(remote) ? ref.watch(remote) : null;
    final catalog = ready || ref.exists(quick) ? ref.watch(quick) : null;
    final local = index.asData?.value ?? const <String, AnimeCard>{};
    final titles = ref.watch(titleIndexProvider);
    final page = catalog?.asData?.value;
    final cards = page?.cards ?? const <AnimeCard>[];
    final hits = _query.isEmpty
        ? const <SearchHit>[]
        : TitleSearch(_query).results(
            cards.isEmpty
                ? local
                : {for (final card in cards) card.id: card, ...local},
            results?.asData?.value ?? const [],
            _kind,
            catalogMatches: {for (final card in cards) card.id},
            searchGroups: {
              for (final card in cards)
                if (card.searchGroup case final group?) card.id: group,
            },
            index: titles,
          );
    // Quand le serveur complète le cache, le focus suit l’œuvre et non
    // sa position dans le classement. Ne garder que les lignes en cours.
    final visible = hits.map(_rowId).toSet();
    for (final id in _rows.keys.toSet().difference(visible)) {
      _rows.remove(id)!.dispose();
    }
    for (final id in visible) {
      _rows.putIfAbsent(id, FocusNode.new);
    }
    final header = _header(hits, compact);
    final body = _body(hits, results, catalog, index, _revision, compact);
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): _close},
      child: SafeArea(
        minimum: EdgeInsets.all(compact ? Space.xs : Space.lg),
        child: Padding(
          padding: media.viewInsets,
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680, maxHeight: 620),
              child: Material(
                type: MaterialType.transparency,
                child: ClaySurface(
                  depth: Depth.overlay,
                  color: p.surface,
                  borderRadius: Radii.rLg,
                  border: Border.all(color: p.hairline),
                  padding: EdgeInsets.all(compact ? Space.sm : Space.md),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      // Si le clavier ne laisse même plus une ligne, le champ
                      // défile avec les résultats plutôt que de les masquer.
                      final pin = constraints.maxHeight >= 160;
                      final content = CustomScrollView(
                        controller: _scroll,
                        shrinkWrap: true,
                        slivers: [
                          if (!pin) SliverToBoxAdapter(child: header),
                          SliverToBoxAdapter(child: _filters()),
                          body,
                        ],
                      );
                      if (!pin) return content;
                      return Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          header,
                          Flexible(child: content),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _filters() => Wrap(
    spacing: Space.xs,
    runSpacing: Space.xs,
    children: [
      for (final kind in SearchKind.values)
        Semantics(
          selected: kind == _kind,
          child: ClayChip(
            label: switch (kind) {
              SearchKind.all => 'Tout',
              SearchKind.series => 'Séries',
              SearchKind.movies => 'Films',
            },
            selected: kind == _kind,
            onTap: () => _filter(kind),
          ),
        ),
    ],
  );

  Widget _header(List<SearchHit> hits, bool compact) {
    final revision = _revision;
    final canOpen =
        hits.isNotEmpty &&
        _opening == null &&
        _controller.value.composing.isCollapsed;
    return Padding(
      key: _headerKey,
      padding: const EdgeInsets.only(bottom: Space.xs),
      child: Row(
        children: [
          Expanded(
            child: CallbackShortcuts(
              bindings: {
                if (canOpen) ...{
                  const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
                      _focusFirst(hits.first),
                  const SingleActivator(LogicalKeyboardKey.enter): () =>
                      _open(hits.first, revision),
                  const SingleActivator(LogicalKeyboardKey.numpadEnter): () =>
                      _open(hits.first, revision),
                },
              },
              child: ClayTextField(
                controller: _controller,
                focusNode: _field,
                autofocus: true,
                icon: Icons.search_rounded,
                hintText: compact
                    ? 'Rechercher'
                    : 'Rechercher un anime ou un film',
                onChanged: _onChanged,
                textInputAction: TextInputAction.search,
                onSubmitted: canOpen
                    ? (_) => _open(hits.first, revision)
                    : null,
              ),
            ),
          ),
          if (_controller.text.isNotEmpty) ...[
            const SizedBox(width: Space.xs),
            ClayIconButton(
              icon: Icons.backspace_outlined,
              size: 48,
              variant: ClayVariant.ghost,
              tooltip: 'Effacer la recherche',
              onPressed: () {
                _controller.clear();
                _onChanged('');
                _field.requestFocus();
              },
            ),
          ],
          const SizedBox(width: Space.xs),
          if (compact)
            ClayIconButton(
              icon: Icons.close_rounded,
              size: 48,
              tooltip: 'Fermer la recherche',
              onPressed: _close,
            )
          else
            ClayButton(
              label: 'Échap',
              tooltip: 'Fermer la recherche',
              onPressed: _close,
            ),
        ],
      ),
    );
  }

  Widget _body(
    List<SearchHit> hits,
    AsyncValue<List<SearchHit>>? results,
    AsyncValue<SearchPage>? catalog,
    AsyncValue<Map<String, AnimeCard>> cache,
    int revision,
    bool compact,
  ) {
    final query = _query;
    final style = Theme.of(context).textTheme.bodySmall
        ?.copyWith(color: context.palette.textMid);
    final loading =
        query.length >= 2 &&
        (results == null ||
            results.isLoading ||
            catalog == null ||
            catalog.isLoading);
    final page = catalog?.asData?.value;
    final hasCatalog = page?.cards.isNotEmpty ?? false;
    final serverFailed = results?.hasError == true && !loading;
    final cacheFailed = cache.hasError && !cache.isLoading;
    void retry() {
      _field.requestFocus();
      if (cacheFailed) ref.invalidate(browseIndexProvider);
      if (serverFailed) {
        ref.invalidate(searchResultsProvider(query));
        ref.invalidate(_catalogResultsProvider(query));
      }
    }

    if (hits.isEmpty && (query.length < 2 || loading || cache.isLoading)) {
      return SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.all(Space.sm),
          child: query.length >= 2
              ? const NyanimLoading('Recherche en cours…', inline: true)
              : Text(
                  query.isEmpty
                      ? 'Saisissez un titre.'
                      : 'Ajoutez un caractère pour rechercher en ligne.',
                  style: style,
                ),
        ),
      );
    }
    if (hits.isEmpty && (serverFailed || cacheFailed)) {
      return SliverToBoxAdapter(
        child: NyanimState(
          compact: true,
          icon: Icons.search_off_rounded,
          title: 'Recherche interrompue',
          message: 'Impossible de charger les résultats pour “$query”.',
          action: 'Réessayer',
          onAction: retry,
        ),
      );
    }
    if (hits.isEmpty) {
      final filtered = _kind != SearchKind.all;
      return SliverToBoxAdapter(
        child: NyanimState(
          compact: true,
          mascot: true,
          title: 'Aucun résultat pour “$query”',
          message: filtered
              ? 'Essayez sans filtre de format.'
              : 'Vérifiez l’orthographe ou essayez un titre plus court.',
          action: filtered ? 'Voir tous les formats' : 'Modifier la recherche',
          onAction: filtered
              ? () => _filter(SearchKind.all)
              : _field.requestFocus,
        ),
      );
    }
    return SliverList.builder(
      itemCount: hits.length + 1,
      findChildIndexCallback: (key) {
        final index = hits.indexWhere((h) => ValueKey(_rowId(h)) == key);
        return index == -1 ? null : index + 1;
      },
      itemBuilder: (context, index) {
        if (index == 0) {
          return Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: Space.sm,
              vertical: Space.xs,
            ),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: Space.sm,
              children: [
                Semantics(
                  liveRegion: true,
                  child: Text(
                    hits.length == 1
                        ? '1 résultat'
                        : '${hits.length} résultats',
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                ),
                if (serverFailed || cacheFailed) ...[
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      serverFailed
                          ? hasCatalog
                                ? 'Résultats du catalogue uniquement'
                                : 'Résultats locaux uniquement'
                          : 'Résultats du serveur uniquement',
                      style: style,
                    ),
                  ),
                  TextButton(onPressed: retry, child: const Text('Réessayer')),
                ] else if (loading)
                  const NyanimLoading('Recherche en cours…', inline: true)
                else if (!compact)
                  Text('↑ ↓  Parcourir     Entrée  Ouvrir', style: style),
              ],
            ),
          );
        }
        final hit = hits[index - 1];
        return CallbackShortcuts(
          key: ValueKey(_rowId(hit)),
          bindings: {
            const SingleActivator(LogicalKeyboardKey.arrowUp): index == 1
                ? _field.requestFocus
                : FocusScope.of(context).previousFocus,
            if (index < hits.length)
              const SingleActivator(
                LogicalKeyboardKey.arrowDown,
              ): FocusScope.of(context)
                  .nextFocus,
          },
          child: SearchResultTile(
            hit: hit,
            checking:
                page?.pending.contains(hit.animeId) == true &&
                cache.asData?.value.containsKey(hit.animeId) != true,
            focusNode: _rows[_rowId(hit)],
            opening: _sameImport(_opening, hit),
            failed: _sameImport(_failed, hit),
            onOpen: _opening == null ? () => _open(hit, revision) : null,
          ),
        );
      },
    );
  }

  bool _sameImport(SearchHit? pending, SearchHit hit) =>
      pending != null &&
      pending.tmdbId == hit.tmdbId &&
      pending.mediaType == hit.mediaType;
}

// Chaque saisie peut conserver les deux réponses pendant 30 secondes.
// Borner aussi leur nombre en cas de saisies successives très rapides.
final _recentSearches = Provider.autoDispose((ref) => <KeepAliveLink>{});

void _retainSearch(Ref ref) {
  ref.watch(searchRevisionProvider);
  final recent = ref.watch(_recentSearches);
  final link = ref.keepAlive();
  recent.add(link);
  if (recent.length > 32) {
    final oldest = recent.first;
    recent.remove(oldest);
    oldest.close();
  }
  final expiry = Timer(const Duration(seconds: 30), () {
    if (recent.remove(link)) link.close();
  });
  ref.onDispose(() {
    recent.remove(link);
    expiry.cancel();
  });
}

final _catalogResultsProvider = StreamProvider.autoDispose
    .family<SearchPage, String>((ref, q) {
      _retainSearch(ref);
      final repo = ref.watch(catalogRepositoryProvider);
      if (repo is LocalCatalog) return repo.watchSearchPage(q);
      return repo
          .search(q)
          .asStream()
          .map(
            (result) => result.when(
              ok: (cards) => (cards: cards, pending: <String>{}),
              err: (e) => throw e,
            ),
          );
    });

final searchResultsProvider = FutureProvider.autoDispose
    .family<List<SearchHit>, String>((ref, q) async {
      _retainSearch(ref);
      final result = await ref
          .watch(catalogRepositoryProvider)
          .searchEverywhere(q);
      return result.when(ok: (hits) => hits, err: (e) => throw e);
    });

// Mutualiser un import encore en vol, même si on ferme puis rouvre la palette.
// TMDB attribue les mêmes numéros aux films et aux séries.
final _importProvider = FutureProvider.autoDispose
    .family<AnimeCard, (int, String)>((ref, key) async {
      final link = ref.keepAlive();
      try {
        final result = await ref
            .read(catalogRepositoryProvider)
            .importAnime(key.$1, mediaType: key.$2);
        return result.when<AnimeCard>(
          ok: (card) => card,
          err: (failure) => throw failure,
        );
      } finally {
        link.close();
      }
    });
