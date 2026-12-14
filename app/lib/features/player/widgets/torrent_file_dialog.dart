import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../data/local/local_torrent_engine.dart';
import '../../../shared/widgets/clay/clay_button.dart';
import '../../../shared/widgets/clay/clay_tappable.dart';

Future<int?> showTorrentFileDialog(
  BuildContext context,
  List<TorrentFile> files, {
  int? season,
  int? episode,
}) => showDialog<int>(
  context: context,
  builder: (context) {
    final p = context.palette;
    final text = Theme.of(context).textTheme;
    final target = [
      if (season != null) 'Saison $season',
      if (episode != null) 'Épisode $episode',
    ].join(' · ');
    return AlertDialog(
      backgroundColor: p.surfaceHigh,
      shape: const RoundedRectangleBorder(borderRadius: Radii.rLg),
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Choisir un fichier', style: text.headlineSmall),
          if (target.isNotEmpty) Text(target, style: text.bodyMedium),
        ],
      ),
      content: SizedBox(
        width: 520,
        child: ListView.builder(
          shrinkWrap: true,
          itemCount: files.length,
          itemBuilder: (context, i) {
            final file = files[i];
            return ClayTappable(
              onTap: () => Navigator.pop(context, file.index),
              builder: (context, hovered, pressed) => Container(
                padding: const EdgeInsets.all(Space.sm),
                decoration: BoxDecoration(
                  borderRadius: Radii.rMd,
                  color: hovered || pressed ? p.surface : null,
                ),
                child: Row(
                  children: [
                    Icon(Icons.play_arrow_rounded, color: p.accentSoft),
                    const SizedBox(width: Space.sm),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(file.name, style: text.titleSmall),
                          Text(
                            file.length >= 1e9
                                ? '${(file.length / 1e9).toStringAsFixed(1)} Go'
                                : '${(file.length / 1e6).round()} Mo',
                            style: text.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
      actionsPadding: const EdgeInsets.all(Space.md),
      actions: [
        ClayButton(
          label: 'Annuler',
          variant: ClayVariant.ghost,
          onPressed: () => Navigator.pop(context),
        ),
      ],
    );
  },
);
