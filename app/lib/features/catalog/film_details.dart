part of 'catalog_screen.dart';

List<String> _distinctLabels(Iterable<String?> values) {
  final seen = <String>{};
  return [
    for (final value in values)
      if (value?.trim() case final text?
          when text.isNotEmpty && seen.add(text.toLowerCase()))
        text,
  ];
}

class _FilmMeta extends StatelessWidget {
  const _FilmMeta(this.film, this.card);
  final Anime? film;
  final AnimeCard? card;

  String _duration(int minutes) {
    if (minutes < 60) return '$minutes min';
    final rest = minutes % 60;
    return '${minutes ~/ 60} h${rest == 0 ? '' : ' ${rest.toString().padLeft(2, '0')}'}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final primary = theme.colorScheme.primary;
    final year = film?.seasonYear ?? card?.seasonYear;
    final score = ratingLabel(film?.averageScore ?? card?.averageScore);
    final status = film?.status ?? card?.status;
    final minutes = [
      ...?film?.episodeRunTime,
      card?.durationMinutes ?? 0,
      (film?.episodes.firstOrNull?.durationSeconds ?? 0) ~/ 60,
    ].where((n) => n > 0).firstOrNull;
    final countries = _distinctLabels(film?.originCountry ?? const []);
    return Wrap(
      spacing: Space.md,
      runSpacing: Space.xs,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          'FILM',
          style: theme.textTheme.labelSmall?.copyWith(
            color: primary,
            letterSpacing: 1.8,
          ),
        ),
        if (year != null && year > 0)
          Text('$year', style: theme.textTheme.titleSmall),
        if (minutes != null)
          Text(_duration(minutes), style: theme.textTheme.titleSmall),
        if (countries.isNotEmpty)
          Text(countries.join(' / '), style: theme.textTheme.labelMedium),
        if (status == 'not_yet_released' || status == 'cancelled')
          Text(statusLabel(status!), style: theme.textTheme.labelMedium),
        if (score != null)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.star_rounded, size: 18, color: primary),
              const SizedBox(width: Space.xxs),
              Text(
                score,
                semanticsLabel: 'Note : $score sur 10',
                style: theme.textTheme.labelLarge?.copyWith(color: primary),
              ),
              if ((film?.voteCount ?? 0) > 0)
                Flexible(
                  child: Text(
                    ' (${film!.voteCount})',
                    style: theme.textTheme.bodySmall,
                  ),
                ),
            ],
          ),
      ],
    );
  }
}

