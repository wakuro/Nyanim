import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/di/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/appearance_controller.dart';
import '../../data/sources/local_catalog.dart';
import '../../domain/entities/anime.dart';
import '../../domain/series.dart';
import '../../domain/entities/continue_watching.dart';
import '../../domain/repositories/catalog_repository.dart';
import '../../shared/widgets/app_shell.dart';
import '../../shared/widgets/nyanim_state.dart';
import '../../shared/widgets/media/poster_card.dart';
import '../../shared/widgets/spatial/ambient_backdrop.dart';
import 'home_controller.dart';
import 'widgets/continue_watching_rail.dart';
import '../catalog/menus/anime_menu.dart';
import '../catalog/menus/episode_menu.dart';
import '../catalog/catalog_controller.dart';
import '../search/browse_index.dart';
import 'widgets/hero_carousel.dart';
import 'widgets/home_rail.dart';
import 'widgets/ranked_poster.dart';

part 'category_screen.dart';

List<HomeSection> _ordered(List<HomeSection> sections) {
  final latest = sections.where((s) => s.key == 'latest_episodes').firstOrNull;
  if (latest == null) return sections;
  final rest = sections.where((s) => s.key != 'latest_episodes').toList();
  rest.insert(rest.indexWhere((s) => s.key == 'top_month') + 1, latest);
  return rest;
}

ContinueWatchingRail _episodeRail(
  BuildContext context,
  WidgetRef ref,
  List<ContinueWatchingItem> items, {
  required bool upNext,
  Widget? trailing,
}) => ContinueWatchingRail(
  items: items,
  upNext: upNext,
  trailing: trailing,
  onResume: (item) =>
      context.push('/player/${item.episodeId}?animeId=${item.animeId}'),
  onOpenAnime: (item) =>
      context.push('/catalog/${item.animeId}', extra: item.toCard()),
  onMarkWatched: (item) => ref.read(markEpisodeWatchedProvider)(item),
);

