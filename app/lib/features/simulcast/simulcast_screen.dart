import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_theme.dart';
import '../../domain/entities/anime.dart';
import '../../domain/entities/simulcast_entry.dart';
import '../../shared/widgets/app_shell.dart';
import '../../shared/widgets/clay/clay_button.dart';
import '../../shared/widgets/clay/clay_surface.dart';
import '../../shared/widgets/clay/clay_tappable.dart';
import '../../shared/widgets/media/poster_card.dart';
import '../../shared/widgets/media/smart_image.dart';
import '../../shared/widgets/nyanim_loading.dart';
import '../../shared/widgets/spatial/ambient_backdrop.dart';
import '../browse/phone_catalog.dart';
import '../catalog/menus/anime_menu.dart';
import '../catalog/catalog_controller.dart';
import 'simulcast_controller.dart';
import 'simulcast_posters.dart';

part 'simulcast_phone.dart';

/// Le jour affiché dans le panneau. Nul = aujourd'hui.
///
/// Hors de l'écran pour survivre à un aller-retour vers une fiche : revenir
/// du samedi qu'on consultait et retomber sur aujourd'hui est le genre de
/// perte qu'on remarque sans savoir la nommer.
final simulcastDayProvider = StateProvider<DateTime?>((ref) => null);

/// Deux jours en arrière, quatre en avant : l'épisode d'hier se rattrape,
/// celui de la semaine prochaine ne se planifie pas.
const _daysBefore = 2;
const _daysAfter = 4;

const _weekdays = [
  'Lundi',
  'Mardi',
  'Mercredi',
  'Jeudi',
  'Vendredi',
  'Samedi',
  'Dimanche',
];

const _months = [
  'janvier',
  'février',
  'mars',
  'avril',
  'mai',
  'juin',
  'juillet',
  'août',
  'septembre',
  'octobre',
  'novembre',
  'décembre',
];

String _dayLabel(DateTime d) => _weekdays[d.weekday - 1];
String _dateLabel(DateTime d) => '${d.day} ${_months[d.month - 1]}';
String _episodes(int count) =>
    count == 0 ? 'aucun épisode' : '$count épisode${count > 1 ? 's' : ''}';

String? _estimatedTime(SimulcastEntry entry) {
  if (!entry.timeIsEstimated) return null;
  final hh = entry.airsAt.hour.toString().padLeft(2, '0');
  final mm = entry.airsAt.minute.toString().padLeft(2, '0');
  return '$hh:$mm';
}

class SimulcastScreen extends ConsumerWidget {
  const SimulcastScreen({super.key});

