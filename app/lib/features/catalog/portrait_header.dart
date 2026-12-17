part of 'catalog_screen.dart';

const _portraitGutter = 20.0;

class _PortraitHeader extends ConsumerWidget {
  const _PortraitHeader({required this.header, this.logo, this.synopsis});

  final _Header header;
  final String? logo;
  final String? synopsis;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final theme = Theme.of(context);
    final size = MediaQuery.sizeOf(context);
    final height = (size.width * 1.11).clamp(
      300.0,
      size.height.clamp(600, 960) * .52,
    );
    final banner = header.bannerUrl?.trim();
    final hasBanner = banner != null && banner.isNotEmpty;
    final detail = header.detail;
    final card =
        header.fallbackCard ??
        AnimeCard(
          id: header.animeId,
          canonicalTitle: header.title,
          kind: detail!.kind,
          status: detail.status,
          coverImageUrl: header.coverUrl,
          bannerImageUrl: banner,
          logoImageUrl: detail.logoImageUrl,
        );
    final title = Text(
      header.title,
      style: theme.textTheme.displaySmall?.copyWith(
        fontWeight: FontWeight.w800,
      ),
      textAlign: TextAlign.center,
    );
    final year = detail?.seasonYear ?? card.seasonYear;
    final count =
        detail?.numberOfEpisodes ??
        card.episodeCount ??
        detail?.episodes.length;
    final resume = header.resume;
    // Les versions en cache sont celles de l'épisode que le bouton va ouvrir.
    final versions =
        !header.film && header.prepare && resume != null && detail != null
        ? ref.watch(filmVersionsProvider((detail, resume))).valueOrNull
        : null;
    final meta = [
      if (year != null && year > 0) '$year',
      ...header.genres
          .map(genreLabel)
          .where((g) => g.isNotEmpty && g.toLowerCase() != 'animation')
          .take(1),
      if (count != null && count > 0) _episodeCount(count),
      if (versions != null)
        ..._distinctLabels(versions.map((v) => v.split(' · ').first)),
    ].join(' · ');
    return Stack(
      children: [
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          height: height,
          child: AnimeContextMenu(
            card: card,
            episodeId: resume?.id,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Positioned.fill(
                  bottom: 2,
                  child: SmartImage(
                    url: hasBanner ? banner : header.coverUrl,
                    backdrop: hasBanner,
                    tone: header.tone,
                    alignment: Alignment.topCenter,
                  ),
                ),
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      stops: const [0, .24, .47, .69, .86, .98],
                      colors: [
                        p.canvas.withValues(alpha: .56),
                        p.canvas.withValues(alpha: .05),
                        p.canvas.withValues(alpha: 0),
                        p.canvas.withValues(alpha: .55),
                        p.canvas.withValues(alpha: .8),
                        p.canvas,
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: _portraitGutter),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(height: height * .645),
              Semantics(
                header: true,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 70),
                  child: Center(
                    child: logo == null || logo!.isEmpty
                        ? title
                        : Image.network(
                            logo!,
                            width: size.width * .7,
                            height: 70,
                            fit: BoxFit.contain,
                            semanticLabel: header.title,
                            filterQuality: FilterQuality.high,
                            cacheWidth: 1240,
                            frameBuilder: (_, child, frame, sync) =>
                                frame == null && !sync ? title : child,
                            errorBuilder: (_, _, _) => title,
                          ),
                  ),
                ),
              ),
              if (header.film || meta.isNotEmpty) ...[
                const SizedBox(height: Space.xs),
                if (header.film)
                  Center(child: _FilmMeta(detail, card))
                else
                  Text(
                    meta,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w500,
                      letterSpacing: -.35,
                      color: p.textHigh,
                    ),
                  ),
              ],
              const SizedBox(height: 20),
              _PortraitActions(header),
              if (header.film &&
                  resume != null &&
                  header.prepare &&
                  detail != null)
                _FilmVersions(detail, resume),
              if (synopsis?.trim() case final text? when text.isNotEmpty) ...[
                const SizedBox(height: Space.sm),
                _Synopsis(text: text, portrait: true),
              ],
            ],
          ),
        ),
        SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(Space.md, Space.xs, Space.md, 0),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                _OverlayButton(
                  icon: Icons.arrow_back_ios_new_rounded,
                  tooltip: 'Retour',
                  onPressed: () => pageBack(context),
                ),
                Builder(
                  builder: (anchor) => _OverlayButton(
                    icon: Icons.more_horiz_rounded,
                    tooltip: 'Plus d’options',
                    onPressed: () {
                      final box = anchor.findRenderObject()! as RenderBox;
                      showContextMenu(
                        context: context,
                        globalPosition: box.localToGlobal(
                          box.size.bottomRight(Offset.zero),
                        ),
                        entries: buildAnimeMenu(
                          context,
                          ref,
                          card: card,
                          episodeId: resume?.id,
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _OverlayButton extends StatelessWidget {
  const _OverlayButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });
  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: tooltip,
    onPressed: onPressed,
    style: IconButton.styleFrom(
      minimumSize: const Size.square(48),
      padding: EdgeInsets.zero,
    ),
    icon: DecoratedBox(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: context.palette.voidBg.withValues(alpha: .76),
      ),
      child: SizedBox.square(
        dimension: 40,
        child: Icon(icon, size: 20, color: context.palette.textHigh),
      ),
    ),
  );
}

class _PortraitActions extends StatelessWidget {
  const _PortraitActions(this.header);
  final _Header header;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final resume = header.resume;
    final verb = (header.resumeProgress ?? 0) > 0 ? 'Reprendre' : 'Lire';
    final label = header.film
        ? '$verb le film'
        : resume == null
        ? verb
        : '$verb · Ép. ${resume.episodeNumber}';
    final player = '/player/${resume?.id}?animeId=${header.animeId}';
    final play = FilledButton.icon(
      style: FilledButton.styleFrom(
        backgroundColor: p.galleryAccent,
        minimumSize: const Size(0, 50),
        visualDensity: VisualDensity.standard,
        padding: const EdgeInsets.symmetric(
          horizontal: Space.xs,
          vertical: Space.xs,
        ),
        textStyle: const TextStyle(
          fontFamily: 'Inter',
          fontWeight: FontWeight.w700,
          fontSize: 16,
          letterSpacing: -.4,
        ),
      ),
      icon: const Icon(Icons.play_arrow_rounded, size: 24),
      label: Text(label, textAlign: TextAlign.center),
      onPressed: resume == null ? null : () => context.push(player),
    );
    final library = LibraryAction(
      animeId: header.animeId,
      state: header.state,
      separateIcons: true,
    );
    final stack = MediaQuery.textScalerOf(context).scale(16) > 20;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (stack) ...[
          play,
          const SizedBox(height: Space.xs),
          Center(child: library),
        ] else
          Row(
            children: [
              Expanded(child: play),
              const SizedBox(width: 10),
              library,
            ],
          ),
        if (header.film && resume != null) ...[
          const SizedBox(height: Space.sm),
          ClayButton(
            icon: Icons.tune_rounded,
            label: 'Choisir la version',
            wrapLabel: true,
            onPressed: () => context.push('$player&sources=1'),
          ),
        ],
      ],
    );
  }
}

// Les détails et les filtres par genre restent accessibles après le rail.
extension on _Header {
  Widget additionalInfo(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final tagline = detail?.tagline?.trim();
    final watched = state?.totalWatchTimeSeconds ?? 0;
    final labels = titles.skip(1).toList();
    return Padding(
      padding: EdgeInsets.fromLTRB(
        _portraitGutter,
        film ? Space.lg : Space.xxxl,
        _portraitGutter,
        0,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: Space.sm,
        children: [
          if (labels.isNotEmpty)
            Text(labels.join(' · '), style: text.bodyMedium),
          if (tagline != null &&
              tagline.isNotEmpty &&
              tagline != detail?.synopsis?.trim())
            Text(
              '« $tagline »',
              style: text.titleMedium?.copyWith(fontStyle: FontStyle.italic),
            ),
          if (watched > 0)
            Text(
              '${(watched / 60).ceil()} min de visionnage',
              style: text.bodySmall,
            ),
          if (!film) _MetaRow(detail: detail, card: fallbackCard),
          if (genres.isNotEmpty) _genreLinks(context),
          if (film && detail != null) _FilmCredits(detail!),
        ],
      ),
    );
  }
}
