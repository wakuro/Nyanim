import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../domain/entities/anime.dart';
import '../clay/clay_chip.dart';
import '../clay/clay_progress.dart';
import '../clay/clay_surface.dart';
import '../spatial/spatial_stage.dart';
import 'smart_image.dart';

/// Vignette d'œuvre — l'élément le plus répété de l'application.
///
/// Décision de retenue assumée : **l'affiche n'est pas en pâte à modeler**.
/// Un rail de vingt affiches toutes moulées en clay donne une page de
/// galets où plus aucune illustration ne ressort. Le claymorphisme
/// n'intervient qu'au survol, sur le bouton de lecture, et sur le cartouche
/// d'informations — c'est-à-dire sur les commandes, pas sur le contenu.
class PosterCard extends StatefulWidget {
  const PosterCard({
    super.key,
    required this.card,
    required this.onTap,
    this.onPlay,
    this.onMarkWatched,
    this.progress,
    this.progressLabel,
    this.badge,
    this.subtitle,
    this.width,
    this.compact = false,
  });

  final AnimeCard card;
  final VoidCallback onTap;
  final VoidCallback? onPlay;
  final VoidCallback? onMarkWatched;

  /// Saison terminée ou, pour un film, fraction temporelle.
  final double? progress;
  final String? progressLabel;

  /// Pastille en haut à droite (« ÉP. 12 », « NOUVEAU »).
  final String? badge;
  final String? subtitle;
  final double? width;
  final bool compact;

  @override
  State<PosterCard> createState() => _PosterCardState();
}

