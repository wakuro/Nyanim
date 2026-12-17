import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../domain/entities/continue_watching.dart';
import '../../../shared/widgets/app_shell.dart';
import '../../../shared/widgets/clay/clay_button.dart';
import '../../../shared/widgets/clay/clay_chip.dart';
import '../../../shared/widgets/clay/clay_progress.dart';
import '../../../shared/widgets/clay/clay_tappable.dart';
import '../../catalog/menus/episode_menu.dart';
import 'home_rail.dart';
import '../home_controller.dart';
import '../../../shared/widgets/media/poster_card.dart';
import '../../../shared/widgets/media/smart_image.dart';

/// « Continuer à regarder » — la rangée la plus consultée de l'application.
///
/// Format 16:9 et non 2:3, contrairement au reste des rails : ce qu'on
/// reprend n'est pas une œuvre mais **un épisode à une seconde précise**, et
/// la vignette d'épisode est le seul visuel qui porte cette information.
class ContinueWatchingRail extends StatelessWidget {
  const ContinueWatchingRail({
    super.key,
    required this.items,
    required this.onResume,
    required this.onOpenAnime,
    this.onMarkWatched,
    this.upNext = false,
    this.trailing,
  });

  final List<ContinueWatchingItem> items;
  final void Function(ContinueWatchingItem item) onResume;
  final void Function(ContinueWatchingItem item) onOpenAnime;
  final void Function(ContinueWatchingItem item)? onMarkWatched;
  final bool upNext;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();

    final phone = AppShell.isPhone(context);
    final width =
        (MediaQuery.sizeOf(context).width - (phone ? 64 : 2 * Space.md)).clamp(
          1.0,
          336.0,
        );
    return HomeRail(
      title: upNext ? 'À suivre' : 'Continuer à regarder',
      subtitle: phone
          ? null
          : upNext
          ? 'Nouveaux épisodes de vos séries'
          : 'repris à la seconde près, sur tous vos appareils',
      trailing: trailing,
      itemCount: items.length.clamp(0, 20),
      itemWidth: width,
      itemHeight:
          width / MediaRatio.thumbnail +
          Space.md +
          MediaQuery.textScalerOf(context).scale(52),
      itemBuilder: (context, i) => tile(items[i]),
    );
  }

  Widget tile(ContinueWatchingItem item) => ContinueWatchingContextMenu(
    // La tuile montre un épisode : son menu corrige l'épisode, et garde
    // l'œuvre à portée dans un sous-menu nommé.
    item: item,
    onMarkWatched: onMarkWatched == null ? null : () => onMarkWatched!(item),
    child: ContinueCard(
      key: ValueKey(item.episodeId),
      item: item,
      upNext: upNext,
      onResume: () => onResume(item),
      onOpenAnime: () => onOpenAnime(item),
      onMarkWatched: onMarkWatched == null ? null : () => onMarkWatched!(item),
    ),
  );
}

String releaseDate(DateTime date) {
  final local = date.toLocal();
  String pad(int n) => n.toString().padLeft(2, '0');
  final now = DateTime.now();
  final day = DateUtils.isSameDay(now, local)
      ? 'Aujourd’hui'
      : DateUtils.isSameDay(DateTime(now.year, now.month, now.day - 1), local)
      ? 'Hier'
      : '${pad(local.day)}/${pad(local.month)}';
  return '$day · ${pad(local.hour)}:${pad(local.minute)}';
}

class ContinueCard extends ConsumerStatefulWidget {
  const ContinueCard({
    super.key,
    required this.item,
    required this.onResume,
    required this.onOpenAnime,
    this.onMarkWatched,
    this.upNext = false,
  });

  final ContinueWatchingItem item;
  final VoidCallback onResume;
  final VoidCallback onOpenAnime;
  final VoidCallback? onMarkWatched;
  final bool upNext;

  @override
  ConsumerState<ContinueCard> createState() => _ContinueCardState();
}

