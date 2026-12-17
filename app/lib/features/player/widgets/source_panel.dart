import 'dart:ui';

import 'package:flutter/material.dart';

import '../../../core/platform/viewport.dart';
import '../../../core/theme/app_theme.dart';
import '../../../domain/entities/episode.dart';
import '../../../domain/version_policy.dart';
import '../../../shared/widgets/clay/clay_button.dart';
import '../../../shared/widgets/clay/clay_chip.dart';
import '../../../shared/widgets/clay/clay_surface.dart';
import '../../../shared/widgets/clay/clay_tappable.dart';

/// Le panneau « Sources et langues ».
///
/// Il matérialise la distinction la plus importante du lecteur : deux gestes
/// que l'interface ne doit **jamais** confondre.
///
/// * `inline_audio_tracks` — la piste est déjà dans le fichier en cours.
///   Bascule instantanée, aucun octet téléchargé.
/// * `languages_requiring_switch` — la langue n'existe que sur une autre
///   release. Changer démarre un nouveau torrent de plusieurs centaines de
///   mégaoctets.
///
/// Les présenter dans une même liste laisserait croire qu'un simple bouton
/// suffit dans les deux cas. Ils sont donc séparés visuellement, par un
/// intertitre explicite, et le second porte un avertissement de poids.
class SourcePanel extends StatelessWidget {
  const SourcePanel({
    super.key,
    required this.sources,
    required this.currentSourceId,
    required this.onClose,
    required this.onSelectSource,
    this.onInlineAudioSwitch,
    this.onLanguageRequiringSwitch,
    this.currentAudioLang,
    this.verified = const {},
  });

  final EpisodeSources sources;
  final String? currentSourceId;
  final String? currentAudioLang;
  final Map<String, List<String>> verified;
  final VoidCallback onClose;
  final void Function(EpisodeSource source, {String? language}) onSelectSource;
  final void Function(String lang)? onInlineAudioSwitch;
  final void Function(String lang)? onLanguageRequiringSwitch;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final theme = Theme.of(context);
    final compact = isPhoneSize(MediaQuery.sizeOf(context));
    final versions = <String, EpisodeSource>{
      for (final s in sources.candidates)
        if (verified[s.id]?.isNotEmpty ?? true) s.id: s,
    };
    final inline =
        verified[currentSourceId] ??
        versions[currentSourceId]?.audioLangs ??
        const <String>[];
    final legacy = sources.ranked.isEmpty;
    final rows = playbackVersions(
      versions.values,
      preferDub: sources.preferDub,
      verified: verified,
    ).toList();
    final available = legacy ? sources.inlineAudioTracks : inline;
    final elsewhere = legacy
        ? sources.languagesRequiringSwitch
        : versions.values
              .expand((s) => verified[s.id] ?? s.audioLangs)
              .toSet()
              .difference(inline.toSet());

