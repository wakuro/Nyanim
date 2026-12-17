import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/clay/clay_button.dart';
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
    this.mobile = false,
    this.language,
    this.onEpisodes,
    this.onJump,
    this.onInteraction,
    this.skipLabel,
    this.onSkip,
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
  final bool mobile;
  final String? language;
  final VoidCallback? onEpisodes;
  final ValueChanged<int>? onJump;
  final VoidCallback? onInteraction;
  final String? skipLabel;
  final VoidCallback? onSkip;
  final bool fullScreen;
  final VoidCallback? onToggleFullScreen;

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    Widget overlay(Widget child) {
      return ExcludeFocus(
        excluding: !visible,
        child: IgnorePointer(
          ignoring: !visible,
          child: AnimatedOpacity(
            duration: reduced ? Duration.zero : Motion.base,
            opacity: visible ? 1 : 0,
            child: child,
          ),
        ),
      );
    }

    if (mobile) return overlay(_PhoneControls(this));
    return overlay(
      Stack(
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
                                style: Theme.of(context).textTheme.titleMedium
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
                            if (onNext != null && constraints.maxWidth >= 312)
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

class _PhoneControls extends StatelessWidget {
  const _PhoneControls(this.controls);
  final PlayerControls controls;

  @override
  Widget build(BuildContext context) {
    final c = controls;
    final text = Theme.of(context).textTheme;
    return Listener(
      onPointerDown: (_) => c.onInteraction?.call(),
      onPointerUp: (_) => c.onInteraction?.call(),
      onPointerMove: (_) => c.onInteraction?.call(),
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
                    Colors.black54,
                    Colors.black38,
                    Colors.black54,
                    Colors.black87,
                  ],
                  stops: [0, .22, .5, .72, 1],
                ),
              ),
            ),
          ),
          SafeArea(
            child: LayoutBuilder(
              builder: (context, box) {
                final short = box.maxHeight < 380;
                final wide =
                    box.maxWidth > box.maxHeight && box.maxWidth >= 352;
                final compact = box.maxWidth < 300;
                final skip = c.skipLabel;
                final source = IconButton(
                  icon: const Icon(Icons.tune_rounded),
                  tooltip: 'Sources et langues',
                  onPressed: c.onToggleSources,
                );
                final episodes = IconButton(
                  icon: const Icon(Icons.video_library_outlined),
                  tooltip: 'Épisodes',
                  onPressed: c.onEpisodes,
                );
                final fullScreen = IconButton(
                  icon: Icon(
                    c.fullScreen
                        ? Icons.fullscreen_exit_rounded
                        : Icons.fullscreen_rounded,
                  ),
                  tooltip: c.fullScreen
                      ? 'Quitter le plein écran'
                      : 'Plein écran',
                  onPressed: c.onToggleFullScreen,
                );
                return Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: compact ? Space.xxs : Space.xs,
                    vertical: short ? 0 : Space.xs,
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
                              icon: const BackButtonIcon(),
                              tooltip: 'Retour',
                              onPressed: c.onBack,
                            ),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    c.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: text.titleMedium?.copyWith(
                                      color: Colors.white,
                                    ),
                                  ),
                                  Text(
                                    c.subtitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: text.bodySmall?.copyWith(
                                      color: Colors.white,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (wide && c.onEpisodes != null) episodes,
                            if (wide) source,
                            _Volume(
                              player: c.player,
                              compact: true,
                              mobile: true,
                            ),
                          ],
                        ),
                        Expanded(
                          child: Center(
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                              children: [
                                if (!compact)
                                  _episodeButton(c.onPrevious, false),
                                IconButton(
                                  icon: const Icon(Icons.replay_10_rounded),
                                  iconSize: 30,
                                  tooltip: 'Reculer de 10 s',
                                  onPressed: () => c.onJump?.call(-10),
                                ),
                                StreamBuilder<bool>(
                                  stream: c.player.stream.playing,
                                  initialData: c.player.state.playing,
                                  builder: (_, state) {
                                    final playing = state.data ?? false;
                                    return ClayIconButton(
                                      icon: playing
                                          ? Icons.pause_rounded
                                          : Icons.play_arrow_rounded,
                                      size: short ? 56 : 64,
                                      iconSize: 34,
                                      variant: ClayVariant.primary,
                                      tooltip: playing ? 'Pause' : 'Lire',
                                      onPressed: c.player.playOrPause,
                                    );
                                  },
                                ),
                                IconButton(
                                  icon: const Icon(Icons.forward_10_rounded),
                                  iconSize: 30,
                                  tooltip: 'Avancer de 10 s',
                                  onPressed: () => c.onJump?.call(10),
                                ),
                                if (!compact) _episodeButton(c.onNext, true),
                              ],
                            ),
                          ),
                        ),
                        Row(
                          children: [
                            Expanded(
                              child: _Timeline(
                                player: c.player,
                                onSeek: c.onSeek,
                                mobile: true,
                              ),
                            ),
                            if (wide && skip != null)
                              IconButton(
                                icon: const Icon(Icons.fast_forward_rounded),
                                tooltip: skip,
                                onPressed: c.onSkip,
                              ),
                            if (wide) fullScreen,
                          ],
                        ),
                        if (!wide)
                          Row(
                            children: [
                              if (c.onEpisodes != null) episodes,
                              source,
                              Expanded(
                                child: skip == null
                                    ? Text(
                                        c.language ?? '',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: text.labelMedium?.copyWith(
                                          color: Colors.white,
                                        ),
                                      )
                                    : TextButton(
                                        style: TextButton.styleFrom(
                                          foregroundColor: Colors.white,
                                          minimumSize: const Size(48, 48),
                                        ),
                                        onPressed: c.onSkip,
                                        child: Text(
                                          skip,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                              ),
                              fullScreen,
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
    );
  }

  Widget _episodeButton(VoidCallback? action, bool next) => action == null
      ? const SizedBox.square(dimension: 48)
      : IconButton(
          icon: Icon(
            next ? Icons.skip_next_rounded : Icons.skip_previous_rounded,
          ),
          tooltip: next ? 'Épisode suivant' : 'Épisode précédent',
          onPressed: action,
        );
}

class _Timeline extends StatelessWidget {
  const _Timeline({
    required this.player,
    required this.onSeek,
    this.mobile = false,
  });
  final Player player;
  final ValueChanged<Duration> onSeek;
  final bool mobile;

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
                  if (mobile) {
                    return _PhoneSlider(
                      position: position,
                      duration: duration,
                      buffered: buffer.data ?? Duration.zero,
                      onSeek: onSeek,
                    );
                  }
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
                if ((mobile &&
                        MediaQuery.orientationOf(context) ==
                            Orientation.portrait) ||
                    constraints.maxWidth <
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

class _PhoneSlider extends StatefulWidget {
  const _PhoneSlider({
    required this.position,
    required this.duration,
    required this.buffered,
    required this.onSeek,
  });
  final Duration position;
  final Duration duration;
  final Duration buffered;
  final ValueChanged<Duration> onSeek;

  @override
  State<_PhoneSlider> createState() => _PhoneSliderState();
}

class _PhoneSliderState extends State<_PhoneSlider> {
  double? _preview;

  @override
  Widget build(BuildContext context) {
    final total = widget.duration.inMilliseconds.toDouble();
    final p = context.palette;
    return SizedBox(
      height: 48,
      child: SliderTheme(
        data: SliderTheme.of(context).copyWith(
          trackHeight: 5,
          activeTrackColor: p.accentSoft,
          inactiveTrackColor: Colors.white24,
          secondaryActiveTrackColor: Colors.white54,
          thumbColor: p.accentGlow,
          thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
          showValueIndicator: ShowValueIndicator.onDrag,
        ),
        child: Slider(
          padding: const EdgeInsets.symmetric(horizontal: Space.xs),
          value: (_preview ?? widget.position.inMilliseconds.toDouble()).clamp(
            0,
            total,
          ),
          max: total,
          secondaryTrackValue: widget.buffered.inMilliseconds.toDouble().clamp(
            0,
            total,
          ),
          label: formatDuration(
            Duration(milliseconds: (_preview ?? 0).round()),
          ),
          onChanged: total <= 0
              ? null
              : (value) => setState(() => _preview = value),
          onChangeEnd: (value) {
            setState(() => _preview = null);
            widget.onSeek(Duration(milliseconds: value.round()));
          },
        ),
      ),
    );
  }
}

class _Volume extends StatefulWidget {
  const _Volume({
    required this.player,
    required this.compact,
    this.mobile = false,
  });
  final Player player;
  final bool compact;
  final bool mobile;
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
            tooltip:
                '${volume == 0 ? 'Rétablir le son' : 'Couper le son'}${widget.mobile ? '' : ' (M)'}',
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