class _PosterCardState extends State<PosterCard> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final tone = _tone(p, widget.card.colorHex);
    final reduced = MediaQuery.disableAnimationsOf(context);
    final fade = reduced ? Duration.zero : Motion.fast;
    final radius = widget.compact ? Radii.rSm : Radii.rMd;

    // Chaque affiche est isolée dans sa propre couche : sans cela, le survol
    // d'une seule vignette — qui anime son ombre et son relief — invalide la
    // peinture de tout le rail, soit une vingtaine d'images et leurs flous.
    final card = RepaintBoundary(
      child: Semantics(
        button: true,
        child: MouseRegion(
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: FocusableActionDetector(
            mouseCursor: SystemMouseCursors.click,
            onShowFocusHighlight: (value) => setState(() => _focused = value),
            actions: {
              ActivateIntent: CallbackAction<ActivateIntent>(
                onInvoke: (_) {
                  widget.onTap();
                  return null;
                },
              ),
            },
            child: GestureDetector(
              onTap: widget.onTap,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // L'affiche se dimensionne sur la **largeur** de la carte,
                  // jamais sur la hauteur que le titre veut bien lui laisser.
                  //
                  // Elle vivait dans un `Expanded` : un titre sur deux lignes
                  // rognait la hauteur restante, et le rapport 2:3 étant
                  // imposé, l'affiche devenait d'autant plus étroite. Deux
                  // cartes voisines n'avaient donc pas la même taille selon la
                  // longueur de leur titre.
                  TiltCard(
                    child: AnimatedContainer(
                      duration: fade,
                      curve: Motion.standard,
                      // Au premier plan : aucun décalage de l’affiche ou des
                      // cibles du pointeur quand la carte reçoit le focus.
                      foregroundDecoration: BoxDecoration(
                        borderRadius: radius,
                        border: _focused
                            ? Border.all(
                                color: Theme.of(context).colorScheme.primary,
                                width: 3,
                                strokeAlign: BorderSide.strokeAlignCenter,
                              )
                            : null,
                      ),
                      decoration: BoxDecoration(
                        borderRadius: radius,
                        boxShadow: [
                          BoxShadow(
                            color: p.clayShadow.withValues(
                              alpha: _hovered ? 0.62 : 0.34,
                            ),
                            blurRadius: _hovered ? 34 : 18,
                            spreadRadius: -6,
                            offset: Offset(0, _hovered ? 18 : 8),
                          ),
                          if (_hovered)
                            BoxShadow(
                              color: tone.withValues(alpha: 0.40),
                              blurRadius: 40,
                              spreadRadius: -12,
                              offset: const Offset(0, 12),
                            ),
                        ],
                      ),
                      child: ClipRRect(
                        borderRadius: radius,
                        child: AspectRatio(
                          aspectRatio: MediaRatio.poster,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              SmartImage(
                                url: widget.card.coverImageUrl,
                                tone: tone,
                              ),
                              _HoverScrim(visible: _hovered, palette: p),
                              // Nature de l'œuvre et note occupent **le même**
                              // coin, et se relaient : la nature au repos (un
                              // film glissé entre deux séries ne se distingue
                              // qu'après coup), la note au survol. Les deux
                              // étaient auparavant posées là en même temps,
                              // l'une par-dessus l'autre.
                              if (!widget.compact)
                                Positioned(
                                  top: Space.xs,
                                  left: Space.xs,
                                  child: AnimatedOpacity(
                                    duration: fade,
                                    opacity: _hovered ? 0 : 1,
                                    child: ClayBadge(
                                      label: kindLabel(widget.card.kind)
                                          .toUpperCase(),
                                      tone: kindTone(p, widget.card.kind),
                                      onImage: true,
                                    ),
                                  ),
                                ),
                              if (widget.badge != null)
                                Positioned(
                                  top: Space.xs,
                                  right: Space.xs,
                                  child: ClayBadge(
                                    label: widget.badge!,
                                    tone: p.accentGlow,
                                    onImage: true,
                                  ),
                                ),
                              if (!widget.compact)
                                if (ratingLabel(widget.card.averageScore)
                                    case final score?)
                                  Positioned(
                                    top: Space.xs,
                                    left: Space.xs,
                                    child: AnimatedOpacity(
                                      duration: fade,
                                      opacity: _hovered ? 1 : 0,
                                      child: ClayBadge(
                                        label: score,
                                        icon: Icons.star_rounded,
                                        tone: p.accentGlow,
                                        onImage: true,
                                      ),
                                    ),
                                  ),
                              if (_hovered || _focused)
                                Positioned(
                                  left: 0,
                                  right: 0,
                                  bottom: 0,
                                  child: _HoverActions(
                                    onPlay: widget.onPlay,
                                    onMarkWatched: widget.onMarkWatched,
                                    onInfo: widget.onTap,
                                  ),
                                ),
                              if (widget.progressLabel case final label?)
                                if (!_hovered && !_focused)
                                  Positioned(
                                    bottom: Space.md,
                                    left: Space.xs,
                                    right: Space.xs,
                                    child: FittedBox(
                                      fit: BoxFit.scaleDown,
                                      alignment: Alignment.centerLeft,
                                      child: ClayBadge(
                                        label: label,
                                        onImage: true,
                                      ),
                                    ),
                                  ),
                              if (widget.progress != null &&
                                  widget.progress! > 0)
                                Positioned(
                                  left: Space.xs,
                                  right: Space.xs,
                                  bottom: Space.xs,
                                  child: ClayProgressBar(
                                    value: widget.progress!,
                                    height: 4,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: Space.xs + 2),
                  Text(
                    widget.card.displayTitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      color: _hovered
                          ? (p.isDark ? p.accentGlow : p.brandDeep)
                          : p.textHigh,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    widget.subtitle ?? _subtitle(widget.card),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  // Absorbe la hauteur restante quand le titre tient sur une
                  // seule ligne : les cartes se terminent alors toutes à la
                  // même hauteur, sans que l'affiche ait à s'étirer.
                  const Spacer(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    return SizedBox(width: widget.width, child: card);
  }

  static String _subtitle(AnimeCard c) {
    final bits = <String>[
      if (c.seasonYear != null) '${c.seasonYear}',
      kindLabel(c.kind),
      if (c.episodeCount != null && c.episodeCount! > 0)
        '${c.episodeCount} ép.',
    ];
    return bits.join(' · ');
  }
}

class _HoverScrim extends StatelessWidget {
  const _HoverScrim({required this.visible, required this.palette});

  final bool visible;
  final AppPalette palette;

  @override
  Widget build(BuildContext context) {
    return AnimatedOpacity(
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : Motion.fast,
      opacity: visible ? 1 : 0,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              palette.voidBg.withValues(alpha: 0.05),
              palette.voidBg.withValues(alpha: 0.82),
            ],
          ),
        ),
      ),
    );
  }
}

class _HoverActions extends StatelessWidget {
  const _HoverActions({this.onPlay, this.onInfo, this.onMarkWatched});

  final VoidCallback? onPlay;
  final VoidCallback? onInfo;
  final VoidCallback? onMarkWatched;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;

    return Padding(
      padding: const EdgeInsets.all(Space.sm),
      child: Row(
        children: [
          if (onPlay != null)
            _RoundAction(
              icon: Icons.play_arrow_rounded,
              onTap: onPlay!,
              background: p.accentSoft,
              foreground: p.onAccent,
              tooltip: onMarkWatched == null ? 'Reprendre' : 'Lire',
            ),
          const Spacer(),
          _RoundAction(
            icon: onMarkWatched == null
                ? Icons.info_outline_rounded
                : Icons.check_rounded,
            onTap: onMarkWatched ?? onInfo ?? () {},
            background: p.surfaceHigh.withValues(alpha: 0.86),
            foreground: p.textHigh,
            tooltip: onMarkWatched == null
                ? 'Voir la fiche'
                : 'Marquer comme vu',
          ),
        ],
      ),
    );
  }
}

class _RoundAction extends StatelessWidget {
  const _RoundAction({
    required this.icon,
    required this.onTap,
    required this.background,
    required this.foreground,
    required this.tooltip,
  });

  final IconData icon;
  final VoidCallback onTap;
  final Color background;
  final Color foreground;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: FocusableActionDetector(
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              onTap();
              return null;
            },
          ),
        },
        child: GestureDetector(
          onTap: onTap,
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: ClaySurface(
              control: true,
              width: 34,
              height: 34,
              color: background,
              borderRadius: Radii.rPill,
              depth: Depth.floating,
              child: Center(child: Icon(icon, size: 19, color: foreground)),
            ),
          ),
        ),
      ),
    );
  }
}

