import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/di/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../domain/entities/anime.dart';
import '../../../domain/entities/user_anime_state.dart';
import '../../../shared/widgets/clay/clay_button.dart';
import '../../../shared/widgets/menu/context_menu.dart';
import '../../home/home_controller.dart';
import '../catalog_controller.dart';
import 'artwork_picker.dart';
import 'confirm_restore.dart';
import 'metadata_editor.dart';

/// Une seule écoute locale pour toutes les affiches. Une lecture du flux
/// individuel au clic ne renverrait que son état de chargement initial.
final menuStatesProvider = StreamProvider.autoDispose((ref) {
  // Hors accueil aussi, amorcer le flux avant le premier clic droit. Les
  // changements de progression n'ont pas à reconstruire toutes les affiches.
  ref.listen(continueWatchingProvider, (_, _) {});
  return ref
      .watch(syncRepositoryProvider)
      .watchAnimeStates()
      .map(
        (states) => <String, UserAnimeState>{
          for (final state in states)
            if (!state.isDeleted) state.animeId: state,
        },
      );
});

/// Ce que propose un clic droit sur une œuvre.
///
/// L'ordre n'est pas décoratif : ce qu'on fait le plus souvent en haut, ce
/// qui modifie durablement au milieu, ce qui détruit tout en bas et séparé.
/// Un « Restaurer » voisin de « Lire » finit par être cliqué par accident.
///
/// Les états déjà vrais sont **cochés** plutôt que proposés à la bascule :
/// « Favori » coché dit où l'on en est, là où « Retirer des favoris » oblige
/// à lire l'intitulé pour deviner l'état courant.
List<ContextMenuEntry> buildAnimeMenu(
  BuildContext context,
  WidgetRef ref, {
  required AnimeCard card,
  VoidCallback? onOpen,
  String? episodeId,
}) {
  final states = ref.read(menuStatesProvider).valueOrNull;
  final etat = states?[card.id];
  final reprise = ref
      .read(continueWatchingProvider)
      .valueOrNull
      ?.where((i) => i.animeId == card.id)
      .firstOrNull;
  final favori = etat?.isFavorite ?? false;
  final play = reprise?.episodeId ?? episodeId;
  final messenger = ScaffoldMessenger.maybeOf(context);

  Future<void> modifier(LibraryWrite write) async {
    final failure = (await write).errorOrNull;
    if (context.mounted && failure != null) {
      messenger?.showSnackBar(SnackBar(content: Text(failure.message)));
    }
  }

  Future<void> marquer({required bool vu}) async {
    // Ce menu s'ouvre aussi sur un **appui long**, pour les trackpads sans
    // clic droit, et il est monté sur toutes les affiches de l'application.
    // Sans garde-fou, une pression un peu trop tenue puis un clic suffisait
    // à basculer les 148 épisodes d'une série entière — écriture serveur
    // autoritaire, immédiate, que rien ne signalait et qu'il fallait ensuite
    // défaire à la main. Ce qui se répare épisode par épisode mérite qu'on
    // demande d'abord.
    final p = context.palette;
    final confirme = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        backgroundColor: p.surfaceHigh,
        shape: const RoundedRectangleBorder(borderRadius: Radii.rLg),
        title: Text(
          vu
              ? 'Marquer toute l\'œuvre vue ?'
              : 'Marquer toute l\'œuvre non vue ?',
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Text(
            'Tous les épisodes de « ${card.displayTitle} », toutes saisons '
            'confondues, passeront en ${vu ? 'vus' : 'non vus'} — y compris '
            'ceux que vous n\'avez jamais ouverts. La position de lecture de '
            'chacun repart à zéro.',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        ),
        actionsPadding: const EdgeInsets.all(Space.md),
        actions: [
          ClayButton(
            label: 'Annuler',
            variant: ClayVariant.ghost,
            onPressed: () => Navigator.pop(context, false),
          ),
          ClayButton(
            label: vu ? 'Tout marquer vu' : 'Tout marquer non vu',
            wrapLabel: true,
            icon: vu ? Icons.done_all_rounded : Icons.remove_done_rounded,
            variant: ClayVariant.primary,
            onPressed: () => Navigator.pop(context, true),
          ),
        ],
      ),
    );
    if (confirme != true || !context.mounted) return;

    final result = await ref
        .read(catalogRepositoryProvider)
        .setAnimeWatched(card.id, watched: vu);
    if (!context.mounted) return;
    result.when(
      ok: (changes) {
        // Le décompte plutôt qu'un « c'est fait » : marquer une série déjà
        // vue ne change rien, et le dire évite de recliquer en croyant que
        // le geste n'a pas pris.
        messenger?.showSnackBar(
          SnackBar(
            content: Text(
              changes == 0
                  ? 'Rien à changer : tout était déjà ${vu ? 'vu' : 'non vu'}.'
                  : '$changes épisode${changes > 1 ? 's' : ''} '
                        'marqué${changes > 1 ? 's' : ''} ${vu ? 'vu' : 'non vu'}'
                        '${changes > 1 ? 's' : ''}.',
            ),
          ),
        );
        ref.invalidate(animeDetailProvider(card.id));
      },
      err: (failure) =>
          messenger?.showSnackBar(SnackBar(content: Text(failure.message))),
    );
  }

  return [
    ContextMenuLabel(card.displayTitle),
    ContextMenuItem(
      label: reprise == null ? 'Lire' : 'Reprendre',
      icon: Icons.play_arrow_rounded,
      trailing: reprise?.label,
      onTap: () => play == null
          ? context.push('/catalog/${card.id}?autoplay=1', extra: card)
          : context.push('/player/$play?animeId=${card.id}'),
    ),
    if (onOpen != null ||
        GoRouter.maybeOf(context)?.state.uri.path != '/catalog/${card.id}')
      ContextMenuItem(
        label: 'Ouvrir la fiche',
        icon: Icons.info_outline_rounded,
        onTap: onOpen ?? () => context.push('/catalog/${card.id}', extra: card),
      ),
    const ContextMenuDivider(),
    ContextMenuItem(
      label: 'Favori',
      icon: favori ? Icons.favorite_rounded : Icons.favorite_border_rounded,
      checked: favori,
      enabled: states != null,
      onTap: () => modifier(ref.read(toggleFavoriteProvider)(card.id)),
    ),
    ContextMenuItem(
      label: 'Statut de suivi',
      enabled: states != null,
      icon: Icons.bookmark_outline_rounded,
      trailing: etat == null ? null : _statutLabel[etat.status],
      children: [
        for (final entree in _statutLabel.entries)
          ContextMenuItem(
            label: entree.value,
            checked: etat?.status == entree.key,
            onTap: () =>
                modifier(ref.read(setWatchStatusProvider)(card.id, entree.key)),
          ),
      ],
    ),
    const ContextMenuDivider(),
    ContextMenuItem(
      label: 'Tout marquer comme vu',
      icon: Icons.done_all_rounded,
      onTap: () => marquer(vu: true),
    ),
    ContextMenuItem(
      label: 'Tout marquer comme non vu',
      icon: Icons.remove_done_rounded,
      onTap: () => marquer(vu: false),
    ),
    const ContextMenuDivider(),
    ContextMenuItem(
      label: 'Modifier les métadonnées…',
      icon: Icons.edit_outlined,
      onTap: () => showMetadataEditor(context, ref, card: card),
    ),
    ContextMenuItem(
      label: 'Changer les images…',
      icon: Icons.image_outlined,
      onTap: () => showArtworkPicker(context, ref, card: card),
    ),
    const ContextMenuDivider(),
    ContextMenuItem(
      label: 'Copier le titre',
      icon: Icons.copy_rounded,
      onTap: () => Clipboard.setData(ClipboardData(text: card.displayTitle)),
    ),
    ContextMenuItem(
      label: 'Copier l\'identifiant',
      icon: Icons.tag_rounded,
      onTap: () => Clipboard.setData(ClipboardData(text: card.id)),
    ),
    const ContextMenuDivider(),
    ContextMenuItem(
      label: 'Restaurer la fiche d\'origine',
      icon: Icons.restore_rounded,
      destructive: true,
      onTap: () async {
        if (!await confirmRestore(
              context,
              title: card.displayTitle,
              episode: false,
            ) ||
            !context.mounted) {
          return;
        }
        final result = await ref.read(editDetailProvider)(
          card.id,
          (repo) => repo.clearAnimeOverride(card.id),
        );
        if (!context.mounted) return;
        result.when(
          ok: (_) {
            messenger?.showSnackBar(
              const SnackBar(content: Text('Fiche restaurée.')),
            );
          },
          err: (failure) =>
              messenger?.showSnackBar(SnackBar(content: Text(failure.message))),
        );
      },
    ),
  ];
}

const _statutLabel = {
  WatchStatus.watching: 'En cours',
  WatchStatus.planToWatch: 'À voir',
  WatchStatus.completed: 'Terminé',
  WatchStatus.onHold: 'En pause',
  WatchStatus.dropped: 'Abandonné',
};

/// Enveloppe une vignette pour lui donner le menu d'œuvre.
///
/// Un widget dédié plutôt qu'un appel direct à [ContextMenuRegion] : le menu
/// se construit **à l'ouverture**, avec l'état du moment. Un rail d'accueil
/// reste affiché des minutes entières ; un menu figé à la construction
/// afficherait « Favori » décoché sur une œuvre qu'on vient d'aimer.
class AnimeContextMenu extends ConsumerWidget {
  const AnimeContextMenu({
    super.key,
    required this.card,
    required this.child,
    this.onOpen,
    this.episodeId,
  });

  final AnimeCard card;
  final Widget child;
  final VoidCallback? onOpen;
  final String? episodeId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen(menuStatesProvider, (_, _) {});
    return ContextMenuRegion(
      entriesBuilder: () => buildAnimeMenu(
        context,
        ref,
        card: card,
        onOpen: onOpen,
        episodeId: episodeId,
      ),
      child: child,
    );
  }
}
