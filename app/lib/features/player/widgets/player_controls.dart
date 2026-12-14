import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/clay/clay_progress.dart';

/// Les contrôles restent blancs sur vidéo, y compris avec le thème clair.
class PlayerControls extends StatelessWidget {
  const PlayerControls({
    super.key,
    required this.player,
    required this.title,
    required this.subtitle,
    required this.visible,
    required this.onBack,
    required this.onSeek,
    required this.onToggleSources,
    this.onPrevious,
    this.onNext,
    this.onMenuChanged,
    this.fullScreen = false,
    this.onToggleFullScreen,
  });

  final Player player;
  final String title;
  final String subtitle;
  final bool visible;
  final VoidCallback onBack;
  final ValueChanged<Duration> onSeek;
  final VoidCallback onToggleSources;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;
  final ValueChanged<bool>? onMenuChanged;
  final bool fullScreen;
  final VoidCallback? onToggleFullScreen;

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    return ExcludeFocus(
      excluding: !visible,
      child: IgnorePointer(
        ignoring: !visible,
        child: AnimatedOpacity(
          duration: reduced ? Duration.zero : Motion.base,
          opacity: visible ? 1 : 0,
          child: Stack(
            fit: StackFit.expand,
            children: [
              const IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.black87,
                        Colors.transparent,
                        Colors.transparent,
                        Colors.black87,
                      ],
                      stops: [0, .21, .68, 1],
                    ),
                  ),
                ),
              ),
              SafeArea(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final compact = constraints.maxWidth < 580;
                    return Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: compact ? Space.xs : Space.lg,
                        vertical: Space.xs,
                      ),
                      child: IconButtonTheme(
                        data: IconButtonThemeData(
                          style: IconButton.styleFrom(
                            foregroundColor: Colors.white,
                            minimumSize: const Size.square(48),
                          ),
                        ),
                        child: Column(
                          children: [
                            Row(
                              children: [
                                IconButton(
                                  icon: const Icon(Icons.arrow_back_rounded),
                                  tooltip: 'Retour (Échap)',
                                  onPressed: onBack,
                                ),
                                const SizedBox(width: Space.xs),
                                Expanded(
                                  child: Text(
                                    '$title  ·  $subtitle',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleMedium
                                        ?.copyWith(color: Colors.white),
                                  ),
                                ),
                              ],
                            ),
                            const Spacer(),
                            _Timeline(player: player, onSeek: onSeek),
                            Row(
                              children: [
                                StreamBuilder<bool>(
                                  stream: player.stream.playing,
                                  initialData: player.state.playing,
                                  builder: (_, snap) {
                                    final playing = snap.data ?? false;
                                    return IconButton(
                                      iconSize: 30,
                                      icon: Icon(
                                        playing
                                            ? Icons.pause_rounded
                                            : Icons.play_arrow_rounded,
                                      ),
                                      tooltip: playing
                                          ? 'Pause (Espace)'
                                          : 'Lire (Espace)',
                                      onPressed: player.playOrPause,
                                    );
                                  },
                                ),
                                if (onNext != null &&
                                    constraints.maxWidth >= 312)
                                  IconButton(
                                    icon: const Icon(Icons.skip_next_rounded),
                                    tooltip: 'Épisode suivant',
                                    onPressed: onNext,
                                  ),
                                _Volume(player: player, compact: compact),
                                const Spacer(),
                                IconButton(
                                  icon: const Icon(Icons.tune_rounded),
                                  tooltip: 'Sources et langues',
                                  onPressed: onToggleSources,
                                ),
                                _options(showNext: constraints.maxWidth < 312),
                                if (onToggleFullScreen != null)
                                  IconButton(
                                    icon: Icon(
                                      fullScreen
                                          ? Icons.fullscreen_exit_rounded
                                          : Icons.fullscreen_rounded,
                                    ),
                                    tooltip: fullScreen
                                        ? 'Quitter le plein écran (F)'
                                        : 'Plein écran (F)',
                                    onPressed: onToggleFullScreen,
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _jump(int seconds) {
    final state = player.state;
    final target = state.position + Duration(seconds: seconds);
    onSeek(
      target.isNegative
          ? Duration.zero
          : state.duration > Duration.zero && target > state.duration
          ? state.duration
          : target,
    );
  }

  Widget _options({required bool showNext}) => PopupMenuButton<VoidCallback>(
    tooltip: 'Options de lecture',
    icon: const Icon(Icons.more_horiz_rounded, color: Colors.white),
    onOpened: () => onMenuChanged?.call(true),
    onCanceled: () => onMenuChanged?.call(false),
    onSelected: (action) {
      onMenuChanged?.call(false);
      action();
    },
    itemBuilder: (_) => [
      if (onPrevious != null)
        PopupMenuItem(
          value: onPrevious,
          child: const Text('Épisode précédent'),
        ),
      if (showNext && onNext != null)
        PopupMenuItem(value: onNext, child: const Text('Épisode suivant')),
      PopupMenuItem(
        value: () => _jump(-10),
        child: const Text('Reculer de 10 s'),
      ),
      PopupMenuItem(
        value: () => _jump(30),
        child: const Text('Avancer de 30 s'),
      ),
    ],
  );
}

class _Timeline extends StatelessWidget {
  const _Timeline({required this.player, required this.onSeek});
  final Player player;
  final ValueChanged<Duration> onSeek;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.labelMedium
        ?.copyWith(color: Colors.white, fontFamily: 'Inter');
    return StreamBuilder<Duration>(
      stream: player.stream.duration,
      initialData: player.state.duration,
      builder: (_, total) {
        final duration = total.data ?? Duration.zero;
        return StreamBuilder<Duration>(
          stream: player.stream.position,
          initialData: player.state.position,
          builder: (_, current) {
            final position = current.data ?? Duration.zero;
            final elapsed = Text(
              formatDuration(position),
              maxLines: 1,
              style: style,
            );
            final end = Text(
              formatDuration(duration),
              maxLines: 1,
              style: style,
            );
            const step = Duration(seconds: 10);
            final before = position < step ? Duration.zero : position - step;
            final after = position + step > duration
                ? duration
                : position + step;
            final bar = Semantics(
              slider: true,
              excludeSemantics: true,
              label: 'Position de lecture',
              value:
                  '${formatDuration(position)} sur ${formatDuration(duration)}',
              decreasedValue: formatDuration(before),
              increasedValue: formatDuration(after),
              onDecrease: position > Duration.zero
                  ? () => onSeek(before)
                  : null,
              onIncrease: position < duration ? () => onSeek(after) : null,
              child: StreamBuilder<Duration>(
                stream: player.stream.buffer,
                initialData: player.state.buffer,
                builder: (_, buffer) {
                  return ClayScrubBar(
                    position: position,
                    duration: duration,
                    onSeek: onSeek,
                    buffered: duration.inMilliseconds <= 0
                        ? 0
                        : (buffer.data ?? Duration.zero).inMilliseconds /
                              duration.inMilliseconds,
                  );
                },
              ),
            );
            return LayoutBuilder(
              builder: (context, constraints) {
                if (constraints.maxWidth <
                    MediaQuery.textScalerOf(context).scale(14) * 22) {
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: elapsed,
                            ),
                          ),
                          const SizedBox(width: Space.sm),
                          Expanded(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerRight,
                              child: end,
                            ),
                          ),
                        ],
                      ),
                      bar,
                    ],
                  );
                }
                return Row(
                  children: [
                    elapsed,
                    const SizedBox(width: Space.sm),
                    Expanded(child: bar),
                    const SizedBox(width: Space.sm),
                    end,
                  ],
                );
              },
            );
          },
        );
      },
    );
  }
}