String kindLabel(String kind) => switch (kind.toLowerCase()) {
  // « Anime » et non « Série » : dans un catalogue qui ne contient que de
  // l'animation, « série » ne distingue rien — c'est le mot du média, pas
  // celui du format.
  'tv' => 'Anime',
  'movie' || 'film' => 'Film',
  'ova' => 'OAV',
  'ona' => 'ONA',
  'special' => 'Spécial',
  _ => kind.toUpperCase(),
};

/// Une teinte par nature d'œuvre — c'est ce qui permet de repérer un film au
/// milieu d'un rail de séries d'un simple coup d'œil, sans lire l'étiquette.
Color kindTone(AppPalette p, String kind) => switch (kind.toLowerCase()) {
  'movie' || 'film' => p.accentGlow,
  'ova' || 'ona' || 'special' => p.swarmFair,
  _ => p.accent,
};

String statusLabel(String status) => switch (status.toLowerCase()) {
  'releasing' => 'En cours',
  'finished' => 'Terminé',
  'not_yet_released' => 'À venir',
  'cancelled' => 'Annulé',
  'hiatus' => 'En pause',
  _ => status,
};

/// Couleur d'ambiance d'une œuvre, ramenée dans la teinte du thème actif.
///
/// Sans ce passage par [AppPalette.harmonize], un anime au `color_hex`
/// orange vif ferait tache dans une page entièrement prune.
Color _tone(AppPalette p, String? colorHex) {
  final parsed = parseHexColor(colorHex);
  return parsed == null ? p.brand : p.harmonize(parsed);
}

Color animeTone(AppPalette p, String? colorHex) => _tone(p, colorHex);

Color? parseHexColor(String? hex) {
  if (hex == null || hex.isEmpty) return null;
  var value = hex.replaceFirst('#', '').trim();
  if (value.length == 6) value = 'FF$value';
  final parsed = int.tryParse(value, radix: 16);
  return parsed == null ? null : Color(parsed);
}
