import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../domain/entities/anime.dart';
import '../../shared/widgets/clay/clay_button.dart';
import '../../shared/widgets/clay/clay_chip.dart';
import '../../shared/widgets/clay/clay_field.dart';
import '../../shared/widgets/clay/clay_surface.dart';
import '../../shared/widgets/media/smart_image.dart';
import 'taste_controller.dart';

/// Le choix des œuvres de référence.
///
/// On demande des repères, pas une note : « ça, j'adore » se dit sans
/// hésiter, alors qu'une échelle sur dix invite à une précision que personne
/// n'applique de la même façon d'une œuvre à l'autre — et le profil en
/// deviendrait plus bruyant qu'exact.
///
/// Les œuvres rejetées restent facultatives, et l'écran le dit. En exiger
/// serait transformer une mise en route en corvée, alors que les seuls
/// « j'aime » suffisent déjà à orienter les recommandations.
class TasteScreen extends ConsumerWidget {
  const TasteScreen({super.key, this.onDone, this.onSkip, this.submitLabel});

  /// Appelé après un enregistrement réussi. Dans l'onboarding il enchaîne sur
  /// l'accueil ; depuis les paramètres il referme l'écran.
  final VoidCallback? onDone;
  final VoidCallback? onSkip;
  final String? submitLabel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final state = ref.watch(tasteControllerProvider);
    final controller = ref.read(tasteControllerProvider.notifier);

    ref.listen(tasteControllerProvider, (previous, next) {
      if (next.saved && previous?.saved != true) onDone?.call();
    });

    if (state.loading) {
      return const Center(child: CircularProgressIndicator());
    }

    final onboarding = onSkip != null;
    if (!onboarding && state.loadError != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Impossible de charger vos goûts. ${state.loadError}',
            style: Theme.of(context).textTheme.bodyMedium
                ?.copyWith(color: p.danger),
          ),
          const SizedBox(height: Space.md),
          ClayButton(
            label: 'Réessayer',
            icon: Icons.refresh_rounded,
            wrapLabel: true,
            onPressed: () => ref.invalidate(tasteControllerProvider),
          ),
        ],
      );
    }
    final canSubmit = onboarding ? state.canSubmitOnboarding : state.canSubmit;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        ClayTextField(
          label: 'Chercher une œuvre',
          icon: Icons.search_rounded,
          hintText: 'Titre d\'un anime que vous avez vu',
          onChanged: controller.search,
        ),
        const SizedBox(height: Space.md),

        if (state.searching)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: Space.md),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (state.results.isNotEmpty)
          _Results(
            results: state.results,
            state: state,
            onPick: controller.pick,
          )
        else if (state.query.trim().length >= 2)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: Space.md),
            child: Text(
              'Aucune œuvre à ce nom.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),

        const SizedBox(height: Space.md),
        _Bucket(
          title: 'J\'adore',
          hint: 'Cinq au maximum — c\'est ce qui guide les recommandations.',
          cards: state.loved,
          tone: p.accentSoft,
          onRemove: (card) => controller.toggle(card, loveIt: true),
        ),
        const SizedBox(height: Space.md),
        _Bucket(
          title: 'Pas pour moi',
          hint: 'Facultatif — sert à écarter ce qui y ressemble.',
          cards: state.disliked,
          tone: p.danger,
          onRemove: (card) => controller.toggle(card, loveIt: false),
        ),

        if (state.error != null) ...[
          const SizedBox(height: Space.md),
          Text(
            state.error!,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: p.danger),
          ),
        ],

        const SizedBox(height: Space.lg),
        if (state.conflict)
          ClayButton(
            label: 'Recharger mes goûts et abandonner le brouillon',
            icon: Icons.refresh_rounded,
            wrapLabel: true,
            onPressed: () => ref.invalidate(tasteControllerProvider),
          )
        else
          ClayButton(
            label: state.saving
                ? 'Enregistrement…'
                : (submitLabel ?? 'Enregistrer mes goûts'),
            icon: Icons.check_rounded,
            variant: ClayVariant.primary,
            expand: true,
            wrapLabel: true,
            onPressed: canSubmit
                ? () => controller.submit(onboarding: onboarding)
                : null,
          ),
        if (onSkip != null) ...[
          const SizedBox(height: Space.xs),
          ClayButton(
            label: 'Plus tard',
            variant: ClayVariant.ghost,
            expand: true,
            onPressed: state.saving ? null : onSkip,
          ),
        ],
      ],
    );
  }
}

