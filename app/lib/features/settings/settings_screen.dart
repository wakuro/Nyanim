import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/di/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/appearance_controller.dart';
import '../../shared/widgets/app_shell.dart';
import '../../shared/widgets/clay/clay_surface.dart';
import '../../shared/widgets/spatial/ambient_backdrop.dart';
import '../sync/sync_indicator.dart';
import 'appearance_options.dart';
import 'playback_cache.dart';
import 'playback_settings_dialog.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

enum _Section {
  appearance('Apparence', Icons.palette_outlined),
  home('Accueil', Icons.view_carousel_outlined),
  accessibility('Accessibilité', Icons.accessibility_new_rounded),
  account('Profil et synchronisation', Icons.person_outline_rounded);

  const _Section(this.label, this.icon);
  final String label;
  final IconData icon;
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  final _anchors = {
    for (final section in _Section.values)
      section: FocusNode(debugLabel: section.label),
  };
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    if (ref.read(authStateProvider)) {
      unawaited(ref.read(playbackCacheProvider).preload());
    }
  }

  @override
  void dispose() {
    for (final node in _anchors.values) {
      node.dispose();
    }
    _scroll.dispose();
    super.dispose();
  }

  void _jump(_Section section) {
    final anchor = _anchors[section]!;
    anchor.traversalDescendants.firstOrNull?.requestFocus();
    Scrollable.ensureVisible(
      anchor.context!,
      duration:
          MediaQuery.disableAnimationsOf(context) ||
              MediaQuery.accessibleNavigationOf(context)
          ? Duration.zero
          : Motion.instant,
      curve: Motion.standard,
    );
  }

  Future<void> _playback() async {
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      animationStyle: Motion.dialog(context),
      builder: (_) => const PlaybackSettingsDialog(),
    );
    if (saved == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Préférences de lecture enregistrées.')),
      );
    }
  }

  Future<void> _save(Future<bool> result) async {
    if (!await result && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Impossible de mémoriser ce réglage sur cet appareil.'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final guest = ref.watch(localOnlyProvider);
    final controller = ref.watch(appearanceControllerProvider);
    final text = Theme.of(context).textTheme;
    final width = MediaQuery.sizeOf(context).width;
    final largeText = MediaQuery.textScalerOf(context).scale(16) > 20;
    final wide = width >= 980 && !largeText;
    final gutter = width < 600 ? Space.md : Space.xl;
    final heading = Semantics(
      header: true,
      child: Text(
        'Paramètres',
        style: largeText && width < 500
            ? text.headlineSmall
            : text.displaySmall,
      ),
    );

    final shortcuts = [
      _Link(
        icon: Icons.play_circle_outline_rounded,
        title: 'Lecture',
        detail: 'Langues, qualité vidéo et économie de données',
        onTap: _playback,
      ),
      _Link(
        icon: Icons.favorite_border_rounded,
        title: 'Mes goûts',
        detail: 'Personnaliser les recommandations',
        onTap: () => context.push('/settings/taste'),
      ),
      _Link(
        icon: Icons.extension_outlined,
        title: 'Sources et extensions',
        detail: 'Ajouter, configurer et classer les sources',
        onTap: () => context.push('/settings/sources'),
      ),
      _Link(
        icon: Icons.tune_rounded,
        title: 'Réglages avancés',
        detail: 'Réinitialiser les préférences de lecture',
        onTap: () => context.push('/settings/advanced'),
      ),
    ];

    final content = SingleChildScrollView(
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(Space.xxs, 0, Space.xs, Space.xxxl),
      child: ValueListenableBuilder(
        valueListenable: controller,
        builder: (context, appearance, _) {
          final reduced =
              appearance.reduceMotion ||
              MediaQuery.disableAnimationsOf(context) ||
              MediaQuery.accessibleNavigationOf(context);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!wide) ...[heading, const SizedBox(height: Space.lg)],
              _Group(
                anchor: _anchors[_Section.appearance]!,
                section: _Section.appearance,
                child: AppearanceOptions(
                  appearance: appearance,
                  onMode: (mode) => _save(controller.select(mode: mode)),
                  onColor: (color) => _save(controller.select(palette: color)),
                  onIcon: (color) => _save(
                    controller.select(
                      iconPalette: color,
                      followTheme: color == null,
                    ),
                  ),
                ),
              ),
              _Group(
                anchor: _anchors[_Section.home]!,
                section: _Section.home,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _Toggle(
                      title: 'Défilement automatique',
                      detail: reduced
                          ? 'En pause pour respecter les réglages d’accessibilité.'
                          : 'Faire défiler les œuvres à la une sur cet appareil.',
                      value: appearance.autoRotate && !reduced,
                      onChanged: reduced
                          ? null
                          : (v) => _save(controller.select(autoRotate: v)),
                    ),
                    if (appearance.autoRotate && !reduced) ...[
                      const SizedBox(height: Space.sm),
                      Text('Durée par œuvre', style: text.titleSmall),
                      const SizedBox(height: Space.xs),
                      Wrap(
                        spacing: Space.xs,
                        runSpacing: Space.xs,
                        children: [
                          for (final duration in carouselIntervals)
                            ChoiceChip(
                              label: Text('${duration.inSeconds} s'),
                              selected: appearance.interval == duration,
                              visualDensity: VisualDensity.standard,
                              onSelected: (_) =>
                                  _save(controller.select(interval: duration)),
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              _Group(
                anchor: _anchors[_Section.accessibility]!,
                section: _Section.accessibility,
                child: _Toggle(
                  title: 'Réduire les animations',
                  detail: 'Limiter les transitions, les effets de profondeur et le défilement automatique. Le réglage du système reste prioritaire.',
                  value: appearance.reduceMotion,
                  onChanged: (v) => _save(controller.select(reduceMotion: v)),
                ),
              ),
              _Group(
                anchor: _anchors[_Section.account]!,
                section: _Section.account,
                child: Column(
                  children: [
                    if (!wide)
                      for (final shortcut in shortcuts) ...[
                        shortcut,
                        const Divider(height: Space.md),
                      ],
                    _Link(
                      icon: Icons.account_circle_outlined,
                      title: 'Mon profil',
                      detail: guest
                          ? 'Historique et statistiques sur cet appareil en mode invité'
                          : 'Historique et statistiques de visionnage',
                      onTap: () => AppShell.navigate(context, '/profile'),
                    ),
                    if (!guest) ...[
                      const Divider(height: Space.md),
                      _Link(
                        icon: Icons.cloud_outlined,
                        title: 'Synchronisation',
                        detail: 'Vérifier les modifications en attente',
                        onTap: () => showSyncDialog(context),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );

    return AmbientBackdrop(
      tone: context.palette.brand,
      child: Material(
        type: MaterialType.transparency,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            gutter,
            AppShell.topInset,
            gutter - Space.xs,
            0,
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: wide ? 1152 : 780),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (wide) ...[
                    SizedBox(
                      width: 284,
                      child: SingleChildScrollView(
                        primary: false,
                        padding: const EdgeInsets.only(
                          right: Space.sm,
                          bottom: Space.xl,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            heading,
                            const SizedBox(height: Space.xl),
                            Text('Sur cet appareil', style: text.titleSmall),
                            const SizedBox(height: Space.xs),
                            for (final section in _Section.values.where(
                              (s) => s != _Section.account,
                            ))
                              _Link(
                                icon: section.icon,
                                title: section.label,
                                onTap: () => _jump(section),
                                anchor: true,
                              ),
                            const Divider(height: Space.xl),
                            Text('Raccourcis', style: text.titleSmall),
                            const SizedBox(height: Space.xs),
                            ...shortcuts,
                            _Link(
                              icon: _Section.account.icon,
                              title: 'Profil et synchronisation',
                              onTap: () => _jump(_Section.account),
                              anchor: true,
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: Space.xl),
                  ],
                  Expanded(child: content),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Group extends StatelessWidget {
  const _Group({
    required this.anchor,
    required this.section,
    required this.child,
  });
  final FocusNode anchor;
  final _Section section;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final narrow = MediaQuery.sizeOf(context).width < 600;
    return Focus(
      focusNode: anchor,
      skipTraversal: true,
      child: Padding(
        padding: const EdgeInsets.only(top: Space.xxs, bottom: Space.lg),
        child: ClaySurface(
          depth: Depth.content,
          intensity: .55,
          border: Border.all(color: context.palette.hairline),
          color: context.palette.surface,
          padding: EdgeInsets.all(narrow ? Space.sm : Space.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                header: true,
                child: Row(
                  children: [
                    if (!narrow) ...[
                      Icon(
                        section.icon,
                        color: theme.colorScheme.primary,
                        size: 24,
                      ),
                      const SizedBox(width: Space.sm),
                    ],
                    Expanded(
                      child: Text(
                        section.label,
                        style: narrow
                            ? theme.textTheme.titleMedium
                            : theme.textTheme.headlineSmall,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: Space.md),
              Material(type: MaterialType.transparency, child: child),
            ],
          ),
        ),
      ),
    );
  }
}

class _Link extends StatelessWidget {
  const _Link({
    required this.icon,
    required this.title,
    required this.onTap,
    this.detail,
    this.anchor = false,
  });
  final IconData icon;
  final String title;
  final String? detail;
  final VoidCallback onTap;
  final bool anchor;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final text = Theme.of(context).textTheme;
    return TextButton(
      onPressed: onTap,
      style: TextButton.styleFrom(
        alignment: Alignment.centerLeft,
        foregroundColor: p.textHigh,
        minimumSize: const Size(0, 48),
        visualDensity: VisualDensity.standard,
        padding: const EdgeInsets.symmetric(
          horizontal: Space.xs,
          vertical: Space.sm,
        ),
        shape: const RoundedRectangleBorder(borderRadius: Radii.rSm),
      ),
      child: Row(
        children: [
          if (MediaQuery.sizeOf(context).width >= 420) ...[
            Icon(icon, size: 22, color: Theme.of(context).colorScheme.primary),
            const SizedBox(width: Space.sm),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: text.titleSmall),
                if (detail != null) ...[
                  const SizedBox(height: Space.xxs),
                  Text(detail!, style: text.bodyMedium),
                ],
              ],
            ),
          ),
          const SizedBox(width: Space.xs),
          Icon(
            anchor
                ? Icons.keyboard_double_arrow_right_rounded
                : Icons.chevron_right_rounded,
            size: 18,
            color: p.textMid,
          ),
        ],
      ),
    );
  }
}

class _Toggle extends StatelessWidget {
  const _Toggle({
    required this.title,
    required this.detail,
    required this.value,
    required this.onChanged,
  });
  final String title;
  final String detail;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return MergeSemantics(
      child: InkWell(
        onTap: onChanged == null ? null : () => onChanged!(!value),
        borderRadius: Radii.rSm,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(child: Text(title, style: text.titleMedium)),
                const SizedBox(width: Space.xs),
                ExcludeFocus(
                  child: Switch(
                    value: value,
                    onChanged: onChanged,
                    inactiveThumbColor: context.palette.textMid,
                  ),
                ),
              ],
            ),
            Text(detail, style: text.bodyMedium),
          ],
        ),
      ),
    );
  }
}
