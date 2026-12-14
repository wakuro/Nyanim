import 'dart:async';

import 'package:media_kit/media_kit.dart';

import '../../core/result.dart';
import '../../domain/entities/episode.dart';
import '../../domain/version_policy.dart';

const incompatibleTracks = AppFailure(
  code: 'incompatible_tracks',
  message: 'Aucune version française disponible pour cet épisode.',
);

const sourceUnavailable = AppFailure(
  code: 'stream_source_unavailable',
  message: 'Cette source ne permet pas de démarrer la lecture.',
);

int playbackStartSeconds(int saved, int? duration, {required bool restart}) {
  if (restart || saved <= 0) return 0;
  return duration != null && duration > 2
      ? saved.clamp(0, duration - 2)
      : saved;
}

/// mpv revient aussi à zéro lorsqu'il perd un flux. Seul un déplacement
/// explicite peut remplacer le repère par zéro une fois la lecture validée.
class PlaybackCheckpoint {
  PlaybackCheckpoint(this.seconds);
  int seconds;

  bool finished(bool completed, int duration) =>
      completed && seconds > 0 && duration > 0 && seconds >= duration - 2;

  void observe(Duration position) {
    if (position > Duration.zero) seconds = position.inSeconds;
  }

  Future<void> seek(Player player, Duration position) async {
    final target = position.isNegative ? Duration.zero : position;
    await player.seek(target);
    if (target == Duration.zero) seconds = 0;
  }
}

/// Valide une image du média courant à proximité du repère demandé. Si le
/// démultiplexeur a ignoré `Media.start`, tenter un seul déplacement explicite.
Future<bool> waitForPlaybackStart(
  Player player, {
  required int startAt,
  required Future<void> cancelled,
  required Future<void> Function() open,
}) async {
  final ready = Completer<bool>();
  void finish(bool value) {
    if (!ready.isCompleted) ready.complete(value);
  }

  var seekingAttempted = false;
  var reachedTarget = startAt == 0;
  var checking = false;
  final target = Duration(seconds: startAt);
  final positions = player.stream.position.listen((position) async {
    if (ready.isCompleted ||
        checking ||
        !player.state.playing ||
        position <= Duration.zero) {
      return;
    }
    checking = true;
    try {
      const tolerance = Duration(seconds: 2);
      if ((position - target).abs() <= tolerance) reachedTarget = true;
      if (!reachedTarget || position < target - tolerance) {
        if (!seekingAttempted) {
          seekingAttempted = true;
          await player.seek(target);
        }
        return;
      }
      if ((player.state.width ?? 0) <= 0 || (player.state.height ?? 0) <= 0) {
        return;
      }
      final frame = await player.screenshot();
      if (frame != null && frame.isNotEmpty) finish(true);
    } catch (_) {
      // Une image peut ne pas être prête au premier signal de position.
    } finally {
      checking = false;
    }
  });
  final errors = player.stream.error.listen((_) => finish(false));
  final deadline = Timer(const Duration(seconds: 25), () => finish(false));
  try {
    unawaited(Future.sync(open).catchError((Object _) => finish(false)));
    await Future.any([ready.future, cancelled]);
    finish(false);
    return await ready.future;
  } finally {
    deadline.cancel();
    await positions.cancel();
    await errors.cancel();
  }
}

/// Les erreurs mpv incluent des avertissements de décodage récupérables.
/// N'interrompre le lecteur que si son horloge reste figée après le signal.
class PlaybackErrorMonitor {
  PlaybackErrorMonitor(
    Player player, {
    required void Function() onInterrupted,
  }) {
    _errors = player.stream.error.listen((_) {
      if (_check?.isActive ?? false) return;
      final position = player.state.position;
      _check = Timer(const Duration(seconds: 3), () {
        final state = player.state;
        final endedNormally =
            state.completed &&
            (state.duration == Duration.zero ||
                state.duration - position <= const Duration(seconds: 2));
        if (!endedNormally &&
            (state.playing || state.completed) &&
            (state.position == position || state.position == Duration.zero)) {
          onInterrupted();
        }
      });
    });
  }

  late final StreamSubscription<String> _errors;
  Timer? _check;

  void dispose() {
    unawaited(_errors.cancel());
    _check?.cancel();
  }
}

/// Un choix manuel passe en tête une seule fois. Si une piste manque sur un
/// MULTI, le fichier pourra encore servir pour l'autre version, à son rang.
Future<AppFailure?> tryPlaybackSources(
  Iterable<EpisodeSource> candidates, {
  String? wantedAudio,
  EpisodeSource? manual,
  String? manualAudio,
  Map<String, List<String>> verified = const {},
  required Future<AppFailure?> Function(EpisodeSource, String?) open,
}) async {
  final attempted = <(String, String?)>{};
  final unavailable = <String>{};
  final unavailableInstances = <String>{};
  AppFailure? failure;
  final preferDub = wantedAudio == 'fr';
  final attempts = [
    if (manual != null)
      (manual, audioFor(manual, preferDub: preferDub, manual: manualAudio)),
    ...playbackVersions(candidates, preferDub: preferDub, verified: verified),
  ];
  for (final (candidate, language) in attempts) {
    if (verified[candidate.id]?.contains(language) == false) continue;
    final instance = candidate.id.startsWith('api:')
        ? candidate.id.split(':')[1]
        : null;
    if (unavailableInstances.contains(instance)) continue;
    final key = candidate.infoHash.isEmpty
        ? candidate.id
        : candidate.infoHash.toLowerCase();
    if (unavailable.contains(key) || !attempted.add((key, language))) continue;
    AppFailure? result;
    try {
      result = await open(candidate, language);
    } on Exception {
      result = sourceUnavailable;
    }
    if (result == null) return null;
    if (result.code == incompatibleTracks.code) {
      failure ??= result;
      continue;
    }
    unavailable.add(key);
    if (result.code != sourceUnavailable.code) {
      // Une panne de la passerelle ou de sa session ne concerne ni le
      // moteur local ni les autres instances configurées.
      if (result.code == 'cancelled') return result;
      if (instance != null) {
        unavailableInstances.add(instance);
      } else if (result.code != 'local_torrent_engine_unavailable') {
        return result;
      }
    }
    failure = result;
  }
  return failure ?? sourceUnavailable;
}
