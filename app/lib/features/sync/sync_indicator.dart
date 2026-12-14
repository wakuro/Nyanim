import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import 'sync_scheduler.dart';
import 'sync_status.dart';

extension on AsyncValue<SyncStatus> {
  String get label => switch (this) {
    AsyncData(:final value) => value.label,
    AsyncError() => 'État de la synchronisation indisponible',
    _ => 'Vérification des modifications en attente…',
  };
}

/// Même commande au clavier, au toucher et à la souris. L’état reste consultable
/// sans survol et suit la file pendant que la boîte de dialogue est ouverte.
class SyncIndicator extends ConsumerWidget {
  const SyncIndicator({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final state = ref.watch(syncStatusProvider);
    final health = state.asData?.value.health;
    final alert =
        state.hasError ||
        health == SyncHealth.unavailable ||
        health == SyncHealth.stalled;
    final icon = switch (health) {
      SyncHealth.idle => Icons.cloud_outlined,
      SyncHealth.sending => Icons.cloud_upload_outlined,
      SyncHealth.stalled => Icons.sync_problem_rounded,
      SyncHealth.unavailable => Icons.cloud_off_outlined,
      null =>
        state.hasError
            ? Icons.cloud_off_outlined
            : Icons.hourglass_empty_rounded,
    };

    return Tooltip(
      message: state.label,
      excludeFromSemantics: true,
      child: IconButton(
        style:
            IconButton.styleFrom(
              minimumSize: const Size.square(44),
              visualDensity: VisualDensity.standard,
              foregroundColor: alert && p.isDark
                  ? p.swarmFair
                  : (alert ? p.danger : p.textMid),
              backgroundColor: p.surfaceSunken,
            ).copyWith(
              side: WidgetStateProperty.resolveWith(
                (states) => states.contains(WidgetState.focused)
                    ? BorderSide(
                        width: 2,
                        color: Theme.of(context).colorScheme.primary,
                      )
                    : BorderSide.none,
              ),
            ),
        icon: Semantics(
          label: state.label,
          liveRegion: alert,
          child: Icon(icon, size: 22),
        ),
        onPressed: () => showSyncDialog(context),
      ),
    );
  }
}

Future<void> showSyncDialog(BuildContext context) => showDialog<void>(
  context: context,
  animationStyle: Motion.dialog(context),
  builder: (_) => const _SyncDialog(),
);

class _SyncDialog extends ConsumerStatefulWidget {
  const _SyncDialog();

  @override
  ConsumerState<_SyncDialog> createState() => _SyncDialogState();
}

class _SyncDialogState extends ConsumerState<_SyncDialog> {
  bool _retrying = false;

  Future<void> _retry() async {
    if (_retrying) return;
    setState(() => _retrying = true);
    try {
      // Une erreur de lecture impose de réabonner la vue à la file locale.
      if (ref.read(syncStatusProvider).hasError) {
        ref.invalidate(syncStatusProvider);
      }
      // L’ordonnanceur rejoint le tour automatique s’il est déjà en cours.
      await ref.read(syncSchedulerProvider).maintenant();
    } finally {
      if (mounted) setState(() => _retrying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(syncStatusProvider);
    return AlertDialog(
      scrollable: true,
      insetPadding: const EdgeInsets.all(Space.md),
      title: const Text('Synchronisation'),
      content: Semantics(liveRegion: true, child: Text(state.label)),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Fermer'),
        ),
        if (_retrying ||
            state.hasError ||
            state.asData?.value.isHealthy == false)
          TextButton(
            onPressed: _retrying ? null : _retry,
            child: Text(_retrying ? 'Nouvelle tentative…' : 'Réessayer'),
          ),
      ],
    );
  }
}

/// Une lecture en erreur ou inachevée ne vaut pas une file vide.
Future<bool> confirmPendingLogout(
  BuildContext context,
  SyncStatus? status,
) async {
  final detail = status == null
      ? 'Impossible de vérifier si des modifications sont en attente.'
      : '${status.pendingLabel}.';
  return await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          insetPadding: const EdgeInsets.all(Space.md),
          title: const Text('Se déconnecter ?'),
          content: Text(
            '$detail\n\nLes modifications en attente restent sur cet appareil. '
            'Elles seront envoyées à votre prochaine connexion au même compte.',
          ),
          actions: [
            TextButton(
              autofocus: true,
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Annuler'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Se déconnecter'),
            ),
          ],
        ),
      ) ??
      false;
}
