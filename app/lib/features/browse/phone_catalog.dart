import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../domain/entities/anime.dart';
import '../../shared/widgets/clay/clay_tappable.dart';
import '../../shared/widgets/media/poster_card.dart';
import '../../shared/widgets/media/smart_image.dart';

/// Repères communs à Explorer et au Planning dans la zone sûre de la coquille.
const phoneGutter = Space.md + Space.xxs;

class PhoneCatalogHeading extends StatelessWidget {
  const PhoneCatalogHeading(
    this.title, {
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final String title;
  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final large = MediaQuery.textScalerOf(context).scale(34) > 46;
    return Padding(
      padding: const EdgeInsets.only(top: Space.xs, bottom: phoneGutter),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                title,
                style: Theme.of(context).textTheme.displaySmall
                    ?.copyWith(fontSize: large ? 24 : 34, letterSpacing: -1.6),
              ),
            ),
          ),
          IconButton(
            tooltip: tooltip,
            style: IconButton.styleFrom(
              backgroundColor: p.surfaceRaised,
              foregroundColor: p.textHigh,
              fixedSize: const Size.square(40),
            ),
            onPressed: onPressed,
            icon: Icon(icon, size: 22),
          ),
        ],
      ),
    );
  }
}

class PhoneCatalogBanner extends StatelessWidget {
  const PhoneCatalogBanner({
    super.key,
    required this.card,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final AnimeCard card;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final text = Theme.of(context).textTheme;
    final banner = card.bannerImageUrl;
    final hasBanner = banner != null && banner.isNotEmpty;
    return ClayTappable(
      onTap: onTap,
      hoverLift: 0,
      builder: (_, _, _) => ClipRRect(
        borderRadius: Radii.rSm,
        child: Stack(
          alignment: Alignment.centerLeft,
          children: [
            Positioned.fill(
              child: SmartImage(
                url: hasBanner ? banner : card.coverImageUrl,
                tone: animeTone(p, card.colorHex),
                alignment: const Alignment(0, -.24),
                backdrop: hasBanner,
              ),
            ),
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      p.voidBg.withValues(alpha: .92),
                      p.voidBg.withValues(alpha: .53),
                      p.voidBg.withValues(alpha: .14),
                    ],
                    stops: const [0, .57, 1],
                  ),
                ),
              ),
            ),
            Container(
              constraints: const BoxConstraints(minHeight: 156),
              padding: const EdgeInsets.all(18),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: text.headlineMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                            letterSpacing: -1,
                          ),
                        ),
                        const SizedBox(height: Space.xxs),
                        Text(
                          subtitle,
                          style: text.bodyMedium?.copyWith(
                            color: p.textHigh,
                            height: 1.35,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: Space.xs),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 24,
                    color: p.textHigh,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class PhoneSectionHeading extends StatelessWidget {
  const PhoneSectionHeading(this.title, this.label, {super.key, this.onTap});
  final String title;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final heading = Semantics(
      header: true,
      child: Text(
        title,
        style: text.headlineSmall?.copyWith(
          fontWeight: FontWeight.w700,
          letterSpacing: -.75,
        ),
      ),
    );
    final detail = Text(
      label,
      style: text.labelLarge?.copyWith(color: context.palette.galleryAccent),
    );
    final action = onTap == null
        ? detail
        : TextButton(
            style: TextButton.styleFrom(
              padding: EdgeInsets.zero,
              foregroundColor: context.palette.galleryAccent,
            ),
            onPressed: onTap,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                detail,
                const Icon(Icons.chevron_right_rounded, size: 18),
              ],
            ),
          );
    return Padding(
      padding: const EdgeInsets.only(top: Space.sm, bottom: Space.xxs),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: LayoutBuilder(
          builder: (context, box) {
            if (box.maxWidth < MediaQuery.textScalerOf(context).scale(310)) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [heading, action],
              );
            }
            return Row(
              children: [
                Expanded(child: heading),
                const SizedBox(width: Space.xs),
                action,
              ],
            );
          },
        ),
      ),
    );
  }
}
