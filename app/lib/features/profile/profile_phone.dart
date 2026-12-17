part of 'profile_screen.dart';

class _PhoneIdentity extends ConsumerWidget {
  const _PhoneIdentity({
    required this.guest,
    required this.pseudo,
    required this.avatar,
    required this.decor,
  });
  final bool guest;
  final String pseudo;
  final String? avatar;
  final String? decor;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final text = Theme.of(context).textTheme;
    final narrow =
        MediaQuery.sizeOf(context).width < 360 ||
        MediaQuery.textScalerOf(context).scale(14) > 18;
    final landscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;
    final style = IconButton.styleFrom(
      backgroundColor: p.onAccent.withValues(alpha: .72),
      foregroundColor: Colors.white,
    );
    return Stack(
      children: [
        Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(gradient: p.galleryLight),
            child: decor == null
                ? null
                : SmartImage(url: decor, backdrop: true),
          ),
        ),
        Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  p.onAccent.withValues(alpha: .68),
                  p.onAccent.withValues(alpha: .06),
                  p.canvas.withValues(alpha: narrow ? .9 : .7),
                  p.canvas,
                ],
                stops: [0, .35, narrow ? .56 : .76, 1],
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, Space.xs, 20, Space.md),
          child: Column(
            children: [
              Row(
                children: [
                  IconButton.filled(
                    tooltip: 'Retour',
                    style: style,
                    onPressed: () {
                      if (context.canPop()) {
                        context.pop();
                      } else {
                        context.go('/home');
                      }
                    },
                    icon: const Icon(Icons.chevron_left_rounded, size: 24),
                  ),
                  Expanded(
                    child: Text(
                      'Mon profil',
                      textAlign: TextAlign.center,
                      style: text.titleMedium?.copyWith(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                        shadows: [Shadow(color: p.onAccent, blurRadius: 6)],
                      ),
                    ),
                  ),
                  IconButton.filled(
                    tooltip: 'Paramètres',
                    style: style,
                    onPressed: () async {
                      await context.push('/settings');
                      if (context.mounted) ref.invalidate(_versionProvider);
                    },
                    icon: const Icon(Icons.settings_outlined, size: 22),
                  ),
                ],
              ),
              SizedBox(
                height: landscape
                    ? Space.lg
                    : narrow
                    ? 56
                    : 88,
              ),
              Row(
                children: [
                  ClipOval(
                    child: SizedBox.square(
                      dimension: narrow ? 56 : 68,
                      child: ColoredBox(
                        color: p.surfaceRaised,
                        child: guest || avatar == null || avatar!.isEmpty
                            ? Icon(
                                Icons.person_outline_rounded,
                                color: p.galleryAccent,
                                size: 34,
                              )
                            : SmartImage(
                                url: avatar,
                                fallbackIcon: Icons.person_outline_rounded,
                              ),
                      ),
                    ),
                  ),
                  const SizedBox(width: Space.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          pseudo,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style:
                              (narrow ? text.headlineMedium : text.displaySmall)
                                  ?.copyWith(
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: -1.2,
                                  ),
                        ),
                        const SizedBox(height: Space.xxs),
                        Text(
                          guest
                              ? 'Profil local · Sur cet appareil'
                              : '@$pseudo',
                          style: text.bodyMedium?.copyWith(color: p.textHigh),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _PhoneStats extends StatelessWidget {
  const _PhoneStats({
    required this.titles,
    required this.episodes,
    required this.time,
  });
  final int titles;
  final int episodes;
  final String time;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final compact =
        MediaQuery.sizeOf(context).width <
        MediaQuery.textScalerOf(context).scale(280);
    final stats = [
      ('$titles', 'Titres'),
      ('$episodes', 'Épisodes'),
      (time, 'Visionnage'),
    ];
    final label = text.bodySmall?.copyWith(
      color: context.palette.textMid,
      fontSize: 12,
    );
    final value = text.headlineMedium?.copyWith(
      fontWeight: FontWeight.w700,
      fontSize: 24,
      letterSpacing: -.8,
    );
    return Container(
      decoration: BoxDecoration(
        border: Border.symmetric(
          horizontal: BorderSide(color: context.palette.hairline),
        ),
      ),
      padding: const EdgeInsets.symmetric(vertical: Space.md),
      child: compact
          ? Column(
              children: [
                for (final (n, name) in stats)
                  SizedBox(
                    width: double.infinity,
                    child: Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: Space.sm,
                      children: [
                        Text(name, style: label),
                        Text(n, style: value),
                      ],
                    ),
                  ),
              ],
            )
          : IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (n, name) in stats) ...[
                    if (name != 'Titres')
                      VerticalDivider(
                        width: 1,
                        color: context.palette.hairline,
                      ),
                    Expanded(
                      child: Column(
                        children: [
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(n, style: value),
                          ),
                          const SizedBox(height: Space.xxs),
                          Text(name, style: label, textAlign: TextAlign.center),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
    );
  }
}

class _GuestActions extends StatelessWidget {
  const _GuestActions();
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FilledButton.icon(
          style: FilledButton.styleFrom(
            backgroundColor: p.galleryAccent,
            minimumSize: const Size(0, 50),
            padding: const EdgeInsets.symmetric(
              horizontal: Space.sm,
              vertical: Space.sm,
            ),
            textStyle: Theme.of(context).textTheme.titleMedium
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
          onPressed: () => context.push('/auth/register'),
          icon: const Icon(Icons.cloud_outlined),
          label: const Text('Créer un compte', textAlign: TextAlign.center),
        ),
        TextButton(
          style: TextButton.styleFrom(
            foregroundColor: p.galleryAccent,
            minimumSize: const Size(0, 48),
          ),
          onPressed: () => context.push('/auth/login'),
          child: const Text('Se connecter'),
        ),
      ],
    );
  }
}

final _versionProvider = FutureProvider.autoDispose((ref) async {
  final cache = ref.watch(playbackCacheProvider);
  await cache.preload();
  final prefs = cache.value;
  return prefs == null
      ? null
      : Preferences.preferredVersion(prefs.preferredLangs).toUpperCase();
});

class _ProfileLinks extends ConsumerWidget {
  const _ProfileLinks();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final taste = ref.watch(heroTasteProvider);
    final count = taste?.loved.union(taste.disliked).length;
    final version = ref.watch(_versionProvider).valueOrNull;
    final p = context.palette;
    final text = Theme.of(context).textTheme;
    Widget link(
      IconData icon,
      String name,
      String? value,
      VoidCallback onTap,
    ) => ClayTappable(
      onTap: onTap,
      hoverLift: 0,
      builder: (_, _, _) => Container(
        constraints: const BoxConstraints(minHeight: 51),
        padding: const EdgeInsets.symmetric(vertical: Space.xs),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: p.hairline)),
        ),
        child: Row(
          children: [
            Icon(icon, color: p.galleryAccent, size: 22),
            const SizedBox(width: Space.sm),
            Expanded(
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                spacing: Space.xs,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(name, style: text.titleSmall?.copyWith(fontSize: 15)),
                  if (value != null) Text(value, style: text.bodyMedium),
                ],
              ),
            ),
            const SizedBox(width: Space.sm),
            const Icon(Icons.chevron_right_rounded),
          ],
        ),
      ),
    );
    return Column(
      children: [
        link(
          Icons.favorite_border_rounded,
          'Mes goûts',
          count == null
              ? null
              : count == 1
              ? '1 œuvre'
              : '$count œuvres',
          () => context.push('/settings/taste'),
        ),
        link(
          Icons.history_rounded,
          'Historique',
          null,
          () => ProfileActivity.showHistory(context),
        ),
        link(Icons.tune_rounded, 'Préférences de lecture', version, () async {
          final saved = await showDialog<bool>(
            context: context,
            barrierDismissible: false,
            animationStyle: Motion.dialog(context),
            builder: (_) => const PlaybackSettingsDialog(),
          );
          if (context.mounted && saved == true) {
            ref.invalidate(_versionProvider);
          }
        }),
      ],
    );
  }
}
