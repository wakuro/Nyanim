import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../domain/entities/episode.dart';
import '../../../domain/entities/user_anime_state.dart';
import '../../../shared/widgets/clay/clay_button.dart';
import '../../../shared/widgets/clay/clay_chip.dart';
import '../../../shared/widgets/clay/clay_progress.dart';
import '../../../shared/widgets/clay/clay_surface.dart';
import '../../../shared/widgets/clay/clay_tappable.dart';
import '../../../shared/widgets/media/smart_image.dart';

class _EpisodeImage extends StatefulWidget {
  const _EpisodeImage(this.episode, this.tone);
  final Episode episode;
  final Color tone;

  @override
  State<_EpisodeImage> createState() => _EpisodeImageState();
}

class _EpisodeImageState extends State<_EpisodeImage> {
  String? failed;

  @override
  Widget build(BuildContext context) {
    final still = widget.episode.stillImageUrl?.trim();
    final thumbnail = widget.episode.thumbnailUrl?.trim();
    final useStill = still != null && still.isNotEmpty && still != failed;
    return SmartImage(
      url: useStill ? still : thumbnail,
      tone: widget.tone,
      onError:
          useStill &&
              thumbnail != null &&
              thumbnail.isNotEmpty &&
              thumbnail != still
          ? (_) => setState(() => failed = still)
          : null,
    );
  }
}

/// Une tuile d'épisode.
///
/// Carte plutôt que ligne : quatre par rangée, pour que la miniature — la
/// seule information qui aide vraiment à reconnaître un épisode — occupe une
/// vraie surface au lieu d'un timbre-poste au bord d'un tableau.
///
/// « Choisir la source » lance la recherche, même sans décompte sur la fiche.
class EpisodeTile extends StatelessWidget {
  const EpisodeTile({
    super.key,
    required this.episode,
    required this.onPlay,
    required this.tone,
    this.progress,
    this.onChangeSource,
    this.sources,
    this.onRetry,
    this.inRail = false,
  });

  final Episode episode;
  final VoidCallback onPlay;
  final VoidCallback? onChangeSource;
  final AsyncValue<int?>? sources;
  final VoidCallback? onRetry;
  final UserEpisodeProgress? progress;
  final Color tone;
  final bool inRail;

  static double railExtentFor(double width, double scale) =>
      width * .6 + Space.md + 80 * scale.clamp(1, double.infinity);

  /// Hauteur de tout ce qui n'est pas la miniature : titre, synopsis, note,
  /// date, durée, rangée des sources, marges internes et filet.
  ///
  /// La grille doit la connaître. Elle dimensionnait ses tuiles par un
  /// `childAspectRatio` fixe, or seule la miniature suit la largeur (en
  /// 16/9) — cette légende, elle, garde la même hauteur quelle que soit la
  /// taille de la fenêtre. Les deux ne pouvant pas tenir dans un rapport
  /// constant, la tuile débordait dès que les colonnes se resserraient.
  ///
  /// La valeur couvre le **cas le plus chargé** : un épisode qui a tout
  /// (synopsis sur deux lignes, note, date, reprise en cours, plusieurs
  /// sources). Toute ligne ajoutée à la légende doit être répercutée ici —
  /// le test « tient dans la hauteur que la grille lui impose » construit
  /// justement cet épisode-là.
  static const double captionExtent = 158;

  /// Ce que la carte consomme en largeur autour de la miniature.
  static const double horizontalInsets = Space.xs * 2 + 2;

  /// Hauteur totale d'une tuile pour une largeur donnée.
  static double extentFor(double width) =>
      (width - horizontalInsets) * 9 / 16 + captionExtent;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final theme = Theme.of(context);
    final e = episode;
    final count = sources == null ? e.sourceCount : sources?.valueOrNull ?? 0;
    final pr = progress;
    final watched = pr?.isCompleted ?? false;

