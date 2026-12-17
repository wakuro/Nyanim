import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_theme.dart';
import '../../domain/entities/anime.dart';
import '../../domain/series.dart';
import '../../domain/entities/episode.dart';
import '../../domain/entities/user_anime_state.dart';
import '../../shared/widgets/app_shell.dart';
import '../../shared/widgets/clay/clay_button.dart';
import '../../shared/widgets/clay/clay_chip.dart';
import '../../shared/widgets/clay/clay_surface.dart';
import '../../shared/widgets/nyanim_state.dart';
import '../../shared/widgets/media/poster_card.dart';
import '../../shared/widgets/media/smart_image.dart';
import '../../shared/widgets/media/artwork_scope.dart';
import '../../shared/widgets/menu/context_menu.dart';
import '../../shared/widgets/spatial/spatial_stage.dart';
import '../home/home_controller.dart' show heroTasteProvider;
import '../home/widgets/home_rail.dart';
import '../home/widgets/ranked_poster.dart';
import '../search/browse_index.dart';
import 'catalog_controller.dart';
import 'menus/anime_menu.dart';
import 'menus/episode_menu.dart';
import 'similar_films.dart';
import 'widgets/episode_tile.dart';
import 'widgets/library_action.dart';

part 'film_details.dart';
part 'portrait_header.dart';
part 'episode_rail.dart';

/// La fiche d'une œuvre. **Un écran, pas deux.**
///
/// La fiche compacte ne transporte que le nombre de sources par épisode.
/// Le lecteur demande les variantes au moment du choix.
class CatalogScreen extends ConsumerStatefulWidget {
  const CatalogScreen({
    super.key,
    required this.animeId,
    this.initialCard,
    this.autoplay = false,
  });

  final String animeId;
  final AnimeCard? initialCard;
  final bool autoplay;

  @override
  ConsumerState<CatalogScreen> createState() => _CatalogScreenState();
}

/// Rythme et durée de la veille sur une fiche encore vide.
///
/// Une œuvre qui vient d'être importée n'a, à la seconde où sa fiche s'ouvre,
/// ni épisodes ni liens : le serveur les cherche pendant ce temps. Sans cette
/// veille, l'écran resterait vide jusqu'à ce qu'on pense à le rouvrir — et
/// l'import aurait l'air d'avoir échoué.
///
/// Bornée, et c'est le point : une œuvre peut n'avoir légitimement aucune
/// source. Interroger indéfiniment ferait tourner l'application pour rien.
const _hydrationPoll = Duration(seconds: 4);
const _hydrationAttempts = 15;

class _CatalogScreenState extends ConsumerState<CatalogScreen> {
  int? _season;
  int? _range;
  bool _detailedEpisodes = false;
  Timer? _hydrationTimer;
  Timer? _scrollTimer;
  int? _visibleEpisode;
  int? _pendingEpisode;
  int _hydrationChecks = 0;
  bool _playRequested = false;

  @override
  void dispose() {
    _hydrationTimer?.cancel();
    _scrollTimer?.cancel();
    super.dispose();
  }

  /// Relit la fiche tant qu'elle est vide, puis s'arrête d'elle-même.
  void _watchHydration(AsyncValue<Anime> result) {
    if (result.isLoading ||
        result.hasError ||
        result.valueOrNull?.episodes.isEmpty != true ||
        _hydrationChecks >= _hydrationAttempts) {
      _hydrationTimer?.cancel();
      _hydrationTimer = null;
      return;
    }
    if (_hydrationTimer != null) return;

    _hydrationTimer = Timer(_hydrationPoll, () {
      _hydrationTimer = null;
      if (!mounted) return;
      _hydrationChecks++;
      ref.invalidate(animeDetailProvider(widget.animeId));
    });
  }

  void _retry() {
    _hydrationChecks = 0;
    ref.invalidate(animeDetailProvider(widget.animeId));
  }

  // La grille et le rail signalent le premier épisode visible, pas celui
  // que Flutter vient de construire en avance dans le cache de défilement.
  void _trackEpisode(Episode episode) {
    final target = episode.frenchSummary == null ? episode.episodeNumber : null;
    if (target == _pendingEpisode) return;
    _scrollTimer?.cancel();
    _pendingEpisode = target;
    if (target == null || target == _visibleEpisode || target == 1) return;
    _scrollTimer = Timer(const Duration(milliseconds: 250), () {
      if (mounted) setState(() => _visibleEpisode = target);
    });
  }

  @override
  Widget build(BuildContext context) => EscapeBack(child: _body(context));