class _FilmVersions extends ConsumerWidget {
  const _FilmVersions(this.film, this.episode);
  final Anime film;
  final Episode episode;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final versions = _distinctLabels(
      ref.watch(filmVersionsProvider((film, episode))).valueOrNull ?? const [],
    );
    if (versions.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: Space.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.subtitles_outlined,
            size: 18,
            color: theme.colorScheme.primary,
            semanticLabel: 'Versions disponibles',
          ),
          const SizedBox(width: Space.xs),
          Flexible(
            child: Wrap(
              spacing: Space.md,
              runSpacing: Space.xxs,
              children: [
                for (final version in versions)
                  Text(
                    version,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: context.palette.textMid,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _FilmCredits extends StatelessWidget {
  const _FilmCredits(this.film);
  final Anime film;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final creators = _distinctLabels(film.createdBy);
    final studios = _distinctLabels(film.studios);
    if (creators.isEmpty && studios.isEmpty) return const SizedBox.shrink();
    Widget credit(String label, List<String> names) => Wrap(
      spacing: Space.xs,
      runSpacing: Space.xxs,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(label, style: text.bodyMedium),
        Text(names.join(', '), style: text.titleSmall),
      ],
    );
    return Padding(
      padding: const EdgeInsets.only(top: Space.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (creators.isNotEmpty)
            credit(
              film.id.startsWith('anilist:') ? 'Réalisation' : 'Création',
              creators,
            ),
          if (creators.isNotEmpty && studios.isNotEmpty)
            const SizedBox(height: Space.xxs),
          if (studios.isNotEmpty) credit('Animation', studios),
        ],
      ),
    );
  }
}

class _RelatedTitles extends ConsumerWidget {
  const _RelatedTitles(this.links, {required this.film});
  final List<AnimeCard> links;
  final bool film;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final gutter = _gutter(context);
    final theme = Theme.of(context).textTheme;
    final cards = [
      for (final link in links)
        ref.watch(cachedCardProvider(link.id)).valueOrNull ?? link,
    ];
    return Padding(
      padding: EdgeInsets.fromLTRB(gutter, Space.lg, gutter, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            film ? 'Dans le même univers' : 'Autres saisons',
            style: film ? theme.headlineSmall : theme.titleMedium,
          ),
          SizedBox(height: film ? Space.md : Space.sm),
          Wrap(
            spacing: Space.md,
            runSpacing: Space.sm,
            children: [
              for (final card in cards)
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 340),
                  child: Material(
                    borderRadius: Radii.rMd,
                    color: context.palette.surfaceRaised,
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () =>
                          context.push('/catalog/${card.id}', extra: card),
                      child: Padding(
                        padding: const EdgeInsets.all(Space.xs),
                        child: Row(
                          children: [
                            if (!film ||
                                (card.coverImageUrl?.trim().isNotEmpty ??
                                    false)) ...[
                              SizedBox(
                                width: 46,
                                height: 68,
                                child: ClipRRect(
                                  borderRadius: Radii.rSm,
                                  child: SmartImage(url: card.coverImageUrl),
                                ),
                              ),
                              const SizedBox(width: Space.sm),
                            ] else
                              const SizedBox(width: Space.xs),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    card.displayTitle,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.labelLarge,
                                  ),
                                  Text(
                                    [
                                      if (card.seasonYear != null)
                                        '${card.seasonYear}',
                                      if (card.isMovie)
                                        'Film'
                                      else if (card.episodeCount != null)
                                        '${card.episodeCount} épisodes'
                                      else
                                        kindLabel(card.kind),
                                    ].join(' · '),
                                    style: theme.bodySmall,
                                  ),
                                ],
                              ),
                            ),
                            const Icon(Icons.chevron_right_rounded),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SimilarFilms extends ConsumerWidget {
  const _SimilarFilms(this.film, this.related);
  final Anime film;
  final List<AnimeCard> related;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final index = ref.watch(browseIndexProvider).asData?.value;
    final taste = ref.watch(heroTasteProvider);
    if (index == null || index.isEmpty || taste == null) {
      return const SizedBox.shrink();
    }
    // Un rejet reste valable si seule une autre édition a une source active.
    final exclusions = [...related];
    for (final id in taste.disliked.where((id) => !index.containsKey(id))) {
      final cached = ref.watch(cachedCardProvider(id));
      if (cached.isLoading) return const SizedBox.shrink();
      if (cached.valueOrNull case final card?) exclusions.add(card);
    }
    final cards = rankSimilarFilms(film, index.values, exclusions, taste);
    if (cards.isEmpty) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(top: Space.xl),
      child: HomeRail(
        title: 'Films similaires',
        itemCount: cards.length,
        itemWidth: RankedPoster.posterWidth,
        itemHeight:
            RankedPoster.posterHeight +
            MediaQuery.textScalerOf(context).scale(72),
        itemBuilder: (_, i) => _SimilarPoster(cards[i]),
      ),
    );
  }
}

class _SimilarPoster extends ConsumerWidget {
  const _SimilarPoster(this.card);
  final AnimeCard card;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = card.id;
    if (publicWork(id)) ref.watch(cardArtworkProvider(id));
    ref.watch(
      warmHomeProvider((id: id, episode: null, number: 1, priority: 7))
          .select((_) => null),
    );
    return AnimeContextMenu(
      card: card,
      child: PosterCard(
        key: ValueKey(id),
        card: card,
        subtitle: [
          if (card.seasonYear != null &&
              MediaQuery.textScalerOf(context).scale(12) <= 18)
            '${card.seasonYear}',
          'VOSTFR',
        ].join(' · '),
        onTap: () => context.push('/catalog/$id', extra: card),
      ),
    );
  }
}
