import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_theme.dart';
import '../../domain/entities/anime.dart';
import '../../domain/series.dart';
import '../../shared/widgets/app_shell.dart';
import '../../shared/widgets/clay/clay_chip.dart';
import '../../shared/widgets/clay/clay_progress.dart';
import '../../shared/widgets/clay/clay_tappable.dart';
import '../../shared/widgets/media/poster_card.dart';
import '../../shared/widgets/media/smart_image.dart';
import '../../shared/widgets/nyanim_state.dart';
import '../../shared/widgets/spatial/ambient_backdrop.dart';
import '../catalog/menus/anime_menu.dart';
import '../home/home_controller.dart';
import '../search/browse_index.dart';
import '../search/search_overlay.dart';
import 'phone_catalog.dart';

export '../search/browse_index.dart' show browseIndexProvider;

part 'browse_phone.dart';

/// Navigation par catégorie, servie par le **cache local**.
///
/// Le serveur n'expose aujourd'hui qu'une recherche plein texte
/// (`GET /api/anime?q=`) : il n'y a pas d'endpoint de parcours par genre ou
/// par type. Plutôt que d'afficher une page morte, on filtre ce que
/// l'application connaît déjà et on le dit franchement quand le résultat est
/// partiel. Le jour où le serveur exposera `GET /api/anime?kind=&genre=`,
/// seul [_cards] change.
class BrowseScreen extends ConsumerWidget {
  const BrowseScreen({super.key, this.filter, this.genre});

  final String? filter;
  final String? genre;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final refresh = ref.watch(homeRefreshProvider);
    final index = ref.watch(browseIndexProvider);
    final all = index.valueOrNull?.values.toList() ?? <AnimeCard>[];
    final phone = AppShell.isPhone(context);
    final cards = _cards(all, phone: phone);
    final genres = _genresOf(all, phone: phone);
    final narrow = MediaQuery.sizeOf(context).width < 700;
    final gutter = phone
        ? phoneGutter
        : narrow
        ? Space.md
        : Space.gutter;
    final text = Theme.of(context).textTheme;

    void select(String? filter, String? value) {
      final query = {
        if (filter != null) 'f': filter,
        if (value != null) 'g': value,
      };
      final location = Uri(
        path: '/browse',
        queryParameters: query.isEmpty ? null : query,
      ).toString();
      if (phone && context.canPop()) {
        context.replace(location);
      } else {
        context.go(location);
      }
    }