  Widget _body(BuildContext context) {
    final p = context.palette;
    final portrait =
        AppShell.isPhone(context) &&
        MediaQuery.orientationOf(context) == Orientation.portrait;
    final gutter = portrait ? _portraitGutter : _gutter(context);
    final result = ref.watch(animeDetailProvider(widget.animeId));
    final storedCard = ref
        .watch(cachedCardProvider(widget.animeId))
        .valueOrNull;
    final cached =
        storedCard ??
        (widget.initialCard?.id == widget.animeId ? widget.initialCard : null);
    final fresh = result.valueOrNull;
    final public = publicWork(widget.animeId);
    if (public && (storedCard != null || fresh != null)) {
      ref.watch(detailArtworkProvider(widget.animeId));
    }
    final state = ref.watch(animeStateProvider(widget.animeId)).valueOrNull;
    final local = ref.watch(animeEpisodeProgressProvider(widget.animeId));
    final progress = local.valueOrNull ?? const <String, UserEpisodeProgress>{};
    final selectedSeason = fresh == null
        ? null
        : _season ??
              defaultSeason(
                episodes: fresh.episodes,
                progress: progress,
                seasons: fresh.seasons,
              );
    final enriched = public && fresh != null
        ? ref
              .watch(
                episodeDetailsProvider((
                  anime: fresh,
                  season: selectedSeason,
                  episode: _visibleEpisode,
                )),
              )
              .valueOrNull
        : null;
    final detail =
        enriched ??
        (public && fresh != null
            ? ref.watch(recentDetailsProvider)[widget.animeId]
            : null) ??
        result.valueOrNull ??
        ref.watch(recentDetailsProvider)[widget.animeId] ??
        (cached != null
            ? ref.watch(storedDetailProvider(widget.animeId)).valueOrNull
            : null);

    // Ossature immédiate depuis le cache : la fiche ne repart jamais d'un
    // écran vide une fois qu'elle a été ouverte.
    // La fiche vient peut-être d'être importée : le serveur cherche encore
    // ses épisodes et ses liens pendant qu'on la regarde.
    _watchHydration(result);
    final failed = result.hasError && !result.isLoading;
    final retry = NyanimState(
      title: detail == null ? 'Fiche indisponible' : 'Fiche hors ligne',
      message: detail == null
          ? 'Impossible de charger les informations de ce titre.'
          : 'Dernière version enregistrée sur cet appareil.',
      icon: Icons.cloud_off_rounded,
      action: 'Réessayer',
      onAction: _retry,
      compact: true,
    );

    final title = detail?.canonicalTitle ?? cached?.displayTitle;
    if (title == null) {
      return ListView(
        padding: EdgeInsets.fromLTRB(
          gutter,
          portrait
              ? MediaQuery.paddingOf(context).top + Space.xs
              : AppShell.topInset,
          gutter,
          Space.xl,
        ),
        children: [
          const Align(alignment: Alignment.centerLeft, child: _Back()),
          const SizedBox(height: Space.xxxl),
          if (failed) retry else const _DetailSkeleton(),
        ],
      );
    }

    final banner = public
        ? cached?.bannerImageUrl ?? detail?.bannerImageUrl
        : detail?.bannerImageUrl ?? cached?.bannerImageUrl;
    final cover = public
        ? storedCard?.coverImageUrl ??
              detail?.coverImageUrl ??
              cached?.coverImageUrl
        : detail?.coverImageUrl ?? cached?.coverImageUrl;
    final tone = animeTone(p, detail?.colorHex ?? cached?.colorHex);

    final allEpisodes = detail?.episodes ?? const <Episode>[];
    final seasons = [...?detail?.seasons];
    if (portrait) {
      // Une fiche hors ligne peut avoir les épisodes sans l'index TMDB.
      final known = seasons.map((s) => s.seasonNumber).toSet();
      for (final episode in allEpisodes) {
        if (known.add(episode.seasonNumber)) {
          seasons.add(AnimeSeasonInfo(seasonNumber: episode.seasonNumber));
        }
      }
    }

    final activeSeason =
        selectedSeason ??
        _season ??
        defaultSeason(
          episodes: allEpisodes,
          progress: progress,
          seasons: seasons,
        );

    final seasonEpisodes =
        allEpisodes.where((e) => e.seasonNumber == activeSeason).toList()
          ..sort((a, b) => a.episodeNumber.compareTo(b.episodeNumber));

    final overallResume = _nextEpisode(allEpisodes, progress);
    final isMovie = isMovieKind(detail?.kind ?? cached?.kind ?? '');
    final related = fresh != null && public && !widget.autoplay
        ? ref.watch(relatedProvider(widget.animeId)).valueOrNull ??
              const <AnimeCard>[]
        : const <AnimeCard>[];
    final choices =
        isMovie || widget.autoplay || !widget.animeId.startsWith('anilist:')
        ? const <SeasonChoice>[]
        : seasonChoices(widget.animeId, title, related);
    final part = choices.isEmpty ? null : seriesAnchor(widget.animeId, related);
    final siblings = <String, AnimeCard>{
      if (part != null && !widget.autoplay)
        ...ref.watch(seriesCardsProvider(part.ids.first)),
      for (final card in related)
        if (choices.any((choice) => choice.id == card.id)) card.id: card,
    };
    final links = seriesCards(
      related.where((card) => !siblings.containsKey(card.id)),
    );
    final ranges = <AnimeSeasonInfo>[];
    if (!isMovie &&
        seasons.length <= 1 &&
        seasonEpisodes.length >= 50 &&
        widget.animeId.startsWith('anilist:')) {
      final count = seasonEpisodes.last.episodeNumber;
      final starts =
          ref
              .watch(seasonStartsProvider((widget.animeId, count)))
              .valueOrNull ??
          const <int, int>{};
      // Certaines séries sont réellement diffusées en continu. Donner des
      // repères numériques sans inventer des saisons pour ces fiches.
      final bounds = starts.isEmpty
          ? [for (var n = 1; n <= count; n += 50) n]
          : starts.values.toList();
      if (bounds.length > 1) {
        for (final (i, first) in bounds.indexed) {
          final last = i + 1 < bounds.length ? bounds[i + 1] - 1 : count;
          ranges.add(
            AnimeSeasonInfo(
              seasonNumber: first,
              title: starts.isEmpty
                  ? 'Épisodes $first à $last'
                  : 'Saison ${i + 1} · $first à $last',
            ),
          );
        }
      }
    }
    final target = _range ?? overallResume?.episodeNumber ?? 1;
    final first = ranges
        .where((r) => r.seasonNumber <= target)
        .lastOrNull
        ?.seasonNumber;
    final end = ranges
        .where((r) => r.seasonNumber > target)
        .firstOrNull
        ?.seasonNumber;
    final episodes = first == null
        ? seasonEpisodes
        : seasonEpisodes
              .where(
                (e) =>
                    e.episodeNumber >= first &&
                    (end == null || e.episodeNumber < end),
              )
              .toList();
    final resume = _range != null || (portrait && _season != null)
        ? _nextEpisode(episodes, progress)
        : overallResume;
    final prepare =
        detail != null &&
        !widget.autoplay &&
        ModalRoute.isCurrentOf(context) != false;
    if (prepare && resume != null) {
      ref.watch(warmEpisodeProvider((detail, resume, 0)).select((_) => null));
      if (!isMovie) {
        ref.watch(
          warmSeasonProvider((detail, activeSeason, first, end))
              .select((_) => null),
        );
      }
    }
    if (widget.autoplay &&
        !_playRequested &&
        resume != null &&
        // Tout ce qui est connu a déjà été vu : attendre l'épisode suivant
        // plutôt que de rejouer le dernier épisode en cache.
        (!result.isLoading || progress[resume.id]?.isCompleted != true) &&
        local.hasValue &&
        !local.hasError &&
        !failed) {
      _playRequested = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
        context.push('/player/${resume.id}?animeId=${widget.animeId}');
      });
    }
    final header = _Header(
      portrait: portrait,
      continuous: ranges.isNotEmpty,
      film: isMovie,
      prepare: prepare,
      animeId: widget.animeId,
      // Le francais d'abord, comme partout ailleurs ; le titre
      // secondaire garde le romaji, qui reste le nom sous lequel on
      // reconnait l'oeuvre et sous lequel circulent ses releases.
      title: cached?.titleFr ?? detail?.titleFr ?? detail?.titleRomaji ?? title,
      secondaryTitle: (cached?.titleFr ?? detail?.titleFr) == null
          ? (detail?.titleEnglish ?? detail?.canonicalTitle)
          : (detail?.titleRomaji ?? detail?.titleEnglish),
      bannerUrl: banner,
      coverUrl: cover,
      tone: tone,
      detail: detail,
      fallbackCard: cached,
      state: state,
      resume: resume,
      resumeProgress: resume == null
          ? null
          : progress[resume.id]?.progressSeconds,
    );
    final rail = portrait && !_detailedEpisodes;
    final track =
        widget.animeId.startsWith('anilist:') &&
        episodes.length > 24 &&
        fresh != null;
    Widget tile(int i) {
      final episode = episodes[i];
      return EpisodeContextMenu(
        episode: episode,
        animeId: widget.animeId,
        // « Marquer vu jusqu'ici » s'applique à la plage affichée.
        siblings: episodes,
        child: Consumer(
          builder: (context, ref, _) {
            final provider = warmEpisodeProvider((
              detail!,
              episode,
              episode.id == resume?.id ? 0 : 1,
            ));
            var sources = prepare ? ref.watch(provider) : null;
            if (sources?.isLoading == true) {
              final cachedCount = ref
                  .watch(cachedSourceCountProvider((detail.id, episode.id)))
                  .valueOrNull;
              if (cachedCount != null) sources = AsyncData(cachedCount);
            }
            final player = '/player/${episode.id}?animeId=${widget.animeId}';
            return EpisodeTile(
              inRail: rail,
              sources: sources,
              onRetry: () {
                ref.read(sourceQueueProvider).retry(episode.id);
                ref.invalidate(provider);
              },
              episode: episode,
              progress: progress[episode.id],
              tone: tone,
              onPlay: () => context.push(player),
              onChangeSource: () => context.push('$player&sources=1'),
            );
          },
        ),
      );
    }

    final seriesSelector = choices.length < 2
        ? null
        : _SeasonSelector(
            portrait: portrait,
            active: choices.indexWhere((choice) => choice.id == widget.animeId),
            seasons: [
              // L'identifiant de la saison suffit pour ouvrir sa fiche, même
              // si les affiches ou les sources n'ont pas encore répondu.
              for (final (index, choice) in choices.indexed)
                AnimeSeasonInfo(seasonNumber: index, title: choice.label),
            ],
            onSelected: (n) {
              final id = choices[n].id;
              if (id != widget.animeId) {
                context.replace('/catalog/$id', extra: siblings[id]);
              }
            },
          );
    final grouped =
        seriesSelector != null && ranges.isEmpty && seasons.length <= 1;
    final options = ranges.isNotEmpty ? ranges : seasons;
    final selector = _SeasonSelector(
      portrait: portrait,
      seasons: options.isEmpty
          ? [AnimeSeasonInfo(seasonNumber: activeSeason)]
          : options,
      active: first ?? activeSeason,
      onSelected: (n) {
        setState(() {
          _scrollTimer?.cancel();
          if (ranges.isNotEmpty) {
            _pendingEpisode = _visibleEpisode = _range = n;
          } else {
            _pendingEpisode = _visibleEpisode = null;
            _season = n;
          }
        });
      },
    );
    return CustomScrollView(
      // Préparer environ une rangée supplémentaire, avec la même clé de
      // décodage que les vignettes visibles, sans charger toute la série.
      scrollCacheExtent: const ScrollCacheExtent.pixels(480),
      slivers: [
        SliverToBoxAdapter(child: header),
        if (seriesSelector != null &&
            (!grouped || (allEpisodes.isEmpty && (failed || detail != null))))
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: gutter),
              child: Align(
                alignment: Alignment.centerLeft,
                child: seriesSelector,
              ),
            ),
          ),
        if (!portrait && links.isNotEmpty)
          SliverToBoxAdapter(child: _RelatedTitles(links, film: isMovie)),
        if (failed && allEpisodes.isEmpty)
          SliverToBoxAdapter(child: retry)
        else if (detail != null && allEpisodes.isEmpty)
          SliverToBoxAdapter(
            child: _hydrationChecks >= _hydrationAttempts && !result.isLoading
                ? NyanimState(
                    title: isMovie
                        ? 'Film indisponible'
                        : 'Aucun épisode disponible',
                    message: 'Vous pouvez garder ce titre dans votre liste et revenir plus tard.',
                    action: 'Actualiser',
                    onAction: _retry,
                    compact: true,
                  )
                : Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: gutter,
                      vertical: Space.lg,
                    ),
                    child: Text(
                      isMovie
                          ? 'Recherche du film…'
                          : 'Recherche des épisodes…',
                      textAlign: TextAlign.center,
                    ),
                  ),
          )
        else if (!isMovie) ...[
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                gutter,
                portrait ? Space.sm : Space.xl,
                gutter,
                portrait ? Space.xxs : Space.md,
              ),
              child: Wrap(
                alignment: portrait
                    ? WrapAlignment.spaceBetween
                    : WrapAlignment.start,
                spacing: Space.sm,
                runSpacing: Space.xs,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  // Le sélecteur de saison occupe la place du titre plutôt
                  // qu'une rangée à lui : « Saison 2 » dit déjà qu'on regarde
                  // des épisodes. Une œuvre à saison unique garde le mot.
                  if (grouped)
                    seriesSelector
                  else
                    (portrait && detail != null) ||
                            ranges.isNotEmpty ||
                            options.length > 1
                        ? selector
                        : Text(
                            'Épisodes',
                            style: Theme.of(context).textTheme.headlineSmall,
                          ),
                  if (episodes.isNotEmpty && portrait)
                    _EpisodeViewButton(
                      count: episodes.length,
                      rail: rail,
                      onPressed: () => setState(() => _detailedEpisodes = rail),
                    )
                  else if (episodes.isNotEmpty)
                    Text(
                      ranges.isEmpty
                          ? public
                                ? '${episodes.length} épisode${episodes.length > 1 ? 's' : ''}'
                                : '${episodes.length} disponible${episodes.length > 1 ? 's' : ''}'
                          : '${seasonEpisodes.length} épisodes au total',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                ],
              ),
            ),
          ),
          if (detail == null)
            const SliverToBoxAdapter(child: _EpisodesLoading())
          else if (episodes.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: gutter),
                child: Text(
                  'Aucun épisode disponible pour cette saison.',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
            )
          else if (rail)
            SliverToBoxAdapter(
              child: _EpisodeRail(
                key: ValueKey((
                  episodes.first.id,
                  resume?.id,
                  MediaQuery.sizeOf(context).width,
                  MediaQuery.textScalerOf(context),
                )),
                episodes: episodes,
                resume: resume,
                tile: tile,
                onVisible: track ? _trackEpisode : null,
              ),
            )
          else
            SliverPadding(
              padding: EdgeInsets.symmetric(horizontal: gutter),
              sliver: SliverLayoutBuilder(
                builder: (context, sliverConstraints) {
                  final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
                  final columns =
                      (sliverConstraints.crossAxisExtent / (244 * scale))
                          .floor()
                          .clamp(1, 4);
                  const gap = Space.md;
                  final tileWidth =
                      (sliverConstraints.crossAxisExtent -
                          gap * (columns - 1)) /
                      columns;
                  final extent =
                      EpisodeTile.extentFor(tileWidth) +
                      EpisodeTile.captionExtent *
                          (scale - 1).clamp(0, double.infinity);
                  if (track) {
                    final row =
                        (sliverConstraints.scrollOffset / (extent + gap))
                            .floor();
                    final first =
                        episodes[(row * columns).clamp(0, episodes.length - 1)];
                    _trackEpisode(first);
                  }
                  if (columns == 1) {
                    return SliverList.separated(
                      itemCount: episodes.length,
                      itemBuilder: (_, i) => tile(i),
                      separatorBuilder: (_, _) => const SizedBox(height: gap),
                    );
                  }
                  return SliverGrid.builder(
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: columns,
                      mainAxisSpacing: gap,
                      crossAxisSpacing: gap,
                      mainAxisExtent: extent,
                    ),
                    itemBuilder: (_, i) => tile(i),
                    itemCount: episodes.length,
                  );
                },
              ),
            ),
        ],
        if (failed && allEpisodes.isNotEmpty) SliverToBoxAdapter(child: retry),
        if (portrait) SliverToBoxAdapter(child: header.additionalInfo(context)),
        if (portrait && links.isNotEmpty)
          SliverToBoxAdapter(child: _RelatedTitles(links, film: isMovie)),
        if (isMovie && detail != null && !widget.autoplay)
          SliverToBoxAdapter(child: _SimilarFilms(detail, links)),
        SliverToBoxAdapter(
          child: SizedBox(
            height:
                Space.xxxl +
                (portrait ? MediaQuery.paddingOf(context).bottom : 0),
          ),
        ),
      ],
    );
  }

  /// Le prochain épisode à regarder : celui qui est commencé sans être fini,
  /// sinon le premier non terminé. C'est cette logique qui décide du libellé
  /// du bouton principal — « Reprendre S01 É05 » plutôt qu'un « Lire » qui
  /// ne dit pas où il emmène.
  static Episode? _nextEpisode(
    List<Episode> episodes,
    Map<String, UserEpisodeProgress> progress,
  ) {
    if (episodes.isEmpty) return null;
    final sorted = [...episodes]
      ..sort((a, b) {
        final s = a.seasonNumber.compareTo(b.seasonNumber);
        return s != 0 ? s : a.episodeNumber.compareTo(b.episodeNumber);
      });

    // Même arbitrage que [defaultSeason], qui portait seul cette règle : la
    // saison 0 — hors-série, OAV — ne l'emporte jamais à elle seule. Elle
    // ouvre l'ordre des numéros, si bien qu'un OAV jamais regardé faisait
    // proposer « Lire S00 É01 » à une œuvre dont on suit la saison 1.
    final saisons = sorted.map((e) => e.seasonNumber).toSet();
    final numerotees = saisons.where((n) => n > 0).toSet();
    final retenues = numerotees.isEmpty ? saisons : numerotees;

    for (final e in sorted) {
      final pr = progress[e.id];
      if (pr != null && !pr.isCompleted && pr.progressSeconds > 0) return e;
    }
    for (final e in sorted) {
      if (!retenues.contains(e.seasonNumber)) continue;
      if (progress[e.id]?.isCompleted != true) return e;
    }
    // Œuvre entièrement vue : on rouvre là où elle s'est arrêtée plutôt que
    // de la rembobiner — et surtout pas sur un hors-série.
    return sorted.lastWhere(
      (e) => retenues.contains(e.seasonNumber),
      orElse: () => sorted.first,
    );
  }
}

