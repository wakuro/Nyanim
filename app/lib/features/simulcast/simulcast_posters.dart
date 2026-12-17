import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../domain/entities/simulcast_entry.dart';
import '../../shared/widgets/media/artwork_scope.dart';

/// Même clé mémoire et disque que SmartImage, y compris au survol sur Retina.
const simulcastPosterWidth = 92.0;

void preloadSimulcastPosters(
  BuildContext context,
  List<SimulcastEntry> entries,
  Set<String> requested,
) {
  final today = DateUtils.dateOnly(DateTime.now());
  final visible = entries.where((e) => e.day == today).toList()
    ..sort((a, b) => a.airsAt.compareTo(b.airsAt));
  // Retirer la barre et l'en-tête, puis estimer le nombre de lignes peintes.
  // Même sur grand écran, ne pas concurrencer les visuels de l'accueil.
  final count = ((MediaQuery.sizeOf(context).height - 260) / 135).ceil().clamp(
    0,
    4,
  );
  final width = (simulcastPosterWidth * MediaQuery.devicePixelRatioOf(context))
      .round()
      .clamp(1, 1600);
  final urls = visible.take(count).map((e) => e.anime.coverImageUrl).toSet();
  for (final value in urls) {
    // Les lots successifs peuvent réordonner les affiches visibles. Garder
    // le même budget de préchargement sur toute la durée de la coquille.
    if (requested.length >= count) break;
    final url = ArtworkScope.url(context, value);
    if (url == null || url.isEmpty || url.startsWith('demo://')) continue;
    if (!requested.add(url)) continue;
    unawaited(
      precacheImage(
        ResizeImage(
          CachedNetworkImageProvider(url, maxWidth: width),
          width: width,
        ),
        context,
        onError: (_, _) {},
      ),
    );
  }
}