  /// Clé de la carte d'un jour dans le rail. Les mesures s'en servent pour
  /// vérifier que la semaine entière est peinte sans défilement.
  static Key dayKey(DateTime day) =>
      ValueKey('simulcast-day-${day.year}-${day.month}-${day.day}');

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final async = ref.watch(simulcastScreenProvider);
    final phone = AppShell.isPhone(context);
    final entries = async.valueOrNull;
    void retry() => ref.read(simulcastProvider.notifier).refresh();
    if (entries == null) {
      return AmbientBackdrop(
        tone: p.brand,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            Space.md,
            phone ? 0 : AppShell.topInset,
            Space.md,
            Space.md,
          ),
          child: Center(
            child: SingleChildScrollView(
              child: async.isLoading
                  ? const NyanimLoading('Chargement du planning…')
                  : _PlanningMessage(
                      message: 'Impossible de charger le planning.',
                      icon: Icons.cloud_off_rounded,
                      onRetry: retry,
                    ),
            ),
          ),
        ),
      );
    }

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final days = [
      for (var offset = -_daysBefore; offset <= _daysAfter; offset++)
        // Deux minuits locaux ne sont pas toujours séparés de 24 heures.
        DateTime(today.year, today.month, today.day + offset),
    ];

    final byDay = <DateTime, List<SimulcastEntry>>{for (final d in days) d: []};
    for (final entry in entries) {
      byDay[entry.day]?.add(entry);
    }
    final total = byDay.values.fold<int>(0, (n, list) => n + list.length);

    final choisi = ref.watch(simulcastDayProvider);
    // Le jour retenu doit rester dans la fenêtre : gardé d'un jour à
    // l'autre, il finirait sinon par désigner une date sortie du planning.
    final actif = days.contains(choisi) ? choisi! : today;
    if (phone) {
      return _PhonePlanning(
        byDay: byDay,
        today: today,
        active: actif,
        loading: async.isLoading,
        onSelect: (day) => ref.read(simulcastDayProvider.notifier).state = day,
        onRetry: async.hasError ? retry : null,
      );
    }
    final duJour = byDay[actif]!..sort((a, b) => a.airsAt.compareTo(b.airsAt));

    return AmbientBackdrop(
      tone: p.brand,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
          final compact =
              constraints.maxWidth < 840 ||
              constraints.maxHeight < 740 ||
              scale > 1.1;
          final gutter = constraints.maxWidth < 680 ? Space.md : Space.gutter;
          final text = Theme.of(context).textTheme;
          final header = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                header: true,
                child: Text(
                  'Simulcast',
                  style: compact ? text.headlineSmall : text.displaySmall,
                ),
              ),
              const SizedBox(height: 2),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: Space.sm,
                children: [
                  Text(
                    '$total diffusion${total == 1 ? '' : 's'} sur la semaine',
                    style: text.bodyMedium,
                  ),
                  if (async.hasError)
                    TextButton.icon(
                      onPressed: retry,
                      icon: const Icon(Icons.cloud_off_rounded),
                      label: const Text('Réessayer'),
                    ),
                ],
              ),
              SizedBox(height: compact ? Space.md : Space.lg),
            ],
          );
          final week = _WeekRail(
            days: days,
            today: today,
            active: actif,
            compact: compact,
            counts: {
              for (final d in days)
                d: async.isLoading && byDay[d]!.isEmpty
                    ? null
                    : byDay[d]!.length,
            },
            onSelect: (d) => ref.read(simulcastDayProvider.notifier).state = d,
          );
          final panel = _DayPanel(
            day: actif,
            isToday: actif == today,
            entries: duJour,
            loading: async.isLoading,
            compact: compact,
          );
          return Padding(
            padding: EdgeInsets.fromLTRB(gutter, AppShell.topInset, gutter, 0),
            child: compact
                ? CustomScrollView(
                    slivers: [
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            vertical: Space.md,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [header, week],
                          ),
                        ),
                      ),
                      SliverPadding(
                        padding: const EdgeInsets.only(bottom: Space.md),
                        sliver: panel,
                      ),
                    ],
                  )
                // L'ordre géométrique placerait les premières diffusions
                // avant le jour sélectionné quand celui-ci est en bas du rail.
                : FocusTraversalGroup(
                    policy: WidgetOrderTraversalPolicy(),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: Space.lg),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          header,
                          Expanded(
                            child: Row(
                              children: [
                                SizedBox(
                                  width: constraints.maxWidth < 1200
                                      ? 196
                                      : 232,
                                  child: week,
                                ),
                                const SizedBox(width: Space.lg),
                                Expanded(child: panel),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
          );
        },
      ),
    );
  }
}

/// Un seul arrêt de tabulation pour la semaine, puis Tab rejoint la journée.
class _WeekRail extends StatefulWidget {
  const _WeekRail({
    required this.days,
    required this.today,
    required this.active,
    required this.compact,
    required this.counts,
    required this.onSelect,
  });

  final List<DateTime> days;
  final DateTime today;
  final DateTime active;
  final bool compact;
  final Map<DateTime, int?> counts;
  final ValueChanged<DateTime> onSelect;

  @override
  State<_WeekRail> createState() => _WeekRailState();
}

class _WeekRailState extends State<_WeekRail> {
  late final _nodes = [for (final _ in widget.days) FocusNode()];

  @override
  void dispose() {
    for (final node in _nodes) {
      node.dispose();
    }
    super.dispose();
  }

  void _select(int index) {
    if (index < 0 || index >= widget.days.length) return;
    final node = _nodes[index];
    node.requestFocus();
    if (widget.compact) {
      Scrollable.ensureVisible(
        node.context!,
        alignmentPolicy: index < widget.days.indexOf(widget.active)
            ? ScrollPositionAlignmentPolicy.keepVisibleAtStart
            : ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      );
    }
    widget.onSelect(widget.days[index]);
  }