/// Page d'accueil.
///
/// Ordre de lecture délibéré : le carrousel géant capte, « Continuer à
/// regarder » sert l'usage réel (neuf ouvertures sur dix visent un épisode
/// déjà commencé), puis viennent les rails de découverte. Mettre la
/// découverte avant la reprise ferait scroller l'utilisateur à chaque
/// session pour retrouver ce qu'il regardait.
class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Rafraîchissement réseau en tâche de fond : jamais attendu par le rendu.
    final refresh = ref.watch(homeRefreshProvider);
    final cached = ref.watch(homeSectionsProvider);
    final watching = ref.watch(continueWatchingProvider);
    final ordered = _ordered(cached.valueOrNull ?? const []);
    final nextItems =
        ref.watch(nextEpisodesProvider).valueOrNull ??
        const <ContinueWatchingItem>[];
    final phone = AppShell.isPhone(context);
    final sections =
        ordered.isNotEmpty &&
            (phone ||
                (ref.watch(heroTasteProvider)?.loved.isNotEmpty ?? false) &&
                    !ordered.any((s) => s.key == 'for_you'))
        ? [
            ref.watch(forYouProvider),
            ...ordered.where((s) => s.key != 'for_you'),
          ]
        : ordered;
    final hero = phone
        ? ref.watch(visibleGalleryProvider)
        : ref.watch(heroItemsProvider);
    final continueItems = watching.valueOrNull ?? const [];
    final progress = ref.watch(viewingProvider).valueOrNull;
    for (final item in [...continueItems.take(20), ...nextItems.take(20)]) {
      ref.watch(
        warmHomeProvider((
          id: item.animeId,
          episode: item.episodeId,
          number: item.episodeNumber,
          priority: item.progressSeconds > 0 ? 3 : 4,
        )).select((_) => null),
      );
    }
    for (final section in sections.where((s) => s.key == 'latest_episodes')) {
      for (final card in section.items.take(20)) {
        if (section.episodeNumbers[card.id] case final n?) {
          ref.watch(
            warmHomeProvider((
              id: card.id,
              episode: null,
              number: n,
              priority: 5,
            )).select((_) => null),
          );
        }
      }
    }
    for (final card in {
      ...hero,
      ...sections
          .where((s) => s.key == 'top_month')
          .expand((s) => s.items)
          .take(10),
    }) {
      if (publicWork(card.id)) ref.watch(cardArtworkProvider(card.id));
      ref.watch(
        warmHomeProvider((
          id: card.id,
          episode: null,
          number: progress?[card.id]?.next ?? 1,
          priority: 6,
        )).select((_) => null),
      );
    }
    if (continueItems.isNotEmpty) {
      final next = continueItems.first;
      if (publicWork(next.animeId)) {
        ref.watch(cardArtworkProvider(next.animeId));
      }
    }

    void retry() {
      if (phone) ref.invalidate(galleryFailuresProvider);
      if (cached.hasError) ref.invalidate(homeSectionsProvider);
      if (watching.hasError) ref.invalidate(continueWatchingProvider);
      ref.invalidate(homeRefreshProvider);
    }

    if (!sections.any((s) => s.items.isNotEmpty) &&
        continueItems.isEmpty &&
        nextItems.isEmpty) {
      return _ColdStart(
        loading: refresh.isLoading || cached.isLoading || watching.isLoading,
        failed: refresh.hasError || cached.hasError || watching.hasError,
        retry: retry,
      );
    }

    // L’en-tête partage le dégradé de la Galerie. Réserver sa place hors
    // du défilement pour que les affiches ne passent pas sous ses commandes.
    return Container(
      color: phone ? Colors.transparent : context.palette.canvas,
      padding: EdgeInsets.only(top: phone ? AppShell.phoneBarHeight : 0),
      child: CustomScrollView(
        slivers: [
          if (hero.isNotEmpty)
            SliverToBoxAdapter(
              child: ValueListenableBuilder(
                valueListenable: ref.watch(appearanceControllerProvider),
                builder: (context, appearance, _) => HeroCarousel(
                  items: hero,
                  onSelected: phone
                      ? ref.read(visibleGalleryProvider.notifier).select
                      : null,
                  onPosterError: (url) => ref
                      .read(galleryFailuresProvider.notifier)
                      .update((failed) => {...failed, url}),
                  interval: appearance.autoRotate ? appearance.interval : null,
                  onOpen: (card) =>
                      context.push('/catalog/${card.id}', extra: card),
                  onPlay: (card) => _play(context, ref, card),
                ),
              ),
            )
          else if (!phone)
            const SliverToBoxAdapter(
              child: SizedBox(height: AppShell.topInset),
            ),

          if (refresh.hasError && !refresh.isLoading)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  Space.md,
                  Space.md,
                  Space.md,
                  0,
                ),
                child: Wrap(
                  alignment: WrapAlignment.center,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: Space.sm,
                  children: [
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        'Actualisation impossible. Dernier catalogue enregistré.',
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ),
                    TextButton.icon(
                      onPressed: retry,
                      icon: const Icon(Icons.refresh_rounded),
                      label: const Text('Réessayer'),
                    ),
                  ],
                ),
              ),
            ),

          for (final upNext in [false, true])
            if ((upNext ? nextItems : continueItems).isNotEmpty) ...[
              SliverToBoxAdapter(
                child: SizedBox(height: phone ? Space.sm : Space.xl),
              ),
              SliverToBoxAdapter(
                child: _episodeRail(
                  context,
                  ref,
                  upNext ? nextItems : continueItems,
                  upNext: upNext,
                  trailing: _SeeAll(
                    section: HomeSection(
                      key: upNext ? 'up_next' : 'resume',
                      title: upNext ? 'À suivre' : 'Continuer à regarder',
                    ),
                  ),
                ),
              ),
            ],

          for (final section in sections)
            if (section.items.isNotEmpty) ...[
              SliverToBoxAdapter(
                child: SizedBox(height: phone ? Space.sm : Space.xxl),
              ),
              SliverToBoxAdapter(child: _SectionRail(section: section)),
            ],

          const SliverToBoxAdapter(child: SizedBox(height: Space.xxxl)),
        ],
      ),
    );
  }

  /// La reprise locale connaît l'épisode ; sinon la fiche résout l'autoplay.
  void _play(BuildContext context, WidgetRef ref, AnimeCard card) {
    final resume = (ref.read(continueWatchingProvider).valueOrNull ?? const [])
        .where((i) => i.animeId == card.id)
        .firstOrNull;

    if (resume != null) {
      context.push('/player/${resume.episodeId}?animeId=${resume.animeId}');
    } else {
      context.push('/catalog/${card.id}?autoplay=1', extra: card);
    }
  }
}