class _ContinueCardState extends ConsumerState<ContinueCard> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final ContinueCard(
      :item,
      :upNext,
      :onResume,
      :onOpenAnime,
      :onMarkWatched,
    ) = widget;
    final active = _hovered || _focused;
    if (upNext &&
        item.thumbnailUrl == null &&
        item.animeId.startsWith('anilist:')) {
      ref.watch(nextArtworkProvider((item.animeId, item.episodeId)));
    }
    final p = context.palette;
    final theme = Theme.of(context);
    final tone = animeTone(p, item.colorHex);
    final remaining = item.remainingSeconds;
    final numbers = item.animeId.startsWith('anilist:')
        ? ref.watch(broadcastNumberingProvider(item.episodeId)).valueOrNull
        : null;
    final label = numbers == null
        ? item.label
        : ContinueWatchingItem.formatLabel(numbers.season, numbers.episode);
    final position = formatDuration(Duration(seconds: item.progressSeconds));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        MouseRegion(
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: Focus(
            canRequestFocus: false,
            onFocusChange: (v) => setState(
              () => _focused =
                  v &&
                  FocusManager.instance.highlightMode ==
                      FocusHighlightMode.traditional,
            ),
            child: Stack(
              children: [
                ClayTappable(
                  onTap: onResume,
                  hoverLift: 0,
                  semanticLabel: upNext
                      ? 'Lire ${item.animeTitle}, $label, nouvel épisode'
                      : 'Reprendre ${item.animeTitle}, $label, à $position',
                  builder: (context, hovered, pressed) => ExcludeSemantics(
                    child: ClipRRect(
                      borderRadius: Radii.rMd,
                      child: AspectRatio(
                        aspectRatio: MediaRatio.thumbnail,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            SmartImage(url: item.wideImageUrl, tone: tone),
                            DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [
                                    if (!active) Colors.transparent,
                                    p.voidBg.withValues(
                                      alpha: active ? .42 : 0,
                                    ),
                                    p.voidBg.withValues(
                                      alpha: active ? .88 : .66,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            if (upNext || active)
                              Positioned(
                                top: Space.xs,
                                left: Space.xs,
                                child: ClayBadge(
                                  label: label,
                                  tone: p.accentGlow,
                                  emphasized: true,
                                ),
                              ),
                            if (active)
                              Center(
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: p.surfaceHigh,
                                  ),
                                  child: Padding(
                                    padding: const EdgeInsets.all(Space.xs),
                                    child: Icon(
                                      Icons.play_arrow_rounded,
                                      color: p.textHigh,
                                    ),
                                  ),
                                ),
                              ),
                            Positioned(
                              left: Space.sm,
                              right: Space.sm,
                              bottom: Space.sm,
                              child: upNext
                                  ? Row(
                                      children: [
                                        Flexible(
                                          child: FittedBox(
                                            fit: BoxFit.scaleDown,
                                            child: ClayBadge(
                                              label: 'NOUVEAU',
                                              tone: p.accentGlow,
                                              emphasized: true,
                                            ),
                                          ),
                                        ),
                                        if (item.airedAt case final date?) ...[
                                          const SizedBox(width: Space.xs),
                                          Expanded(
                                            flex: 2,
                                            child: Text(
                                              releaseDate(date),
                                              textAlign: TextAlign.end,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: theme.textTheme.labelSmall
                                                  ?.copyWith(
                                                    color: Colors.white,
                                                  ),
                                            ),
                                          ),
                                        ],
                                      ],
                                    )
                                  : Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Wrap(
                                          alignment: WrapAlignment.spaceBetween,
                                          spacing: Space.xs,
                                          children: [
                                            Text(
                                              position,
                                              style: theme.textTheme.labelSmall
                                                  ?.copyWith(
                                                    color: Colors.white,
                                                  ),
                                            ),
                                            if (remaining != null)
                                              Text(
                                                'il reste ${Duration(seconds: remaining).inMinutes} min',
                                                style: theme
                                                    .textTheme
                                                    .labelSmall
                                                    ?.copyWith(
                                                      color: Colors.white,
                                                    ),
                                              ),
                                          ],
                                        ),
                                        const SizedBox(height: Space.xs),
                                        ClayProgressBar(
                                          value: item.progress,
                                          height: 4,
                                        ),
                                      ],
                                    ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                if (active && onMarkWatched != null)
                  Positioned(
                    top: Space.xs,
                    right: Space.xs,
                    child: ClayIconButton(
                      icon: Icons.check_rounded,
                      tooltip: 'Marquer comme vu',
                      onPressed: onMarkWatched,
                      size: 48,
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: Space.sm),
        ClayTappable(
          onTap: onOpenAnime,
          semanticLabel: 'Voir la fiche de ${item.animeTitle}',
          hoverLift: 0,
          builder: (_, hovered, pressed) => ExcludeSemantics(
            child: Text(
              item.animeTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleSmall?.copyWith(
                color: hovered ? p.accent : p.textHigh,
              ),
            ),
          ),
        ),
        const SizedBox(height: 2),
        Text(
          upNext
              ? item.episodeTitle ??
                    'Épisode ${numbers?.episode ?? item.episodeNumber}'
              : [label, ?item.episodeTitle].join(' · '),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodySmall,
        ),
      ],
    );
  }
}
