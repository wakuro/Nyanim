part of 'catalog_screen.dart';

class _FilmDetails extends ConsumerWidget {
  const _FilmDetails(this.film, this.episode);
  final Anime film;
  final Episode? episode;

  String _duration(int minutes) {
    if (minutes < 60) return '$minutes min';
    final rest = minutes % 60;
    return '${minutes ~/ 60} h${rest == 0 ? '' : ' ${rest.toString().padLeft(2, '0')}'}';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context).textTheme;
    final ep = episode;
    final versions = ep == null
        ? const <String>[]
        : ref.watch(filmVersionsProvider((film, ep))).valueOrNull ??
              const <String>[];
    final minutes =
        film.episodeRunTime.firstOrNull ??
        (film.episodes.firstOrNull?.durationSeconds ?? 0) ~/ 60;
    final facts = <(IconData, String, String)>[
      if (minutes > 0) (Icons.schedule_rounded, 'Durée', _duration(minutes)),
      if (film.createdBy.isNotEmpty)
        (
          Icons.movie_creation_outlined,
          film.id.startsWith('anilist:') ? 'Réalisation' : 'Création',
          film.createdBy.join(', '),
        ),
      if (film.studios.isNotEmpty)
        (Icons.draw_outlined, 'Animation', film.studios.join(', ')),
      if (film.titleNative case final title? when title.trim().isNotEmpty)
        (Icons.translate_rounded, 'Titre original', title),
      if (versions.isNotEmpty)
        (Icons.subtitles_outlined, 'Versions disponibles', versions.join('\n')),
    ];
    if (facts.isEmpty && ep == null) return const SizedBox.shrink();
    final gutter = _gutter(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(gutter, Space.xl, gutter, Space.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('À propos du film', style: theme.headlineSmall),
          if (facts.isNotEmpty) ...[
            const SizedBox(height: Space.md),
            ClaySurface(
              relief: ClayRelief.flat,
              padding: const EdgeInsets.all(Space.lg),
              child: LayoutBuilder(
                builder: (context, box) {
                  final columns =
                      (box.maxWidth /
                              (190 *
                                  MediaQuery.textScalerOf(context).scale(14) /
                                  14))
                          .floor()
                          .clamp(1, facts.length);
                  final width =
                      (box.maxWidth - (columns - 1) * Space.md) / columns;
                  return Wrap(
                    spacing: Space.md,
                    runSpacing: Space.lg,
                    children: [
                      for (final (icon, label, value) in facts)
                        SizedBox(
                          width: width,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Icon(
                                    icon,
                                    size: 18,
                                    color: context.palette.accentSoft,
                                  ),
                                  const SizedBox(width: Space.xs),
                                  Flexible(
                                    child: Text(label, style: theme.bodySmall),
                                  ),
                                ],
                              ),
                              const SizedBox(height: Space.xs),
                              Text(value, style: theme.titleMedium),
                            ],
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
          ],
          if (ep != null) ...[
            const SizedBox(height: Space.md),
            ClayButton(
              label: 'Choisir la version',
              icon: Icons.tune_rounded,
              wrapLabel: true,
              onPressed: () =>
                  context.go('/player/${ep.id}?animeId=${film.id}&sources=1'),
            ),
          ],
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
            style: theme.titleMedium,
          ),
          const SizedBox(height: Space.sm),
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
                            SizedBox(
                              width: 46,
                              height: 68,
                              child: ClipRRect(
                                borderRadius: Radii.rSm,
                                child: SmartImage(url: card.coverImageUrl),
                              ),
                            ),
                            const SizedBox(width: Space.sm),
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