  @override
  Widget build(BuildContext context) {
    final selected = widget.days.indexOf(widget.active);
    final cards = [
      for (final (index, day) in widget.days.indexed)
        ExcludeFocusTraversal(
          excluding: index != selected,
          child: _DayCard(
            key: SimulcastScreen.dayKey(day),
            day: day,
            isToday: day == widget.today,
            isActive: index == selected,
            compact: widget.compact,
            focusNode: _nodes[index],
            count: widget.counts[day],
            onTap: () => _select(index),
          ),
        ),
    ];
    return CallbackShortcuts(
      bindings: {
        for (final key in [
          LogicalKeyboardKey.arrowLeft,
          LogicalKeyboardKey.arrowUp,
        ])
          SingleActivator(key): () => _select(selected - 1),
        for (final key in [
          LogicalKeyboardKey.arrowRight,
          LogicalKeyboardKey.arrowDown,
        ])
          SingleActivator(key): () => _select(selected + 1),
        const SingleActivator(LogicalKeyboardKey.home): () => _select(0),
        const SingleActivator(LogicalKeyboardKey.end): () =>
            _select(cards.length - 1),
      },
      child: widget.compact
          ? LayoutBuilder(
              builder: (context, constraints) {
                const gap = Space.xxs;
                final minWidth = AppShell.isPhone(context)
                    ? MediaQuery.textScalerOf(context).scale(36)
                    : MediaQuery.textScalerOf(context).scale(26) + Space.sm;
                final columns =
                    (constraints.maxWidth + gap) / (minWidth + gap) >= 7
                    ? 7
                    : 4;
                final width =
                    (constraints.maxWidth - (columns - 1) * gap) / columns;
                return Wrap(
                  spacing: gap,
                  runSpacing: Space.xs,
                  alignment: WrapAlignment.center,
                  children: [
                    for (final card in cards)
                      SizedBox(width: width, child: card),
                  ],
                );
              },
            )
          : Column(
              spacing: Space.xs,
              children: [for (final card in cards) Expanded(child: card)],
            ),
    );
  }
}

class _DayCard extends StatelessWidget {
  const _DayCard({
    super.key,
    required this.day,
    required this.isToday,
    required this.isActive,
    required this.compact,
    required this.focusNode,
    required this.count,
    required this.onTap,
  });

  final DateTime day;
  final bool isToday;
  final bool isActive;
  final bool compact;
  final FocusNode focusNode;
  final int? count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    final teinte = isActive ? accent : p.textHigh;
    final summary = count == null ? 'chargement en cours' : _episodes(count!);
    final label =
        '${_dayLabel(day)} ${_dateLabel(day)}, ${isToday ? "aujourd’hui, " : ""}$summary';
    final duration = Motion.duration(context, Motion.fast);

    if (AppShell.isPhone(context)) {
      final ink = isActive ? theme.colorScheme.onPrimary : p.textHigh;
      return Semantics(
        selected: isActive,
        child: ClayTappable(
          onTap: onTap,
          focusNode: focusNode,
          semanticLabel: label,
          hoverLift: 0,
          builder: (_, hovered, _) => ExcludeSemantics(
            child: AnimatedContainer(
              duration: duration,
              curve: Motion.standard,
              alignment: Alignment.center,
              constraints: const BoxConstraints(minHeight: 64),
              padding: const EdgeInsets.symmetric(vertical: Space.xs),
              decoration: BoxDecoration(
                borderRadius: Radii.rPill,
                color: isActive
                    ? p.galleryAccent
                    : hovered
                    ? p.surfaceHigh
                    : null,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    _dayLabel(day).substring(0, 3),
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: ink,
                      fontSize: 12,
                      letterSpacing: 0,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: Space.xxs),
                  Text(
                    '${day.day}',
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: ink,
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Semantics(
      selected: isActive,
      child: ClayTappable(
        onTap: onTap,
        focusNode: focusNode,
        semanticLabel: label,
        hoverLift: 0,
        builder: (context, hovered, _) => ExcludeSemantics(
          child: AnimatedContainer(
            duration: duration,
            curve: Motion.standard,
            padding: const EdgeInsets.symmetric(vertical: Space.xxs),
            decoration: BoxDecoration(
              borderRadius: Radii.rMd,
              color: isActive
                  ? p.accent.withValues(alpha: 0.18)
                  : hovered
                  ? p.surfaceHigh
                  : p.surface.withValues(alpha: 0.45),
              border: Border.all(
                color: isActive ? accent : p.hairline,
                width: 1.5,
              ),
            ),
            child: compact
                ? Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _dayLabel(day).substring(0, 2),
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: teinte,
                          decoration: isToday ? TextDecoration.underline : null,
                        ),
                      ),
                      Text(
                        '${day.day}',
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: teinte,
                        ),
                      ),
                      _Count(value: count, active: isActive),
                    ],
                  )
                : LayoutBuilder(builder: _railContent),
          ),
        ),
      ),
    );
  }

