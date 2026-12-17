part of 'simulcast_screen.dart';

class _PhonePlanning extends StatelessWidget {
  const _PhonePlanning({
    required this.byDay,
    required this.today,
    required this.active,
    required this.loading,
    required this.onSelect,
    required this.onRetry,
  });
  final Map<DateTime, List<SimulcastEntry>> byDay;
  final DateTime today;
  final DateTime active;
  final bool loading;
  final ValueChanged<DateTime> onSelect;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final days = byDay.keys.toList();
    final next = days
        .where((d) => d.isAfter(active) && byDay[d]!.isNotEmpty)
        .firstOrNull;
    // Les heures conventionnelles ne doivent pas passer devant les horaires observés.
    final entries = byDay[active]!
      ..sort((a, b) {
        if (a.timeIsEstimated != b.timeIsEstimated) {
          return a.timeIsEstimated ? -1 : 1;
        }
        return a.airsAt.compareTo(b.airsAt);
      });
    String title(DateTime d) => '${_dayLabel(d)} ${d.day}';
    String count(DateTime d) {
      final n = byDay[d]!.length;
      if (loading && n == 0) return '…';
      return '$n sortie${n > 1 ? 's' : ''}';
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: phoneGutter),
      child: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                PhoneCatalogHeading(
                  'Planning',
                  icon: Icons.calendar_month_outlined,
                  tooltip: 'Aujourd’hui',
                  onPressed: () => onSelect(today),
                ),
                if (onRetry != null)
                  TextButton.icon(
                    onPressed: onRetry,
                    icon: const Icon(Icons.cloud_off_rounded),
                    label: const Text('Réessayer'),
                  ),
                const SizedBox(height: 2),
                _WeekRail(
                  days: days,
                  today: today,
                  active: active,
                  compact: true,
                  counts: {
                    for (final d in days)
                      d: loading && byDay[d]!.isEmpty ? null : byDay[d]!.length,
                  },
                  onSelect: onSelect,
                ),
                Semantics(
                  liveRegion: true,
                  child: PhoneSectionHeading(title(active), count(active)),
                ),
              ],
            ),
          ),
          if (entries.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: Space.lg),
                child: _PlanningMessage.emptyDay(
                  loading: loading,
                  isToday: active == today,
                ),
              ),
            )
          else
            SliverList.builder(
              key: ValueKey(active),
              itemCount: entries.length,
              itemBuilder: (_, i) => Padding(
                padding: EdgeInsets.only(top: i == 0 ? 0 : Space.sm),
                child: _EpisodeRow(entry: entries[i], featured: i == 0),
              ),
            ),
          if (next != null)
            SliverToBoxAdapter(
              child: Builder(
                builder: (context) => PhoneSectionHeading(
                  title(next),
                  count(next),
                  onTap: () {
                    Scrollable.of(context).position.jumpTo(0);
                    onSelect(next);
                  },
                ),
              ),
            ),
          const SliverToBoxAdapter(child: SizedBox(height: Space.lg)),
        ],
      ),
    );
  }
}

class _PhoneEpisode extends StatelessWidget {
  const _PhoneEpisode({
    required this.entry,
    required this.anime,
    required this.featured,
  });
  final SimulcastEntry entry;
  final AnimeCard anime;
  final bool featured;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final text = Theme.of(context).textTheme;
    final time = _estimatedTime(entry);
    const unknown = 'Heure à confirmer';
    final meta = [
      if (entry.episodeNumber case final n? when n > 0) 'Épisode $n',
      'VOSTFR',
    ].join(' · ');
    void open() => context.push('/catalog/${anime.id}', extra: anime);
    if (featured) {
      return AnimeContextMenu(
        card: anime,
        child: PhoneCatalogBanner(
          card: anime,
          title: anime.displayTitle,
          subtitle: '${time == null ? unknown : '$time estimée'} · $meta',
          onTap: open,
        ),
      );
    }
    final hour = Text(
      time ?? unknown,
      style: text.labelLarge?.copyWith(
        color: p.galleryAccent,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
    final estimate = Text(
      'estimée',
      style: text.bodySmall?.copyWith(fontSize: 11, color: p.textMid),
    );
    final poster = ClipRRect(
      borderRadius: Radii.rSm,
      child: SizedBox(
        width: 54,
        height: 81,
        child: SmartImage(
          url: anime.coverImageUrl,
          tone: animeTone(p, anime.colorHex),
          largeurDecodage: simulcastPosterWidth,
        ),
      ),
    );
    return AnimeContextMenu(
      card: anime,
      child: ClayTappable(
        onTap: open,
        hoverLift: 0,
        builder: (_, _, _) => LayoutBuilder(
          builder: (context, box) {
            final inline =
                time != null &&
                box.maxWidth >= MediaQuery.textScalerOf(context).scale(270);
            return Row(
              children: [
                if (inline) ...[
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [hour, estimate],
                  ),
                  const SizedBox(width: Space.xs),
                ],
                poster,
                const SizedBox(width: Space.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (!inline)
                        Wrap(
                          spacing: Space.xxs,
                          children: [hour, if (time != null) estimate],
                        ),
                      Text(
                        anime.displayTitle,
                        style: text.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: Space.xxs),
                      Text(meta, style: text.bodyMedium),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