double _gutter(BuildContext context) =>
    switch (MediaQuery.sizeOf(context).width) {
      < 600 => Space.md,
      < 1000 => Space.xl,
      _ => Space.gutter,
    };

class _Back extends StatelessWidget {
  const _Back();
  @override
  Widget build(BuildContext context) => ClayIconButton(
    icon: Icons.arrow_back_rounded,
    tooltip: 'Retour',
    onPressed: () => pageBack(context),
  );
}

/// La saison qu'une fiche ouvre d'elle-même.
///
/// Elle ouvrait la première saison peuplée, quoi qu'on ait regardé. Sur une
/// œuvre dont on a vu trois saisons, cela veut dire retomber sur la saison 1
/// à chaque visite, et remonter à la main jusqu'à celle qu'on suit — sur une
/// œuvre à quatre saisons de vingt-quatre épisodes, ce n'est pas un détail.
///
/// L'ordre des règles, du plus précis au plus général :
///
/// 1. un épisode commencé et non terminé — c'est là qu'on s'est arrêté ;
/// 2. sinon le premier épisode jamais vu — c'est là qu'on reprend ;
/// 3. sinon la dernière saison, parce qu'une œuvre finie doit s'ouvrir là où
///    on l'a laissée, et non se rembobiner au début.
///
/// La saison 0 — hors-série, OAV — ne remporte jamais l'arbitrage à elle
/// seule : elle est la première dans l'ordre des numéros, et des OAV jamais
/// regardés auraient sinon relégué au second plan la saison qu'on suit.
@visibleForTesting
int defaultSeason({
  required List<Episode> episodes,
  required Map<String, UserEpisodeProgress> progress,
  required List<AnimeSeasonInfo> seasons,
}) {
  // Le décompte annoncé par une saison vient de TMDB et dépasse souvent ce
  // qui a été rapproché côté sources : une saison déclarée mais vide ouvrait
  // une fiche sans un seul épisode, sans rien pour comprendre pourquoi.
  final peuplees = episodes.map((e) => e.seasonNumber).toSet();
  if (peuplees.isEmpty) {
    return seasons.isEmpty ? 1 : seasons.first.seasonNumber;
  }

  final numerotees = peuplees.where((n) => n > 0).toList()..sort();
  // Une œuvre qui n'a que des hors-série : ils deviennent alors le sujet.
  final ordre = numerotees.isEmpty ? (peuplees.toList()..sort()) : numerotees;

  final classes = [...episodes]
    ..sort((a, b) {
      final s = a.seasonNumber.compareTo(b.seasonNumber);
      return s != 0 ? s : a.episodeNumber.compareTo(b.episodeNumber);
    });

  for (final e in classes) {
    final pr = progress[e.id];
    if (pr != null && !pr.isCompleted && pr.progressSeconds > 0) {
      return e.seasonNumber;
    }
  }
  for (final e in classes) {
    if (!ordre.contains(e.seasonNumber)) continue;
    if (progress[e.id]?.isCompleted != true) return e.seasonNumber;
  }
  return ordre.last;
}