    return ClipRRect(
      borderRadius: const BorderRadius.only(
        topLeft: Radius.circular(Radii.lg),
        bottomLeft: Radius.circular(Radii.lg),
      ),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 32, sigmaY: 32),
        child: Container(
          width: 420,
          padding: MediaQuery.paddingOf(context),
          color: p.surface.withValues(alpha: 0.92),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: compact
                    ? const EdgeInsets.symmetric(
                        horizontal: Space.sm,
                        vertical: Space.xxs,
                      )
                    : const EdgeInsets.fromLTRB(
                        Space.lg,
                        Space.lg,
                        Space.md,
                        Space.md,
                      ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Sources et langues',
                            maxLines: compact ? 1 : null,
                            overflow: TextOverflow.ellipsis,
                            style: compact
                                ? theme.textTheme.titleMedium
                                : theme.textTheme.headlineSmall,
                          ),
                          if (!compact) ...[
                            const SizedBox(height: 2),
                            Text(
                              '${rows.length} version'
                              '${rows.length > 1 ? 's' : ''} '
                              'disponible${rows.length > 1 ? 's' : ''}',
                              style: theme.textTheme.bodySmall,
                            ),
                          ],
                        ],
                      ),
                    ),
                    ClayIconButton(
                      icon: Icons.close_rounded,
                      variant: ClayVariant.ghost,
                      size: compact ? 48 : 38,
                      tooltip: 'Fermer',
                      onPressed: onClose,
                    ),
                  ],
                ),
              ),
              Divider(color: p.hairline, height: 1),
              Expanded(
                child: ListView(
                  padding: EdgeInsets.all(compact ? Space.sm : Space.lg),
                  children: [
                    if (onInlineAudioSwitch != null &&
                        available.isNotEmpty) ...[
                      _GroupTitle(
                        title: 'Pistes de ce fichier',
                        hint: 'bascule immédiate, aucun téléchargement',
                        icon: Icons.bolt_rounded,
                        tone: p.swarmExcellent,
                      ),
                      const SizedBox(height: Space.sm),
                      Wrap(
                        spacing: Space.xs,
                        runSpacing: Space.xs,
                        children: [
                          for (final lang in available)
                            _LanguageChoice(
                              compact: compact,
                              label: legacy
                                  ? lang.toUpperCase()
                                  : versionLabel(lang),
                              icon: Icons.bolt_rounded,
                              selected: lang == currentAudioLang,
                              onTap: () => onInlineAudioSwitch!(lang),
                            ),
                        ],
                      ),
                      const SizedBox(height: Space.xl),
                    ],
                    if (onLanguageRequiringSwitch != null &&
                        elsewhere.isNotEmpty) ...[
                      _GroupTitle(
                        title: 'Autres langues',
                        hint: 'change de version : nouveau téléchargement',
                        icon: Icons.swap_horiz_rounded,
                        tone: p.swarmFair,
                      ),
                      const SizedBox(height: Space.sm),
                      Wrap(
                        spacing: Space.xs,
                        runSpacing: Space.xs,
                        children: [
                          for (final lang in elsewhere)
                            _LanguageChoice(
                              compact: compact,
                              label: legacy
                                  ? lang.toUpperCase()
                                  : versionLabel(lang),
                              icon: Icons.download_rounded,
                              onTap: () => onLanguageRequiringSwitch!(lang),
                            ),
                        ],
                      ),
                      const SizedBox(height: Space.xl),
                    ],
                    _GroupTitle(
                      title: 'Version et qualité',
                      hint: 'Votre choix s’applique à cet épisode.',
                      icon: Icons.hd_rounded,
                      tone: p.accentSoft,
                    ),
                    const SizedBox(height: Space.sm),
                    for (final (index, (source, lang)) in rows.indexed)
                      Padding(
                        padding: const EdgeInsets.only(bottom: Space.xs),
                        child: _SourceRow(
                          source: source,
                          language: lang,
                          recommended: index == 0,
                          selected:
                              source.id == currentSourceId &&
                              (currentAudioLang == null ||
                                  currentAudioLang == lang),
                          onTap: () {
                            if (source.id == currentSourceId &&
                                lang != null &&
                                onInlineAudioSwitch != null) {
                              onInlineAudioSwitch!(lang);
                            } else {
                              onSelectSource(source, language: lang);
                            }
                          },
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LanguageChoice extends StatelessWidget {
  const _LanguageChoice({
    required this.compact,
    required this.label,
    required this.icon,
    required this.onTap,
    this.selected = false,
  });
  final bool compact;
  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) => Semantics(
    selected: selected,
    child: ConstrainedBox(
      constraints: BoxConstraints(minHeight: compact ? 48 : 0),
      child: ClayChip(
        label: label,
        icon: icon,
        selected: selected,
        onTap: onTap,
      ),
    ),
  );
}

class _GroupTitle extends StatelessWidget {
  const _GroupTitle({
    required this.title,
    required this.hint,
    required this.icon,
    required this.tone,
  });

  final String title;
  final String hint;
  final IconData icon;
  final Color tone;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 17, color: tone),
        const SizedBox(width: Space.xs),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: theme.textTheme.titleSmall),
              Text(hint, style: theme.textTheme.bodySmall),
            ],
          ),
        ),
      ],
    );
  }
}

class _SourceRow extends StatelessWidget {
  const _SourceRow({
    required this.source,
    required this.language,
    required this.recommended,
    required this.selected,
    required this.onTap,
  });

  final EpisodeSource source;
  final String? language;
  final bool recommended;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final theme = Theme.of(context);
    final s = source;
    final label = language == null
        ? s.languageKind.toUpperCase()
        : versionLabel(language!);

    return ClayTappable(
      onTap: onTap,
      builder: (context, hovered, pressed) => ClaySurface(
        relief: selected || pressed ? ClayRelief.inset : ClayRelief.raised,
        depth: Depth.content,
        color: selected
            ? p.brandDeep
            : (hovered ? p.surfaceHigh : p.surfaceRaised),
        borderRadius: Radii.rSm,
        padding: const EdgeInsets.symmetric(
          horizontal: Space.sm,
          vertical: Space.sm,
        ),
        child: Row(
          children: [
            SwarmDot(health: s.swarmHealth, seeders: s.seeders),
            const SizedBox(width: Space.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: Space.xs,
                    runSpacing: Space.xxs,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        '$label · ${s.resolution}',
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: selected ? p.accentSoft : p.textHigh,
                        ),
                      ),
                      if (recommended)
                        ClayBadge(
                          label: 'RECOMMANDÉ',
                          tone: p.accentGlow,
                          emphasized: true,
                        ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    [
                      s.releaseGroup ?? s.sourcePlatform,
                      if (s.videoCodec.isNotEmpty) s.videoCodec.toUpperCase(),
                      if (s.sizeBytes > 0) _size(s.sizeBytes),
                    ].join(' · '),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: selected ? p.accentGlow : p.textLow,
                    ),
                  ),
                ],
              ),
            ),
            if (selected)
              Icon(Icons.check_rounded, size: 18, color: p.accentSoft)
            else if (hovered)
              Icon(Icons.play_arrow_rounded, size: 18, color: p.textMid),
          ],
        ),
      ),
    );
  }

  static String _size(int bytes) {
    if (bytes >= 1000 * 1000 * 1000) {
      return '${(bytes / 1e9).toStringAsFixed(1)} Go';
    }
    return '${(bytes / 1e6).toStringAsFixed(0)} Mo';
  }
}
