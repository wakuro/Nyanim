import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../domain/entities/anime.dart';
import '../../shared/widgets/media/poster_card.dart';
import '../../shared/widgets/media/smart_image.dart';
import '../../shared/widgets/nyanim_loading.dart';
import '../catalog/menus/anime_menu.dart';
import '../catalog/catalog_controller.dart';

/// Le texte dicte la hauteur de la ligne quand la police est agrandie.
class SearchResultTile extends ConsumerWidget {
  const SearchResultTile({
    super.key,
    required this.hit,
    required this.opening,
    required this.failed,
    required this.onOpen,
    this.checking = false,
    this.focusNode,
  });

  final SearchHit hit;
  final bool opening;
  final bool checking;
  final bool failed;
  final VoidCallback? onOpen;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final card = hit.toCard();
    if (!checking && hit.isCatalogued && publicWork(card.id)) {
      ref.watch(cardArtworkProvider(card.id));
    }
    final p = context.palette;
    final theme = Theme.of(context);
    final metadata = [
      kindLabel(card.kind),
      if (hit.year != null) '${hit.year}',
      if (!hit.isCatalogued) 'À importer',
      if (checking) 'VOSTFR en cours de vérification',
    ].join(' · ');
    final row = Material(
      type: MaterialType.transparency,
      child: InkWell(
        focusNode: focusNode,
        onTap: onOpen,
        borderRadius: Radii.rSm,
        focusColor: p.accent.withValues(alpha: 0.28),
        hoverColor: p.surfaceRaised,
        child: Padding(
          padding: const EdgeInsets.all(Space.xs),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: Radii.rXs,
                child: SizedBox(
                  width: Space.xxl,
                  height: Space.xxl / MediaRatio.poster,
                  child: SmartImage(
                    url: card.coverImageUrl,
                    tone: animeTone(p, card.colorHex),
                  ),
                ),
              ),
              const SizedBox(width: Space.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      hit.title,
                      style: theme.textTheme.titleMedium,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (hit.titleRomaji case final alias?)
                      Text(
                        alias,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: p.textMid,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    const SizedBox(height: Space.xxs),
                    Semantics(
                      liveRegion: opening || failed,
                      child: Text(
                        opening
                            ? 'Import en cours…'
                            : failed
                            ? 'Échec de l’import · Réessayer'
                            : metadata,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: failed ? p.danger : p.textMid,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: Space.xs),
              if (opening)
                const WaitingCat.brief(width: 24)
              else
                Icon(
                  failed ? Icons.refresh_rounded : Icons.chevron_right_rounded,
                  color: p.textMid,
                ),
            ],
          ),
        ),
      ),
    );
    // Le menu écrit par identifiant de catalogue : il en faut déjà un.
    return hit.isCatalogued && onOpen != null
        ? AnimeContextMenu(card: card, onOpen: onOpen, child: row)
        : row;
  }
}