/// Le sélecteur de saison.
///
/// Un menu déroulant plutôt qu'une rangée de puces : une œuvre à dix
/// saisons (ou dont l'une s'appelle « OAV » — un OAV n'est pas une œuvre à
/// part, c'est une saison comme une autre) transformerait une rangée de
/// puces en second bandeau de navigation. Les titres viennent du serveur
/// tels quels : « Saison 2 » n'est qu'un repli si l'ingestion n'a rien
/// nommé.
class _SeasonSelector extends StatelessWidget {
  const _SeasonSelector({
    required this.portrait,
    required this.seasons,
    required this.active,
    required this.onSelected,
  });

  final List<AnimeSeasonInfo> seasons;
  final bool portrait;
  final int active;
  final void Function(int seasonNumber) onSelected;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final current = seasons.firstWhere(
      (s) => s.seasonNumber == active,
      orElse: () => seasons.first,
    );
    final title = Text(
      current.displayTitle,
      style: Theme.of(context).textTheme.headlineSmall
          ?.copyWith(fontWeight: FontWeight.w700),
    );
    if (portrait && seasons.length == 1) {
      return Semantics(header: true, child: title);
    }

    return MenuAnchor(
      crossAxisUnconstrained: !portrait,
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(p.surfaceHigh),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        shape: const WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: Radii.rMd),
        ),
        padding: const WidgetStatePropertyAll(EdgeInsets.all(Space.xs)),
      ),
      menuChildren: [
        for (final s in seasons)
          MenuItemButton(
            onPressed: () => onSelected(s.seasonNumber),
            leadingIcon: Icon(
              s.seasonNumber == active
                  ? Icons.radio_button_checked_rounded
                  : Icons.radio_button_unchecked_rounded,
              size: 16,
              color: s.seasonNumber == active ? p.accentSoft : p.textLow,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    s.displayTitle,
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                ),
                if (s.episodeCount != null) ...[
                  const SizedBox(width: Space.xs),
                  Text(
                    '(${s.episodeCount})',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ],
            ),
          ),
      ],
      builder: (context, controller, _) => portrait
          ? TextButton(
              onPressed: () =>
                  controller.isOpen ? controller.close() : controller.open(),
              style: TextButton.styleFrom(
                padding: EdgeInsets.zero,
                foregroundColor: p.textHigh,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(child: title),
                  const Icon(Icons.expand_more_rounded, size: 22),
                ],
              ),
            )
          : ClayButton(
              label: current.displayTitle,
              wrapLabel: true,
              icon: Icons.expand_more_rounded,
              onPressed: () =>
                  controller.isOpen ? controller.close() : controller.open(),
            ),
    );
  }
}