    final discover =
        phone && filter == null && genre == null && cards.any(_illustrated);
    final scroll = CustomScrollView(
      key: phone ? ValueKey((filter, genre)) : null,
      slivers: [
        if (phone)
          SliverToBoxAdapter(
            child: _BrowseHeader(
              filter: filter,
              genre: genre,
              genres: genres,
              select: select,
            ),
          )
        else
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                gutter,
                AppShell.topInset + Space.lg,
                gutter,
                Space.lg,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Semantics(
                    header: true,
                    child: Text(
                      _title,
                      style: narrow ? text.headlineSmall : text.displaySmall,
                    ),
                  ),
                  if (cards.isNotEmpty) ...[
                    const SizedBox(height: Space.xs),
                    Text(
                      '${cards.length} œuvre${cards.length > 1 ? 's' : ''} '
                      'dans votre catalogue local',
                      style: text.bodyMedium,
                    ),
                  ],
                  if (cards.isNotEmpty && genres.isNotEmpty) ...[
                    const SizedBox(height: Space.lg),
                    Wrap(
                      spacing: Space.xs,
                      runSpacing: Space.xs,
                      children: [
                        for (final g in <String?>[null, ...genres])
                          _GenreChip(
                            label: g ?? 'Tous les genres',
                            selected: g?.toLowerCase() == genre?.toLowerCase(),
                            onTap: () => select(filter, g),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        // Le réseau ne bloque jamais la consultation du catalogue local.
        if (discover)
          _Discovery(cards: cards, select: select)
        else if (cards.isNotEmpty)
          SliverPadding(
            padding: EdgeInsets.symmetric(horizontal: gutter),
            sliver: _BrowseGrid(cards: cards),
          )
        else if (all.isEmpty && (index.isLoading || refresh.isLoading))
          SliverToBoxAdapter(
            child: Semantics(
              liveRegion: true,
              child: Text(
                'Premier chargement du catalogue…',
                textAlign: TextAlign.center,
                style: text.bodyLarge,
              ),
            ),
          )
        else if (all.isEmpty && (index.hasError || refresh.hasError))
          SliverToBoxAdapter(
            child: NyanimState(
              title: 'Catalogue indisponible',
              message: index.hasError
                  ? 'Impossible de lire le catalogue sur cet appareil.'
                  : 'Impossible de charger le catalogue. Vérifiez votre connexion.',
              icon: Icons.cloud_off_rounded,
              action: 'Réessayer',
              onAction: () {
                if (index.hasError) ref.invalidate(browseIndexProvider);
                if (refresh.hasError) ref.invalidate(homeRefreshProvider);
              },
            ),
          )
        else if (genre != null)
          SliverToBoxAdapter(
            child: NyanimState(
              title: 'Aucune œuvre dans ce genre',
              message: phone && filter != null
                  ? 'Aucune œuvre du genre « $genre » ne correspond à ce filtre.'
                  : 'Le catalogue local ne contient pas encore d’œuvre du genre « $genre ».',
              icon: Icons.category_outlined,
              action: 'Tous les genres',
              onAction: () => select(filter, null),
            ),
          )
        else if (phone && all.isNotEmpty)
          SliverToBoxAdapter(
            child: NyanimState(
              title: 'Aucune œuvre dans ce format',
              message: 'Essayez un autre filtre dans votre catalogue.',
              icon: Icons.filter_alt_off_outlined,
              action: 'Tout afficher',
              onAction: () => select(null, null),
            ),
          )
        else
          SliverToBoxAdapter(
            child: NyanimState(
              title: 'Le catalogue local est vide',
              message:
                  'Recherchez une œuvre dans le catalogue complet du serveur.',
              icon: Icons.travel_explore_rounded,
              action: 'Ouvrir la recherche',
              onAction: () => showSearchOverlay(context),
            ),
          ),
        const SliverToBoxAdapter(child: SizedBox(height: Space.xxxl)),
      ],
    );
    return phone
        ? scroll
        : AmbientBackdrop(tone: context.palette.brand, child: scroll);
  }

  String get _title => switch (filter) {
    'genres' => 'Genres',
    _ => genre ?? 'Catalogue',
  };

  List<AnimeCard> _cards(List<AnimeCard> all, {required bool phone}) {
    var result = all;

    if (phone && (filter == 'movies' || filter == 'series')) {
      result = result.where((c) => c.isMovie == (filter == 'movies')).toList();
    }

    if (genre != null) {
      final key = (phone ? genreLabel(genre!) : genre!).toLowerCase();
      result = result
          .where(
            (c) => c.genres.any(
              (g) => (phone ? genreLabel(g) : g).toLowerCase() == key,
            ),
          )
          .toList();
    }

    result.sort((a, b) => (b.averageScore ?? 0).compareTo(a.averageScore ?? 0));
    return seriesCards(result);
  }

  /// Les genres réellement présents en cache. Une liste figée d'AniList
  /// afficherait des catégories systématiquement vides.
  List<String> _genresOf(List<AnimeCard> all, {required bool phone}) {
    if (phone) return {for (final c in all) ..._labels(c)}.toList()..sort();
    final set = <String>{for (final c in all) ...c.genres};
    final list = set.toList()..sort();
    return list;
  }
}

class _GenreChip extends StatelessWidget {
  const _GenreChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      selected: selected,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: kMinInteractiveDimension),
        child: ClayChip(label: label, selected: selected, onTap: onTap),
      ),
    );
  }
}

class _BrowseGrid extends ConsumerWidget {
  const _BrowseGrid({required this.cards});

  final List<AnimeCard> cards;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final progress = ref.watch(viewingProvider).valueOrNull;
    final scaler = MediaQuery.textScalerOf(context);
    final text = Theme.of(context).textTheme;
    double line(TextStyle style) =>
        (scaler.scale(style.fontSize!) * style.height!).ceilToDouble();
    final caption =
        Space.md + 2 * line(text.titleSmall!) + line(text.bodySmall!);
    return SliverLayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.crossAxisExtent;
        final columns = ((width + Space.lg) / (scaler.scale(190) + Space.lg))
            .ceil();
        final tileWidth = (width - (columns - 1) * Space.lg) / columns;
        return SliverGrid.builder(
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisSpacing: Space.lg,
            crossAxisSpacing: Space.lg,
            mainAxisExtent: tileWidth / MediaRatio.poster + caption,
          ),
          itemCount: cards.length,
          itemBuilder: (context, i) => AnimeContextMenu(
            card: cards[i],
            child: PosterCard(
              key: ValueKey(cards[i].id),
              card: cards[i],
              progress: progress?[cards[i].id]?.fraction(cards[i]),
              subtitle: progress?[cards[i].id]?.label(cards[i]),
              onTap: () =>
                  context.push('/catalog/${cards[i].id}', extra: cards[i]),
            ),
          ),
        );
      },
    );
  }
}