class _Volume extends StatefulWidget {
  const _Volume({required this.player, required this.compact});
  final Player player;
  final bool compact;
  @override
  State<_Volume> createState() => _VolumeState();
}

class _VolumeState extends State<_Volume> {
  double _previous = 100;

  @override
  Widget build(BuildContext context) => StreamBuilder<double>(
    stream: widget.player.stream.volume,
    initialData: widget.player.state.volume,
    builder: (_, snap) {
      final volume = (snap.data ?? 100).clamp(0.0, 100.0);
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            icon: Icon(
              volume == 0 ? Icons.volume_off_rounded : Icons.volume_up_rounded,
            ),
            tooltip: volume == 0 ? 'Rétablir le son (M)' : 'Couper le son (M)',
            onPressed: () {
              if (volume > 0) _previous = volume;
              widget.player.setVolume(volume == 0 ? _previous : 0);
            },
          ),
          if (!widget.compact)
            SizedBox(
              width: 112,
              child: SliderTheme(
                data: const SliderThemeData(
                  trackHeight: 2,
                  activeTrackColor: Colors.white,
                  inactiveTrackColor: Colors.white38,
                  thumbColor: Colors.white,
                  thumbShape: RoundSliderThumbShape(enabledThumbRadius: 5),
                ),
                child: Slider(
                  value: volume,
                  max: 100,
                  onChanged: widget.player.setVolume,
                  semanticFormatterCallback: (value) =>
                      'Volume ${value.round()} %',
                ),
              ),
            ),
        ],
      );
    },
  );
}