  Widget _railContent(BuildContext context, BoxConstraints constraints) {
    final theme = Theme.of(context);
    final p = context.palette;
    final showToday =
        isToday &&
        constraints.maxHeight >= 60 * MediaQuery.textScalerOf(context).scale(1);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Space.sm),
      child: Row(
        children: [
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _dayLabel(day),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: isActive ? theme.colorScheme.primary : p.textHigh,
                    decoration: isToday && !showToday
                        ? TextDecoration.underline
                        : null,
                  ),
                ),
                Text(
                  _dateLabel(day),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(color: p.textMid),
                ),
                if (showToday) ...[
                  const SizedBox(height: 2),
                  Row(
                    spacing: 5,
                    children: [
                      Icon(Icons.circle, size: 6, color: p.swarmGood),
                      Flexible(
                        child: Text(
                          "AUJOURD'HUI",
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: p.isDark ? p.swarmGood : p.brandDeep,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          _Count(value: count, active: isActive),
        ],
      ),
    );
  }
}

class _Count extends StatelessWidget {
  const _Count({required this.value, required this.active});

  final int? value;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    // Un jour sans diffusion affiche un tiret, pas un zéro : « 0 » se lit
    // comme un décompte qui a échoué, « — » comme une absence assumée.
    return Container(
      constraints: const BoxConstraints(minWidth: 30, minHeight: 24),
      padding: const EdgeInsets.symmetric(
        horizontal: Space.xxs,
        vertical: Space.xxs,
      ),
      decoration: BoxDecoration(
        // Coin doux plutôt que gélule : à deux chiffres, un badge presque
        // carré se lit d'un bloc là où la capsule étire le regard.
        borderRadius: Radii.rSm,
        color: active ? p.accentSoft : p.surfaceHigh,
      ),
      child: Text(
        value == null
            ? '…'
            : value == 0
            ? '—'
            : '$value',
        textAlign: TextAlign.center,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
          color: active ? p.onAccent : p.textMid,
          fontWeight: FontWeight.w700,
          // Chiffres de largeur fixe : les décomptes s'alignent d'une carte
          // à l'autre au lieu de se décaler selon les chiffres affichés.
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

/// La journée retenue, en détail.
class _DayPanel extends StatelessWidget {
  const _DayPanel({
    required this.day,
    required this.isToday,
    required this.entries,
    required this.loading,
    required this.compact,
  });

  final DateTime day;
  final bool isToday;
  final List<SimulcastEntry> entries;
  final bool loading;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final theme = Theme.of(context);

    final empty = _PlanningMessage.emptyDay(loading: loading, isToday: isToday);
    final heading = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          liveRegion: true,
          child: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: Space.sm,
            runSpacing: Space.xxs,
            children: [
              Text(
                _dayLabel(day),
                style: compact
                    ? theme.textTheme.titleMedium
                    : theme.textTheme.headlineMedium,
              ),
              Text(
                _dateLabel(day),
                style:
                    (compact
                            ? theme.textTheme.titleSmall
                            : theme.textTheme.headlineSmall)
                        ?.copyWith(color: theme.colorScheme.primary),
              ),
              Text(
                loading && entries.isEmpty ? '…' : _episodes(entries.length),
                style: theme.textTheme.bodyMedium,
              ),
            ],
          ),
        ),
        const SizedBox(height: Space.md),
        Divider(height: 1, color: p.hairline),
      ],
    );
    final color = p.surface.withValues(alpha: 0.55);
    if (compact) {
      // La semaine et la journée partagent le même viewport. Le changement
      // de jour renouvelle seulement la liste, jamais le focus du sélecteur.
      return DecoratedSliver(
        decoration: BoxDecoration(color: color, borderRadius: Radii.rLg),
        sliver: SliverPadding(
          padding: const EdgeInsets.all(Space.sm),
          sliver: SliverMainAxisGroup(
            slivers: [
              SliverToBoxAdapter(child: heading),
              if (entries.isEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: Space.lg),
                    child: empty,
                  ),
                )
              else
                SliverList.builder(
                  key: ValueKey(day),
                  itemCount: entries.length,
                  itemBuilder: (_, i) => Padding(
                    padding: const EdgeInsets.only(top: Space.xs),
                    child: _EpisodeRow(entry: entries[i]),
                  ),
                ),
            ],
          ),
        ),
      );
    }
    return ClaySurface(
      depth: Depth.raised,
      color: color,
      borderRadius: Radii.rLg,
      padding: const EdgeInsets.all(Space.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          heading,
          Expanded(
            child: entries.isEmpty
                ? empty
                : ListView.separated(
                    key: ValueKey(day),
                    padding: const EdgeInsets.symmetric(vertical: Space.sm),
                    itemCount: entries.length,
                    separatorBuilder: (_, __) =>
                        const SizedBox(height: Space.xs),
                    itemBuilder: (context, i) => _EpisodeRow(entry: entries[i]),
                  ),
          ),
        ],
      ),
    );
  }
}