    final duration = pr?.durationSeconds ?? e.durationSeconds;
    final fraction = (duration != null && duration > 0 && pr != null)
        ? (pr.progressSeconds / duration).clamp(0.0, 1.0)
        : 0.0;

    if (inRail) {
      final title = e.titleFr ?? e.title;
      final elapsed = pr?.progressSeconds ?? 0;
      final remaining = (duration ?? 0) - elapsed;
      final caption = watched
          ? 'Vu'
          : elapsed > 0 && remaining > 0
          ? '${(remaining / 60).ceil()} min restante${remaining > 60 ? 's' : ''}'
          : duration != null && duration > 0
          ? '${(duration / 60).ceil()} min'
          : null;
      return ClayTappable(
        onTap: onPlay,
        hoverLift: 0,
        builder: (_, hovered, pressed) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: Radii.rSm,
              child: AspectRatio(
                aspectRatio: 5 / 3,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    _EpisodeImage(e, tone),
                    if (watched || elapsed > 0 || hovered || pressed)
                      Center(
                        child: CircleAvatar(
                          radius: 19,
                          backgroundColor: p.voidBg.withValues(alpha: .72),
                          child: Icon(
                            watched
                                ? Icons.check_rounded
                                : Icons.play_arrow_rounded,
                            color: p.textHigh,
                          ),
                        ),
                      ),
                    if (fraction > 0 && !watched)
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: LinearProgressIndicator(
                          value: fraction,
                          minHeight: 4,
                          color: p.galleryAccent,
                          backgroundColor: p.textHigh.withValues(alpha: .3),
                        ),
                      ),
                    if (sources is AsyncError)
                      Align(
                        alignment: Alignment.topRight,
                        child: IconButton.filledTonal(
                          tooltip: 'Réessayer',
                          icon: const Icon(Icons.refresh_rounded),
                          onPressed: onRetry,
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: Space.xs),
            Text(
              title == null || title.isEmpty
                  ? 'Épisode ${e.episodeNumber}'
                  : '${e.episodeNumber}. $title',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
                letterSpacing: -.25,
              ),
            ),
            if (caption != null) ...[
              const SizedBox(height: Space.xs),
              Text(
                caption,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: p.textMid,
                  fontSize: 13,
                ),
              ),
            ],
          ],
        ),
      );
    }

    return ClayTappable(
      onTap: onPlay,
      hoverLift: 0,
      builder: (context, hovered, pressed) {
        final active = hovered || pressed;
        return ClaySurface(
          relief: active ? ClayRelief.raised : ClayRelief.flat,
          depth: Depth.content,
          color: active ? p.surfaceRaised : p.surface.withValues(alpha: 0.55),
          borderRadius: Radii.rMd,
          border: Border.all(color: active ? p.hairline : Colors.transparent),
          padding: const EdgeInsets.all(Space.xs),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: Radii.rSm,
                child: AspectRatio(
                  aspectRatio: MediaRatio.thumbnail,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      _EpisodeImage(e, tone),
                      if (watched)
                        DecoratedBox(
                          decoration: BoxDecoration(
                            color: p.voidBg.withValues(alpha: 0.55),
                          ),
                          child: Center(
                            child: Icon(
                              Icons.check_rounded,
                              color: p.textHigh,
                              size: 26,
                            ),
                          ),
                        ),
                      AnimatedOpacity(
                        duration: MediaQuery.disableAnimationsOf(context)
                            ? Duration.zero
                            : Motion.fast,
                        opacity: active && !watched ? 1 : 0,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: p.voidBg.withValues(alpha: 0.42),
                          ),
                          child: Center(
                            child: ClaySurface(
                              width: 40,
                              height: 40,
                              depth: Depth.floating,
                              color: p.accentSoft,
                              borderRadius: Radii.rPill,
                              child: Icon(
                                Icons.play_arrow_rounded,
                                size: 24,
                                color: p.onAccent,
                              ),
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        left: Space.xxs,
                        top: Space.xxs,
                        child: ClayBadge(
                          label:
                              'É${e.episodeNumber.toString().padLeft(2, '0')}',
                          tone: theme.colorScheme.primary,
                          onImage: true,
                        ),
                      ),
                      if (fraction > 0 && !watched)
                        Positioned(
                          left: Space.xxs,
                          right: Space.xxs,
                          bottom: Space.xxs,
                          child: ClayProgressBar(value: fraction, height: 3),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: Space.xs),
              Text(
                e.titleFr ?? e.title ?? 'Épisode ${e.episodeNumber}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall?.copyWith(
                  color: watched ? p.textMid : p.textHigh,
                ),
              ),
              if (e.frenchSummary case final summary?) ...[
                const SizedBox(height: 2),
                Text(
                  summary,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: p.textMid,
                    fontSize: 11,
                  ),
                ),
              ],
              const SizedBox(height: 4),
              // Note et date : à quatre colonnes dans une fenêtre étroite, la
              // cellule descend sous 220 px et ces deux éléments, de largeur
              // fixe, débordaient sur la droite. La note garde sa place, la
              // date cède le terrain — c'est la moins utile des deux quand il
              // n'y en a que pour une.
              if (e.tmdbVoteAverage != null || e.airDate != null)
                Row(
                  children: [
                    if (e.tmdbVoteAverage != null)
                      Flexible(
                        child: ClayBadge(
                          label:
                              '★ ${e.tmdbVoteAverage!.toStringAsFixed(1)}'
                              '${e.tmdbVoteCount != null ? ' (${e.tmdbVoteCount})' : ''}',
                          tone: theme.colorScheme.primary,
                        ),
                      ),
                    if (e.tmdbVoteAverage != null && e.airDate != null)
                      const SizedBox(width: Space.xxs),
                    if (e.airDate != null)
                      Flexible(
                        child: Text(
                          '${e.airDate!.day.toString().padLeft(2, '0')}/'
                          '${e.airDate!.month.toString().padLeft(2, '0')}/'
                          '${e.airDate!.year}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: p.textMid,
                          ),
                        ),
                      ),
                  ],
                ),
              const SizedBox(height: 2),
              Row(
                children: [
                  if (duration != null)
                    Text(
                      '${Duration(seconds: duration).inMinutes} min',
                      style: theme.textTheme.labelSmall,
                    ),
                  if (pr != null && !watched && pr.progressSeconds > 0) ...[
                    const SizedBox(width: Space.xs),
                    Expanded(
                      child: Text(
                        '· arrêté à ${formatDuration(Duration(seconds: pr.progressSeconds))}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: p.textMid,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: Space.xxs),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: switch (sources) {
                        AsyncLoading() => const ClayBadge(label: 'RECHERCHE…'),
                        AsyncError() => TextButton(
                          onPressed: onRetry,
                          style: TextButton.styleFrom(
                            minimumSize: const Size(0, 30),
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          child: const Text('RÉESSAYER'),
                        ),
                        AsyncData(value: 0) => const ClayBadge(
                          label: 'AUCUNE SOURCE',
                        ),
                        _ when count > 1 => ClayBadge(
                          label: '$count SOURCES',
                          icon: Icons.hub_outlined,
                        ),
                        _ when count == 1 => const ClayBadge(label: '1 SOURCE'),
                        _ => const Tooltip(
                          message:
                              'Ouvrir l’épisode pour rechercher une source',
                          child: ClayBadge(label: 'SOURCES À CHERCHER'),
                        ),
                      },
                    ),
                  ),
                  if (onChangeSource != null)
                    AnimatedOpacity(
                      duration: MediaQuery.disableAnimationsOf(context)
                          ? Duration.zero
                          : Motion.fast,
                      opacity: active ? 1 : 0.85,
                      child: ClayIconButton(
                        icon: Icons.swap_horiz_rounded,
                        size: 30,
                        tooltip: 'Choisir la source',
                        onPressed: onChangeSource,
                      ),
                    ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}