/// Résultats de recherche : chaque ligne propose les deux gestes.
///
/// Deux boutons plutôt qu'un mode global à basculer : un mode se perd de vue,
/// et l'on classe alors dans le mauvais camp sans s'en apercevoir.
class _Results extends StatelessWidget {
  const _Results({
    required this.results,
    required this.state,
    required this.onPick,
  });

  final List<TasteSuggestion> results;
  final TasteState state;
  final void Function(TasteSuggestion suggestion, {required bool loveIt})
  onPick;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;

    return ClaySurface(
      relief: ClayRelief.flat,
      depth: Depth.content,
      color: p.surface.withValues(alpha: 0.6),
      borderRadius: Radii.rMd,
      padding: const EdgeInsets.all(Space.xs),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 260),
        child: ListView.separated(
          shrinkWrap: true,
          itemCount: results.length,
          separatorBuilder: (_, __) => const SizedBox(height: Space.xxs),
          itemBuilder: (context, i) {
            final suggestion = results[i];
            final id = suggestion.animeId;
            final loved = id != null && state.loved.any((a) => a.id == id);
            final disliked =
                id != null && state.disliked.any((a) => a.id == id);
            final busy = state.resolving == suggestion.key;

            return Row(
              children: [
                ClipRRect(
                  borderRadius: Radii.rXs,
                  child: SizedBox(
                    width: 34,
                    height: 48,
                    child: SmartImage(url: suggestion.coverImageUrl),
                  ),
                ),
                const SizedBox(width: Space.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        suggestion.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      if (suggestion.year != null)
                        Text(
                          '${suggestion.year}',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                    ],
                  ),
                ),
                if (busy)
                  // L'import dure le temps d'un aller-retour : sans ce
                  // repère, la ligne paraîtrait inerte et l'on cliquerait
                  // une seconde fois.
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: Space.sm),
                    child: SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                else ...[
                  IconButton(
                    tooltip: loved ? 'Retirer des favoris' : 'J\'adore',
                    onPressed: () => onPick(suggestion, loveIt: true),
                    icon: Icon(
                      loved
                          ? Icons.favorite_rounded
                          : Icons.favorite_border_rounded,
                      color: loved ? p.accentSoft : p.textLow,
                      size: 20,
                    ),
                  ),
                  IconButton(
                    tooltip: disliked ? 'Ne plus rejeter' : 'Pas pour moi',
                    onPressed: () => onPick(suggestion, loveIt: false),
                    icon: Icon(
                      disliked
                          ? Icons.thumb_down_rounded
                          : Icons.thumb_down_off_alt_rounded,
                      color: disliked ? p.danger : p.textLow,
                      size: 20,
                    ),
                  ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}

class _Bucket extends StatelessWidget {
  const _Bucket({
    required this.title,
    required this.hint,
    required this.cards,
    required this.tone,
    required this.onRemove,
  });

  final String title;
  final String hint;
  final List<AnimeCard> cards;
  final Color tone;
  final void Function(AnimeCard card) onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: Space.xs,
          runSpacing: Space.xxs,
          children: [
            Text(title, style: theme.textTheme.titleSmall),
            ClayBadge(label: '${cards.length}/$kTasteMaxPerSide', tone: tone),
          ],
        ),
        const SizedBox(height: 2),
        Text(hint, style: theme.textTheme.bodySmall),
        const SizedBox(height: Space.xs),
        if (cards.isEmpty)
          Text('—', style: theme.textTheme.bodySmall)
        else
          Wrap(
            spacing: Space.xs,
            runSpacing: Space.xs,
            children: [
              for (final card in cards)
                InputChip(
                  label: Text(
                    card.displayTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onDeleted: () => onRemove(card),
                ),
            ],
          ),
      ],
    );
  }
}
