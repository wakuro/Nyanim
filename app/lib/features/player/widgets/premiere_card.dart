import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../domain/entities/anime.dart';
import '../../../shared/widgets/clay/clay_surface.dart';
import '../../../shared/widgets/media/smart_image.dart';

class PremiereCard extends StatefulWidget {
  const PremiereCard({
    required this.card,
    required this.onPlay,
    required this.onCancel,
    super.key,
  });

  final AnimeCard card;
  final VoidCallback onPlay;
  final VoidCallback onCancel;

  @override
  State<PremiereCard> createState() => _PremiereCardState();
}

class _PremiereCardState extends State<PremiereCard> {
  static const delay = 15;
  int _remaining = delay;
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (timer.tick >= delay) {
        _play();
      } else {
        setState(() => _remaining = delay - timer.tick);
      }
    });
  }

  void _play() {
    _timer.cancel();
    widget.onPlay();
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final card = widget.card;
    return SizedBox(
      width: 356,
      child: ClaySurface(
        depth: Depth.floating,
        color: context.palette.surfaceHigh,
        borderRadius: Radii.rLg,
        padding: const EdgeInsets.all(Space.md),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                if (card.coverImageUrl != null) ...[
                  ClipRRect(
                    borderRadius: Radii.rSm,
                    child: SizedBox(
                      width: 44,
                      height: 66,
                      child: SmartImage(url: card.coverImageUrl),
                    ),
                  ),
                  const SizedBox(width: Space.sm),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Lecture dans $_remaining s',
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: theme.colorScheme.primary,
                        ),
                      ),
                      Text(
                        card.displayTitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium,
                      ),
                      Text(
                        card.isMovie ? 'Film' : 'Épisode 1',
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: Space.sm),
            LinearProgressIndicator(
              value: _remaining / delay,
              minHeight: 3,
              borderRadius: Radii.rPill,
            ),
            const SizedBox(height: Space.xs),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: Space.xs,
              children: [
                TextButton(
                  onPressed: () {
                    _timer.cancel();
                    widget.onCancel();
                  },
                  child: const Text('Annuler'),
                ),
                FilledButton.icon(
                  onPressed: _play,
                  icon: const Icon(Icons.play_arrow_rounded),
                  label: const Text('Lire maintenant'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
