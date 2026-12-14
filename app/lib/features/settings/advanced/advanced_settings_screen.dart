import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/di/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/app_shell.dart';
import '../../../shared/widgets/clay/clay_button.dart';
import '../../../shared/widgets/spatial/ambient_backdrop.dart';
import '../playback_cache.dart';

class AdvancedSettingsScreen extends StatelessWidget {
  const AdvancedSettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final theme = Theme.of(context).textTheme;
    final compact = MediaQuery.sizeOf(context).width < 600;
    final gutter = compact ? Space.md : Space.gutter;

    return AmbientBackdrop(
      tone: p.brand,
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          gutter,
          AppShell.topInset + Space.lg,
          gutter,
          Space.xxxl,
        ),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 840),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ClayButton(
                  label: 'Paramètres',
                  icon: Icons.arrow_back_rounded,
                  variant: ClayVariant.ghost,
                  dense: true,
                  wrapLabel: true,
                  onPressed: () => context.canPop()
                      ? context.pop()
                      : context.go('/settings'),
                ),
                const SizedBox(height: Space.md),
                Text(
                  'Réglages avancés',
                  style: compact ? theme.headlineMedium : theme.displaySmall,
                ),
                const SizedBox(height: Space.lg),
                ClayButton(
                  label: 'Sources et extensions',
                  icon: Icons.extension_outlined,
                  wrapLabel: true,
                  onPressed: () => context.push('/settings/sources'),
                ),
                const SizedBox(height: Space.xxl),
                Divider(color: p.hairline),
                const SizedBox(height: Space.lg),
                Text('Lecture', style: theme.headlineSmall),
                const SizedBox(height: Space.xs),
                Text(
                  'Rétablissez les réglages de lecture par défaut sur cet appareil. Vos sources et votre progression seront conservées.',
                  style: theme.bodyMedium,
                ),
                const SizedBox(height: Space.md),
                const _ResetPreferencesButton(),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ResetPreferencesButton extends ConsumerStatefulWidget {
  const _ResetPreferencesButton();

  @override
  ConsumerState<_ResetPreferencesButton> createState() =>
      _ResetPreferencesButtonState();
}

class _ResetPreferencesButtonState
    extends ConsumerState<_ResetPreferencesButton> {
  bool _pending = false;

  Future<void> _confirmReset() async {
    final repository = ref.read(settingsRepositoryProvider);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        insetPadding: const EdgeInsets.all(Space.md),
        title: const Text('Réinitialiser les préférences de lecture ?'),
        content: const Text(
          'Les réglages de langue, qualité, codecs, taille de fichier et économie de données de ce profil reprendront leurs valeurs par défaut sur cet appareil.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Confirmer la réinitialisation'),
          ),
        ],
      ),
    );
    if (confirmed != true ||
        !mounted ||
        _pending ||
        !identical(repository, ref.read(settingsRepositoryProvider))) {
      return;
    }
    setState(() => _pending = true);
    final cache = ref.read(playbackCacheProvider);
    final result = await repository.resetPreferences();
    if (result.isOk) cache.saved(null);
    if (!mounted) return;
    setState(() => _pending = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          result.errorOrNull?.message ??
              'Préférences de lecture réinitialisées.',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ClayButton(
    label: _pending ? 'Réinitialisation…' : 'Réinitialiser',
    icon: Icons.restore_rounded,
    variant: ClayVariant.danger,
    wrapLabel: true,
    onPressed: _pending ? null : _confirmReset,
  );
}