class _Header extends ConsumerWidget {
  const _Header({
    required this.portrait,
    required this.continuous,
    required this.film,
    required this.prepare,
    required this.animeId,
    required this.title,
    required this.secondaryTitle,
    required this.bannerUrl,
    required this.coverUrl,
    required this.tone,
    required this.detail,
    required this.fallbackCard,
    required this.state,
    required this.resume,
    required this.resumeProgress,
  });

  final String animeId;
  final bool portrait;
  final String title;
  final String? secondaryTitle;
  final String? bannerUrl;
  final String? coverUrl;
  final Color tone;
  final bool continuous;
  final bool film;
  final bool prepare;
  final Anime? detail;
  final AnimeCard? fallbackCard;
  final UserAnimeState? state;
  final Episode? resume;
  final int? resumeProgress;

  List<String> get genres {
    final raw = detail?.genres ?? fallbackCard?.genres ?? const <String>[];
    return film ? _distinctLabels(raw) : raw;
  }

  List<String> get titles => _distinctLabels([
    title,
    secondaryTitle,
    if (film) detail?.titleNative ?? fallbackCard?.titleNative,
  ]);

  Widget _genreLinks(BuildContext context) => Wrap(
    spacing: Space.xs,
    runSpacing: Space.xs,
    children: [
      for (final genre in genres.take(6))
        ClayChip(
          label: portrait ? genreLabel(genre) : genre,
          onTap: () => context.push(
            Uri(path: '/browse', queryParameters: {'g': genre}).toString(),
          ),
        ),
    ],
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final logo = ArtworkScope.url(
      context,
      fallbackCard != null && publicWork(fallbackCard!.id)
          ? fallbackCard!.logoImageUrl
          : detail?.logoImageUrl ?? fallbackCard?.logoImageUrl,
    );
    final synopsis = publicWork(animeId)
        ? fallbackCard?.synopsis ?? detail?.synopsis
        : detail?.synopsis ?? fallbackCard?.synopsis;
    if (portrait) {
      return _PortraitHeader(header: this, logo: logo, synopsis: synopsis);
    }
    final p = context.palette;
    final theme = Theme.of(context);
    final size = MediaQuery.sizeOf(context);
    final gutter = _gutter(context);
    final compact =
        size.width < 760 ||
        size.width < 600 * MediaQuery.textScalerOf(context).scale(14) / 14;
    final hasCover = film
        ? (coverUrl?.trim().isNotEmpty ?? false)
        : coverUrl != null;
    final hasBanner = bannerUrl?.trim().isNotEmpty ?? false;
    final poster = _Poster(
      url: coverUrl,
      tone: tone,
      width: compact ? 124 : (size.width * .21).clamp(190, 300),
    );
    final art = fallbackCard == null
        ? poster
        : AnimeContextMenu(
            card: fallbackCard!,
            episodeId: resume?.id,
            child: poster,
          );
    final actions = _Actions(
      continuous: continuous,
      film: film,
      animeId: animeId,
      state: state,
      resume: resume,
      resumeProgress: resumeProgress,
    );
    final titles = this.titles;
    final heading = Semantics(
      header: true,
      child: Text(
        title,
        style: film && compact
            ? theme.textTheme.displaySmall
            : compact
            ? theme.textTheme.headlineMedium
            : theme.textTheme.displayMedium,
      ),
    );
    final tagline = detail?.tagline?.trim();
    final information = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (film) ...[
          _FilmMeta(detail, fallbackCard),
          const SizedBox(height: Space.sm),
        ],
        if (logo != null && logo.isNotEmpty)
          ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: 520,
              maxHeight: compact ? 92 : 140,
            ),
            child: Image.network(
              logo,
              semanticLabel: title,
              fit: BoxFit.contain,
              alignment: Alignment.centerLeft,
              filterQuality: FilterQuality.high,
              // Même clé de décodage que le logo du carrousel.
              cacheWidth: 1240,
              frameBuilder: (_, child, frame, sync) =>
                  frame == null && !sync ? heading : child,
              errorBuilder: (_, _, _) => heading,
            ),
          )
        else
          heading,
        if (film && titles.length > 1) ...[
          const SizedBox(height: Space.xs),
          Text(titles.skip(1).join('  ·  '), style: theme.textTheme.bodyLarge),
        ] else if (!film && secondaryTitle != null && secondaryTitle != title)
          Text(
            secondaryTitle!,
            style: theme.textTheme.bodyMedium?.copyWith(color: p.textMid),
          ),
        if (!film) ...[
          const SizedBox(height: Space.sm),
          _MetaRow(detail: detail, card: fallbackCard),
        ],
        const SizedBox(height: Space.lg),
        actions,
        if (film && prepare && resume != null && detail != null)
          _FilmVersions(detail!, resume!),
        if (tagline != null &&
            tagline.isNotEmpty &&
            (!film || tagline != synopsis?.trim())) ...[
          SizedBox(height: film ? Space.lg : Space.md),
          Text(
            '« $tagline »',
            style: theme.textTheme.titleMedium?.copyWith(
              color: film ? theme.colorScheme.primary : p.textMid,
              fontStyle: FontStyle.italic,
            ),
          ),
        ],
        if (synopsis != null && synopsis.trim().isNotEmpty) ...[
          const SizedBox(height: Space.md),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: _Synopsis(text: synopsis),
          ),
        ],
        if (genres.isNotEmpty) ...[
          const SizedBox(height: Space.md),
          _genreLinks(context),
        ],
        if (film && detail != null) _FilmCredits(detail!),
      ],
    );

    // Le contenu fixe la hauteur, même quand on déplie le résumé. Seul le décor
    // est borné : le texte long continue sur le fond uni de la page.
    return Stack(
      children: [
        // La pile prend la hauteur du texte. Un décor de hauteur fixe serait
        // coupé au milieu du fondu sur les fiches courtes, sous les genres.
        if (!film || hasCover || hasBanner)
          Positioned.fill(
            child: Align(
              alignment: Alignment.topCenter,
              child: SizedBox(
                height: compact ? 350 : 600,
                width: double.infinity,
                child: SpatialStage(
                  enabled: !compact,
                  // Le bandeau glisse au pointeur : sans découpe il se peint hors de
                  // son cadre, par-dessus le fond de l'application. Une pile ne
                  // rattrape pas ce débordement — elle ne surveille que ses enfants
                  // positionnés, pas ceux qu'une transformation déplace à la peinture.
                  child: ClipRect(
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        // Garder le bord de l'image sous la partie déjà opaque du
                        // voile, y compris entre deux pixels physiques au défilement.
                        Positioned.fill(
                          bottom: 2,
                          child: ClipRect(
                            child: ParallaxLayer(
                              depth: Depth.background,
                              invert: true,
                              // Une couche qui bouge a besoin de marge : à l'échelle
                              // exacte, le moindre décalage découvrirait le vide sur le
                              // bord opposé.
                              child: Transform.scale(
                                scale: 1.06,
                                child: SmartImage(
                                  url: hasBanner ? bannerUrl : coverUrl,
                                  backdrop: hasBanner,
                                  tone: tone,
                                  alignment: Alignment.topCenter,
                                ),
                              ),
                            ),
                          ),
                        ),
                        // Le voile atteint le fond opaque avant le bas du bandeau, et
                        // s'y tient. En montant jusqu'à la dernière ligne, il laissait
                        // l'image transparaître à 1 ou 2 % sur les derniers cent
                        // cinquante pixels : assez peu pour passer pour un défaut de
                        // rendu, assez pour qu'un bandeau clair fasse un halo là où la
                        // page commence.
                        IgnorePointer(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [
                                  p.canvas.withValues(
                                    alpha: film && hasBanner ? 0.20 : 0.80,
                                  ),
                                  p.canvas.withValues(
                                    alpha: film
                                        ? (compact ? 0.48 : 0.72)
                                        : compact
                                        ? 0.62
                                        : 0.52,
                                  ),
                                  p.canvas.withValues(alpha: 0.92),
                                  p.canvas,
                                  p.canvas,
                                ],
                                stops: film && hasBanner
                                    ? [
                                        0,
                                        compact && hasCover ? 0.48 : 0.24,
                                        0.72,
                                        0.95,
                                        1,
                                      ]
                                    : hasBanner
                                    ? const [0.0, 0.46, 0.82, 0.95, 1.0]
                                    : const [0.0, 0.28, 0.70, 0.86, 1.0],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        Padding(
          padding: EdgeInsets.fromLTRB(
            gutter,
            AppShell.topInset,
            gutter,
            Space.md,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (compact) ...[
                Stack(
                  children: [
                    if (hasCover) Center(child: art),
                    const _Back(),
                  ],
                ),
                const SizedBox(height: Space.md),
                information,
              ] else ...[
                const _Back(),
                const SizedBox(height: Space.lg),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (hasCover) ...[
                      art,
                      SizedBox(width: film ? Space.xxl : Space.xl),
                    ],
                    if (film)
                      Flexible(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 760),
                          child: information,
                        ),
                      )
                    else
                      Expanded(child: information),
                  ],
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _Poster extends StatelessWidget {
  const _Poster({required this.url, required this.tone, required this.width});

  final String? url;
  final double width;
  final Color tone;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;

    // L'affiche est le seul objet de la page à recevoir un vrai cadre en
    // pâte : c'est l'ancre visuelle de la fiche, et un seul relief marqué
    // suffit à établir la profondeur de tout l'écran.
    return ClaySurface(
      depth: Depth.floating,
      color: p.surfaceRaised,
      borderRadius: Radii.rLg,
      padding: const EdgeInsets.all(Space.xs + 2),
      glow: tone,
      glowStrength: 0.9,
      child: ClipRRect(
        borderRadius: Radii.rMd,
        child: SizedBox(
          width: width,
          height: width / MediaRatio.poster,
          child: SmartImage(url: url, tone: tone),
        ),
      ),
    );
  }
}

class _MetaRow extends StatelessWidget {
  const _MetaRow({required this.detail, required this.card});

  final Anime? detail;
  final AnimeCard? card;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final theme = Theme.of(context);

    final score = ratingLabel(detail?.averageScore ?? card?.averageScore);
    final year = detail?.seasonYear ?? card?.seasonYear;
    final kind = detail?.kind ?? card?.kind ?? 'tv';
    final status = detail?.status ?? card?.status ?? 'releasing';
    final studios = detail?.studios ?? const <String>[];

    return Wrap(
      spacing: Space.sm,
      runSpacing: Space.xs,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (score != null)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.star_rounded,
                size: 18,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(width: 4),
              Text(
                score,
                semanticsLabel: 'Note : $score sur 10',
                style: theme.textTheme.labelLarge?.copyWith(
                  color: theme.colorScheme.primary,
                ),
              ),
            ],
          ),
        ClayBadge(label: kindLabel(kind).toUpperCase()),
        ClayBadge(
          label: statusLabel(status).toUpperCase(),
          tone: status == 'releasing' ? p.swarmExcellent : null,
          emphasized: status == 'releasing',
        ),
        if (year != null) ClayBadge(label: '$year'),
        if (detail != null && detail!.episodes.isNotEmpty)
          ClayBadge(label: '${detail!.episodes.length} ÉPISODES'),
        if (detail?.numberOfEpisodes != null &&
            detail!.numberOfEpisodes != detail!.episodes.length)
          ClayBadge(label: '${detail!.numberOfEpisodes} ATTENDUS TMDB'),
        if (detail?.voteCount != null)
          ClayBadge(label: '${detail!.voteCount} VOTES'),
        if (detail?.numberOfSeasons != null && detail!.numberOfSeasons! > 1)
          ClayBadge(label: '${detail!.numberOfSeasons} SAISONS'),
        if (detail?.originCountry.isNotEmpty ?? false)
          ClayBadge(label: detail!.originCountry.join('/')),
        if (detail?.networks.isNotEmpty ?? false)
          ClayBadge(label: detail!.networks.first),
        if (studios.isNotEmpty)
          Text(studios.take(2).join(', '), style: theme.textTheme.bodySmall),
      ],
    );
  }
}

/// Synopsis repliable. Trois lignes par défaut : au-delà, le texte pousse
/// les boutons d'action hors du premier écran, et c'est eux qu'on vient
/// chercher.
class _Synopsis extends StatefulWidget {
  const _Synopsis({required this.text, this.portrait = false});

  final String text;
  final bool portrait;

  @override
  State<_Synopsis> createState() => _SynopsisState();
}

class _SynopsisState extends State<_Synopsis> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodyLarge?.copyWith(
      fontSize: widget.portrait ? 15 : null,
      height: widget.portrait ? 1.48 : null,
    );
    final lines = widget.portrait ? 2 : 3;
    return LayoutBuilder(
      builder: (context, constraints) {
        final measure = TextPainter(
          text: TextSpan(text: widget.text, style: style),
          maxLines: lines,
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout(maxWidth: constraints.maxWidth);
        final truncated = measure.didExceedMaxLines;
        measure.dispose();
        final content = Text(
          widget.text,
          maxLines: _expanded ? null : lines,
          overflow: _expanded ? null : TextOverflow.ellipsis,
          style: style,
        );
        void toggle() => setState(() => _expanded = !_expanded);
        if (widget.portrait &&
            truncated &&
            !_expanded &&
            MediaQuery.textScalerOf(context).scale(15) < 20) {
          return InkWell(
            onTap: toggle,
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                minHeight: kMinInteractiveDimension,
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(child: content),
                  const SizedBox(width: Space.xxs),
                  Text(
                    'Suite',
                    semanticsLabel: 'Lire la suite',
                    style: style?.copyWith(
                      color: context.palette.galleryAccent,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (MediaQuery.disableAnimationsOf(context))
              content
            else
              AnimatedSize(
                duration: Motion.base,
                curve: Motion.standard,
                alignment: Alignment.topLeft,
                child: content,
              ),
            if (truncated)
              TextButton(
                onPressed: toggle,
                child: Text(_expanded ? 'Réduire' : 'Lire la suite'),
              ),
          ],
        );
      },
    );
  }
}

class _Actions extends StatelessWidget {
  const _Actions({
    required this.continuous,
    required this.film,
    required this.animeId,
    required this.state,
    required this.resume,
    required this.resumeProgress,
  });

  final bool continuous;
  final bool film;
  final String animeId;
  final UserAnimeState? state;
  final Episode? resume;
  final int? resumeProgress;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final started = (resumeProgress ?? 0) > 0;
    final stackPlayback =
        film &&
        MediaQuery.sizeOf(context).width <
            (started ? 436 : 388) *
                MediaQuery.textScalerOf(context).scale(14) /
                14;

    final label = film
        ? (started ? 'Reprendre le film' : 'Lire le film')
        : resume == null
        ? 'Lire'
        : continuous
        ? '${started ? 'Reprendre' : 'Lire'} l’épisode ${resume!.episodeNumber}'
        : '${started ? 'Reprendre' : 'Lire'} '
              'S${resume!.seasonNumber.toString().padLeft(2, '0')}'
              ' É${resume!.episodeNumber.toString().padLeft(2, '0')}';

    return Wrap(
      spacing: Space.sm,
      runSpacing: Space.sm,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        ClayButton(
          label: label,
          expand: stackPlayback,
          wrapLabel: true,
          icon: Icons.play_arrow_rounded,
          variant: ClayVariant.primary,
          onPressed: resume == null
              ? null
              : () => context.push('/player/${resume!.id}?animeId=$animeId'),
        ),
        if (film && resume != null)
          ClayButton(
            label: 'Choisir la version',
            expand: stackPlayback,
            icon: Icons.tune_rounded,
            wrapLabel: true,
            onPressed: () => context.push(
              '/player/${resume!.id}?animeId=$animeId&sources=1',
            ),
          ),
        LibraryAction(animeId: animeId, state: state),
        if ((state?.totalWatchTimeSeconds ?? 0) > 0)
          Padding(
            padding: const EdgeInsets.only(left: Space.xs),
            child: Text(
              '${(state!.totalWatchTimeSeconds / 60).ceil()} min de visionnage',
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: p.textLow),
            ),
          ),
      ],
    );
  }
}

class _DetailSkeleton extends StatelessWidget {
  const _DetailSkeleton();

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: SizedBox(
        width: 26,
        height: 26,
        child: CircularProgressIndicator(strokeWidth: 2),
      ),
    );
  }
}

class _EpisodesLoading extends StatelessWidget {
  const _EpisodesLoading();

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Space.gutter),
      child: Column(
        children: [
          for (var i = 0; i < 3; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: Space.sm),
              child: ClaySurface(
                relief: ClayRelief.flat,
                depth: Depth.content,
                color: p.surface.withValues(alpha: 0.5),
                borderRadius: Radii.rMd,
                height: 104,
              ),
            ),
        ],
      ),
    );
  }
}
