import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../taste/taste_screen.dart';
import 'onboarding_controller.dart';

const _languages = {'vostfr': 'VOSTFR en priorité', 'vf': 'VF en priorité'};
const _resolutions = ['2160p', '1080p', '720p', '480p'];

/// Langue, qualité, données, goûts.
const _stepCount = 4;

class _OnboardingScaffold extends StatelessWidget {
  const _OnboardingScaffold({
    required this.step,
    required this.title,
    required this.subtitle,
    required this.child,
    required this.onNext,
    this.onSkip,
    this.nextLabel = 'Continuer',
    this.showActions = true,
  });

  final int step;
  final String title;
  final String subtitle;
  final Widget child;
  final VoidCallback? onNext;
  final VoidCallback? onSkip;
  final String nextLabel;

  /// Une étape qui porte déjà ses propres commandes met ceci à faux — deux
  /// boutons « continuer » superposés ne diraient pas lequel enregistre.
  final bool showActions;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: List.generate(_stepCount, (i) {
                      return Expanded(
                        child: Container(
                          margin: const EdgeInsets.symmetric(horizontal: 4),
                          height: 4,
                          decoration: BoxDecoration(
                            color: i <= step
                                ? Theme.of(context).colorScheme.primary
                                : Theme.of(context)
                                      .colorScheme
                                      .surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      );
                    }),
                  ),
                  const SizedBox(height: 32),
                  Text(title, style: Theme.of(context).textTheme.headlineSmall),
                  const SizedBox(height: 8),
                  Text(subtitle, style: Theme.of(context).textTheme.bodyMedium),
                  const SizedBox(height: 24),
                  child,
                  if (showActions) ...[
                    const SizedBox(height: 32),
                    FilledButton(onPressed: onNext, child: Text(nextLabel)),
                    if (onSkip != null) ...[
                      const SizedBox(height: 8),
                      TextButton(
                        onPressed: onSkip,
                        child: const Text('Passer'),
                      ),
                    ],
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class OnboardingLanguageScreen extends ConsumerWidget {
  const OnboardingLanguageScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selection = ref.watch(onboardingControllerProvider);
    final controller = ref.read(onboardingControllerProvider.notifier);

    return _OnboardingScaffold(
      step: 0,
      title: 'Quelle version préférez-vous ?',
      subtitle: 'Si elle manque, Nyanim choisit l’autre version. Modifiable dans Paramètres → Lecture.',
      onNext: () => context.go('/onboarding/quality'),
      onSkip: () => context.go('/onboarding/quality'),
      child: RadioGroup<String>(
        groupValue: selection.preferredLangs.firstOrNull ?? 'vostfr',
        onChanged: (value) {
          if (value != null) controller.setLangs([value]);
        },
        child: Column(
          children: [
            for (final entry in _languages.entries)
              RadioListTile<String>(value: entry.key, title: Text(entry.value)),
          ],
        ),
      ),
    );
  }
}

class OnboardingQualityScreen extends ConsumerWidget {
  const OnboardingQualityScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selection = ref.watch(onboardingControllerProvider);
    final controller = ref.read(onboardingControllerProvider.notifier);

    return _OnboardingScaffold(
      step: 1,
      title: 'Quelle qualité vidéo ?',
      subtitle:
          'Nyanim choisira la meilleure source disponible dans cette liste.',
      onNext: () => context.go('/onboarding/data-saver'),
      onSkip: () => context.go('/onboarding/data-saver'),
      child: Column(
        children: _resolutions.map((res) {
          final selected = selection.preferredResolutions.contains(res);
          return CheckboxListTile(
            value: selected,
            title: Text(res),
            onChanged: (checked) {
              final next = [...selection.preferredResolutions];
              if (checked == true && !next.contains(res)) {
                next.add(res);
              } else {
                next.remove(res);
              }
              if (next.isNotEmpty) controller.setResolutions(next);
            },
          );
        }).toList(),
      ),
    );
  }
}

class OnboardingDataSaverScreen extends ConsumerWidget {
  const OnboardingDataSaverScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selection = ref.watch(onboardingControllerProvider);
    final controller = ref.read(onboardingControllerProvider.notifier);

    ref.listen(onboardingControllerProvider, (previous, next) {
      // Les préférences de lecture enregistrées, on enchaîne sur les goûts :
      // c'est la seule étape qui alimente les recommandations, et la poser
      // maintenant évite un accueil générique à la première ouverture.
      if (next.done) context.go('/onboarding/taste');
    });

    return _OnboardingScaffold(
      step: 2,
      title: 'Économiser les données ?',
      subtitle: 'Privilégie les sources plus légères. Vous pourrez changer ce choix dans Paramètres → Lecture.',
      nextLabel: selection.submitting ? 'Enregistrement…' : 'Continuer',
      onNext: selection.submitting ? null : controller.submit,
      child: Column(
        children: [
          SwitchListTile(
            value: selection.dataSaver,
            title: const Text('Mode économie de données'),
            onChanged: selection.submitting ? null : controller.setDataSaver,
          ),
          if (selection.error != null) ...[
            const SizedBox(height: 12),
            Text(
              selection.error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
        ],
      ),
    );
  }
}

/// Dernière étape : les œuvres de référence.
///
/// Placée en fin de parcours, après les réglages de lecture : c'est la plus
/// engageante des quatre, et la poser en premier ferait abandonner ceux qui
/// veulent juste entrer dans l'application. Elle reste sautable — le profil
/// se complète alors depuis les paramètres, ou tout seul par l'historique.
class OnboardingTasteScreen extends ConsumerWidget {
  const OnboardingTasteScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return _OnboardingScaffold(
      step: 3,
      title: 'Qu\'est-ce que vous aimez ?',
      subtitle:
          'Citez jusqu\'à cinq œuvres que vous adorez. L\'accueil et les '
          'recommandations se règlent dessus.',
      onNext: () {},
      onSkip: () => context.go('/home'),
      showActions: false,
      child: TasteScreen(
        submitLabel: 'Terminer',
        onDone: () => context.go('/home'),
        onSkip: () => context.go('/home'),
      ),
    );
  }
}