class _SectionRail extends ConsumerWidget {
  const _SectionRail({required this.section});

  final HomeSection section;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Le top du mois se lit par rang, pas comme un rail de découverte : un
    // classement chiffré (façon Netflix) donne cette lecture d'un coup
    // d'œil, là où une simple rangée d'affiches identiques à toutes les
    // autres la faisait disparaître dans le reste de la page.
    final ranked = section.key == 'top_month';
    final phone = AppShell.isPhone(context);
    final width = phone && !ranked
        ? ((MediaQuery.sizeOf(context).width - 48) / 3).clamp(100.0, 148.0)
        : RankedPoster.posterWidth;
    final items = ranked
        ? section.items.take(RankedPoster.count).toList()
        : section.items.take(20).toList();

    return HomeRail(
      title: section.title,
      trailing: _SeeAll(section: section),
      subtitle: phone && section.key != 'latest_episodes'
          ? null
          : _subtitleFor(section.key),
      itemCount: items.length,
      itemWidth: ranked
          ? RankedPoster.itemWidthFor(context, RankedPoster.count)
          : width,
      itemWidthAt: ranked
          ? (i) => RankedPoster.itemWidthFor(context, i + 1)
          : null,
      itemHeight:
          width / MediaRatio.poster +
          MediaQuery.textScalerOf(context).scale(72),
      itemBuilder: (context, i) {
        final avecMenu = _HomePoster(section: section, initial: items[i]);
        return ranked ? RankedPoster(rank: i + 1, poster: avecMenu) : avecMenu;
      },
    );
  }

  static String? _subtitleFor(String key) => switch (key) {
    'for_you' => 'd\'après les œuvres que vous avez aimées',
    'top_month' => 'les tendances du moment',
    'current_season' => 'la saison en cours',
    'latest_episodes' => 'Tsundere-Raws · VOSTFR · 7 derniers jours',
    _ => null,
  };
}

class _ColdStart extends StatelessWidget {
  const _ColdStart({
    required this.loading,
    required this.failed,
    required this.retry,
  });

  final bool loading;
  final bool failed;
  final VoidCallback retry;

  @override
  Widget build(BuildContext context) {
    final phone = AppShell.isPhone(context);
    final content = CustomScrollView(
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            Space.md,
            phone ? Space.lg : AppShell.topInset,
            Space.md,
            Space.lg,
          ),
          sliver: SliverFillRemaining(
            hasScrollBody: false,
            child: loading
                ? Center(
                    child: Semantics(
                      header: true,
                      liveRegion: true,
                      child: Text(
                        'Premier chargement du catalogue…',
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.headlineSmall,
                      ),
                    ),
                  )
                : NyanimState(
                    title: failed
                        ? 'Catalogue indisponible'
                        : 'Le catalogue est vide',
                    message: failed
                        ? 'Impossible de charger le catalogue. Réessayez dans un instant.'
                        : 'Aucune œuvre à afficher pour le moment.',
                    mascot: !failed,
                    icon: Icons.cloud_off_rounded,
                    action: failed ? 'Réessayer' : 'Actualiser',
                    onAction: retry,
                  ),
          ),
        ),
      ],
    );
    if (!phone) return AmbientBackdrop(child: content);
    return Padding(
      padding: const EdgeInsets.only(top: AppShell.phoneBarHeight),
      child: content,
    );
  }
}
