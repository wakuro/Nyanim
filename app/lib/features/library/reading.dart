import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_theme.dart';
import '../../domain/entities/continue_watching.dart';
import '../../shared/widgets/clay/clay_progress.dart';
import '../home/home_controller.dart';

extension Reading on ContinueWatchingItem {
  String episodeLabel(WidgetRef ref) {
    final number = animeId.startsWith('anilist:')
        ? ref.watch(broadcastNumberingProvider(episodeId)).valueOrNull
        : null;
    return 'S${number?.season ?? seasonNumber} E${number?.episode ?? episodeNumber}';
  }

  String get timeLabel {
    final remaining = remainingSeconds;
    if (remaining == null) {
      return 'À ${formatDuration(Duration(seconds: progressSeconds))}';
    }
    final minutes = (remaining / 60).ceil();
    return '$minutes min restante${minutes == 1 ? '' : 's'}';
  }

  void resume(BuildContext context) =>
      context.push('/player/$episodeId?animeId=$animeId');

  Widget progressBar(BuildContext context) => LinearProgressIndicator(
    value: progress,
    color: context.palette.galleryAccent,
    backgroundColor: context.palette.textMid.withValues(alpha: .45),
    minHeight: 4,
    borderRadius: Radii.rPill,
    semanticsLabel: animeTitle,
  );
}
