import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_theme.dart';
import '../../shared/widgets/app_shell.dart';
import '../../shared/widgets/clay/clay_button.dart';
import 'taste_screen.dart';

/// « Mes goûts », depuis les paramètres.
///
/// Le même écran que la dernière étape de l'onboarding, dans la coquille de
/// l'application : c'est un réglage qu'on revient ajuster, pas un passage
/// obligé. Ceux qui ont sauté l'étape à l'inscription le trouvent ici.
class TasteSettingsScreen extends ConsumerWidget {
  const TasteSettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final compact = MediaQuery.sizeOf(context).width < 600;
    final gutter = compact ? Space.md : Space.gutter;

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        gutter,
        AppShell.topInset + Space.lg,
        gutter,
        Space.xxxl,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: ClayButton(
                  label: 'Paramètres',
                  icon: Icons.arrow_back_rounded,
                  variant: ClayVariant.ghost,
                  dense: true,
                  wrapLabel: true,
                  onPressed: () => context.canPop()
                      ? context.pop()
                      : context.go('/settings'),
                ),
              ),
              const SizedBox(height: Space.md),
              Text(
                'Mes goûts',
                style: compact
                    ? theme.textTheme.headlineMedium
                    : theme.textTheme.displaySmall,
              ),
              const SizedBox(height: Space.xs),
              Text(
                'Les œuvres citées ici règlent le carrousel de l\'accueil et '
                'l\'ordre des rangées. Ce que vous rejetez sert à écarter ce '
                'qui y ressemble.',
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: Space.xl),
              const TasteScreen(),
            ],
          ),
        ),
      ),
    );
  }
}
