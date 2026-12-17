import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/clay/clay_surface.dart';
import '../../../shared/widgets/media/smart_image.dart';
import '../playback_next.dart';

class PremiereCard extends StatefulWidget {
  const PremiereCard({
    required this.suggestion,
    required this.autoplay,
    required this.onPlay,
    required this.onCancel,
    super.key,
  });

  final PlaybackSuggestion suggestion;
  final bool autoplay;
  final VoidCallback onPlay;
  final VoidCallback onCancel;

  @override
  State<PremiereCard> createState() => _PremiereCardState();
}

class _PremiereCardState extends State<PremiereCard> {
  static const delay = 15;
  int _remaining = delay;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    if (!widget.autoplay) return;
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (timer.tick >= delay) {
        _play();
      } else {
        setState(() => _remaining = delay - timer.tick);
      }
    });
  }

  void _play() {
    _timer?.cancel();
    widget.onPlay();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final card = widget.suggestion.card;
    final heading = switch (widget.suggestion.kind) {
      SuggestionKind.episode => 'Épisode suivant',
      SuggestionKind.rail => 'À suivre',
      SuggestionKind.similar => 'Œuvre similaire',
    };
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
                        widget.autoplay
                            ? 'Lecture dans $_remaining s'
                            : heading,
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
                        widget.autoplay
                            ? '$heading · ${widget.suggestion.label}'
                            : widget.suggestion.label,
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: Space.sm),
            if (widget.autoplay)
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
                    _timer?.cancel();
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