class _PlanningMessage extends StatelessWidget {
  static Widget emptyDay({required bool loading, required bool isToday}) =>
      loading
      ? const NyanimLoading('Chargement du planning…')
      : _PlanningMessage(
          message: isToday
              ? "Rien ne sort aujourd'hui."
              : 'Rien ne sort ce jour-là.',
          icon: Icons.nights_stay_outlined,
        );

  const _PlanningMessage({
    required this.message,
    required this.icon,
    this.onRetry,
  });

  final String message;
  final IconData icon;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 340),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 30, color: p.textMid),
            const SizedBox(height: Space.md),
            Semantics(
              liveRegion: true,
              child: Text(
                message,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ),
            if (onRetry != null) ...[
              const SizedBox(height: Space.lg),
              ClayButton(
                label: 'Réessayer',
                icon: Icons.refresh_rounded,
                variant: ClayVariant.primary,
                wrapLabel: true,
                onPressed: onRetry,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Sur une ligne large, le survol agrandit l'affiche et révèle le synopsis.
class _EpisodeRow extends ConsumerWidget {
  const _EpisodeRow({required this.entry, this.featured = false});

  final SimulcastEntry entry;
  final bool featured;

  static const double _poster = 74;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final theme = Theme.of(context);
    final reduced = Motion.reduced(context);
    final duration = reduced ? Duration.zero : Motion.base;
    final id = entry.anime.id;
    if (publicWork(id)) ref.watch(cardArtworkProvider(id));
    final anime = publicWork(id)
        ? ref.watch(cachedCardProvider(id)).valueOrNull ?? entry.anime
        : entry.anime;
    if (AppShell.isPhone(context)) {
      return _PhoneEpisode(entry: entry, anime: anime, featured: featured);
    }
    final tone = animeTone(p, anime.colorHex);

    return LayoutBuilder(
      builder: (context, constraints) {
        final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
        final compact = constraints.maxWidth < 460 * scale;
        final large = constraints.maxWidth >= 620 * scale;
        final time = _airTime(context, compact: compact);
        final episode = entry.episodeNumber == null
            ? null
            : _Pill(
                label: 'Ép. ${entry.episodeNumber}',
                tone: p.surfaceHigh,
                text: p.textHigh,
              );
        return AnimeContextMenu(
          card: anime,
          child: ClayTappable(
            onTap: () => context.push('/catalog/${anime.id}', extra: anime),
            hoverLift: 0,
            builder: (context, hovered, _) {
              final zoom = hovered && !reduced && !compact;
              final width = zoom ? simulcastPosterWidth : _poster;
              final poster = AnimatedContainer(
                duration: duration,
                curve: Motion.emphasized,
                width: width,
                height: width / MediaRatio.poster,
                decoration: BoxDecoration(
                  borderRadius: Radii.rSm,
                  boxShadow: [
                    BoxShadow(
                      color: p.clayShadow.withValues(
                        alpha: hovered ? 0.55 : 0.28,
                      ),
                      blurRadius: hovered ? 24 : 12,
                      spreadRadius: -4,
                      offset: const Offset(0, 5),
                    ),
                  ],
                ),
                clipBehavior: Clip.antiAlias,
                child: SmartImage(
                  url: anime.coverImageUrl,
                  tone: tone,
                  // Garder le même décodage pendant le zoom.
                  largeurDecodage: simulcastPosterWidth,
                ),
              );
              final title = Text(
                anime.displayTitle,
                maxLines: compact ? null : 2,
                overflow: compact
                    ? TextOverflow.visible
                    : TextOverflow.ellipsis,
                style: theme.textTheme.titleMedium?.copyWith(
                  color: hovered ? theme.colorScheme.primary : p.textHigh,
                ),
              );
              final subtitle = Text(
                _sousTitre(anime),
                maxLines: compact ? 2 : 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(color: p.textMid),
              );
              return AnimatedContainer(
                duration: duration,
                curve: Motion.emphasized,
                padding: const EdgeInsets.all(Space.xs),
                decoration: BoxDecoration(
                  borderRadius: Radii.rMd,
                  color: hovered
                      ? tone.withValues(alpha: 0.14)
                      : Colors.transparent,
                ),
                child: compact
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: Space.xs,
                        children: [
                          Row(
                            children: [
                              poster,
                              const SizedBox(width: Space.sm),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  spacing: Space.xs,
                                  children: [time, ?episode],
                                ),
                              ),
                            ],
                          ),
                          title,
                          subtitle,
                        ],
                      )
                    : Row(
                        children: [
                          SizedBox(width: 92 * scale, child: time),
                          const SizedBox(width: Space.sm),
                          poster,
                          const SizedBox(width: Space.md),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                title,
                                const SizedBox(height: 2),
                                subtitle,
                                if (!large && episode != null) episode,
                                if (!reduced &&
                                    (anime.synopsis?.isNotEmpty ?? false))
                                  _synopsis(context, hovered, anime.synopsis!),
                              ],
                            ),
                          ),
                          // Les pastilles cèdent la place avant le titre : sur une
                          // fenêtre étroite, savoir *quoi* passe avant savoir dans
                          // quel format.
                          if (large) ...[
                            const SizedBox(width: Space.md),
                            ?episode,
                            const SizedBox(width: Space.xs),
                            _Pill(
                              label: kindLabel(anime.kind).toUpperCase(),
                              tone: kindTone(
                                p,
                                anime.kind,
                              ).withValues(alpha: 0.22),
                              text: p.isDark
                                  ? kindTone(p, anime.kind)
                                  : p.textHigh,
                            ),
                          ],
                        ],
                      ),
              );
            },
          ),
        );
      },
    );
  }

  Widget _airTime(BuildContext context, {required bool compact}) {
    final theme = Theme.of(context);
    final color = context.palette.textMid;
    final time = _estimatedTime(entry);
    if (time == null) {
      return Text(
        'Heure à confirmer',
        style: theme.textTheme.bodySmall?.copyWith(color: color),
      );
    }
    final style = compact
        ? theme.textTheme.titleMedium
        : theme.textTheme.headlineSmall;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          time,
          style: style?.copyWith(
            color: theme.colorScheme.primary,
            fontWeight: FontWeight.w800,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        Text(
          'estimée',
          style: theme.textTheme.labelSmall?.copyWith(color: color),
        ),
      ],
    );
  }

  Widget _synopsis(BuildContext context, bool hovered, String synopsis) =>
      AnimatedSize(
        duration: Motion.base,
        curve: Motion.emphasized,
        alignment: Alignment.topLeft,
        child: hovered
            ? Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  synopsis,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(color: context.palette.textMid),
                ),
              )
            : const SizedBox(width: double.infinity),
      );

  static String _sousTitre(AnimeCard anime) {
    final bits = <String>[
      if (anime.seasonYear != null) '${anime.seasonYear}',
      ...anime.genres.take(2),
    ];
    return bits.isEmpty ? kindLabel(anime.kind) : bits.join(' · ');
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.label, required this.tone, required this.text});

  final String label;
  final Color tone;
  final Color text;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: Space.sm, vertical: 5),
    decoration: BoxDecoration(borderRadius: Radii.rPill, color: tone),
    child: Text(
      label,
      style: Theme.of(context).textTheme.labelMedium?.copyWith(color: text),
    ),
  );
}
