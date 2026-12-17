part of 'library_screen.dart';

/// Les suggestions sont facultatives : même sans cache, le catalogue reste
/// accessible immédiatement. L’index local est déjà unique par identifiant.
class _LibraryDiscovery extends ConsumerWidget {
  const _LibraryDiscovery({required this.onAdd});

  final ValueChanged<String> onAdd;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    void browse() {
      _clearFilters(ref);
      AppShell.navigate(context, '/browse');
    }

    final covers =
        ref
            .watch(browseIndexProvider)
            .valueOrNull
            ?.values
            .where((card) => card.coverImageUrl?.trim().isNotEmpty == true)
            .take(15)
            .toList() ??
        const <AnimeCard>[];
    final fan = covers.take(3).toList();
    final picks = covers.skip(fan.length).toList();
    final width = MediaQuery.sizeOf(context).width;
    final scaler = MediaQuery.textScalerOf(context);
    final compact = width < 720;
    final gutter = compact ? Space.md : Space.gutter;
    final tileWidth = scaler.scale(compact ? 152 : 164).clamp(144.0, 248.0);
    return AmbientBackdrop(
      tone: context.palette.brand,
      child: SingleChildScrollView(
        padding: EdgeInsets.only(
          top: AppShell.isPhone(context)
              ? Space.xs
              : compact
              ? AppShell.barHeight + Space.xs
              : AppShell.topInset,
          bottom: Space.xxl,
        ),
        child: Column(
          children: [
            Padding(
              padding: EdgeInsets.symmetric(horizontal: gutter),
              child: _WelcomePanel(fan: fan, onBrowse: browse),
            ),
            if (picks.isNotEmpty) ...[
              SizedBox(height: compact ? Space.md : Space.xl),
              HomeRail(
                title: 'À découvrir',
                trailing: width < scaler.scale(320)
                    ? null
                    : TextButton(
                        onPressed: browse,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'Catalogue',
                              style: Theme.of(context).textTheme.labelMedium,
                            ),
                            const SizedBox(width: Space.xs),
                            const Icon(Icons.chevron_right_rounded, size: 18),
                          ],
                        ),
                      ),
                itemCount: picks.length,
                itemWidth: tileWidth,
                itemHeight: _tileHeight(context, tileWidth),
                itemBuilder: (_, i) => _LibraryTile(
                  key: ValueKey(picks[i].id),
                  card: picks[i],
                  onAction: () => onAdd(picks[i].id),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _WelcomePanel extends StatelessWidget {
  const _WelcomePanel({required this.fan, required this.onBrowse});
  final List<AnimeCard> fan;
  final VoidCallback onBrowse;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final text = Theme.of(context).textTheme;
    final wide =
        MediaQuery.sizeOf(context).width >=
            MediaQuery.textScalerOf(context).scale(860) &&
        fan.isNotEmpty;
    final align = wide ? TextAlign.left : TextAlign.center;
    final copy = ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: Column(
        crossAxisAlignment: wide
            ? CrossAxisAlignment.start
            : CrossAxisAlignment.center,
        children: [
          if (wide || fan.isEmpty) ...[
            const BrandMark(width: 64),
            const SizedBox(height: Space.md),
          ],
          Semantics(
            header: true,
            child: Text(
              'Ma bibliothèque',
              textAlign: align,
              style: wide
                  ? text.displayMedium
                  : text.headlineMedium?.copyWith(fontWeight: FontWeight.w700),
            ),
          ),
          const SizedBox(height: Space.sm),
          Text(
            fan.isEmpty
                ? 'Ajoute un premier titre depuis le catalogue pour le retrouver ici.'
                : 'Garde tes coups de cœur à portée de main. Choisis une première affiche pour commencer.',
            textAlign: align,
            style: text.bodyMedium,
          ),
          SizedBox(height: wide ? Space.lg : Space.md),
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: ClayButton(
              label: 'Explorer le catalogue',
              icon: Icons.add_rounded,
              wrapLabel: true,
              variant: p.isDark ? ClayVariant.primary : ClayVariant.brand,
              onPressed: onBrowse,
            ),
          ),
        ],
      ),
    );
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        borderRadius: wide ? Radii.rLg : Radii.rMd,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            p.brand.withValues(alpha: p.isDark ? .10 : .025),
            p.brand.withValues(alpha: p.isDark ? .29 : .09),
          ],
        ),
      ),
      padding: EdgeInsets.symmetric(
        horizontal: wide ? Space.gutter : Space.md,
        vertical: wide ? Space.xl : Space.lg,
      ),
      child: wide
          ? Row(
              children: [
                Expanded(
                  child: Align(alignment: Alignment.centerLeft, child: copy),
                ),
                Expanded(child: _PosterFan(cards: fan, maxWidth: 150)),
              ],
            )
          : Column(
              children: [
                if (fan.isNotEmpty) ...[
                  _PosterFan(cards: fan, maxWidth: 98),
                  const SizedBox(height: Space.sm),
                ],
                copy,
              ],
            ),
    );
  }
}

class _PosterFan extends StatelessWidget {
  const _PosterFan({required this.cards, required this.maxWidth});
  final List<AnimeCard> cards;
  final double maxWidth;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final width = (box.maxWidth / 2.85).clamp(0.0, maxWidth);
      final height = width / MediaRatio.poster;
      Widget poster(AnimeCard card, double side) => Positioned(
        left: (box.maxWidth - width) / 2 + side * width * .74,
        top: Space.xs + side.abs() * width * .13,
        width: width,
        height: height,
        child: Transform.rotate(
          angle: side * .15,
          child: ClayTappable(
            semanticLabel: card.displayTitle,
            hoverLift: .5,
            onTap: () => context.push('/catalog/${card.id}', extra: card),
            builder: (_, hovered, pressed) => ClipRRect(
              borderRadius: Radii.rSm,
              child: SmartImage(url: card.coverImageUrl),
            ),
          ),
        ),
      );
      return SizedBox(
        height: height + width * .20 + Space.xs,
        child: Stack(
          children: [
            if (cards.length == 3) poster(cards[2], -1),
            if (cards.length > 1) poster(cards[1], cards.length == 2 ? .5 : 1),
            poster(cards.first, cards.length == 2 ? -.5 : 0),
          ],
        ),
      );
    },
  );
}
