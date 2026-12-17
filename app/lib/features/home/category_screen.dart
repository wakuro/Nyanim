part of 'home_screen.dart';

class _HomePoster extends ConsumerWidget {
  const _HomePoster({
    required this.section,
    required this.initial,
    this.observe = false,
  });
  final HomeSection section;
  final AnimeCard initial;
  final bool observe;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = initial.id;
    if (publicWork(id)) ref.watch(cardArtworkProvider(id));
    final card = observe && publicWork(id)
        ? ref.watch(cachedCardProvider(id)).valueOrNull ?? initial
        : initial;
    final resume = ref.watch(
      continueWatchingProvider.select(
        (value) => value.valueOrNull?.where((e) => e.animeId == id).firstOrNull,
      ),
    );
    final number = section.episodeNumbers[id];
    final viewing = ref.watch(viewingProvider).valueOrNull?[id];
    if (observe ||
        (section.key != 'top_month' && section.key != 'latest_episodes')) {
      ref.watch(
        warmHomeProvider((
          id: id,
          episode: number == null ? resume?.episodeId : null,
          number: number ?? resume?.episodeNumber ?? viewing?.next ?? 1,
          priority: 7,
        )).select((_) => null),
      );
    }
    final date = section.airedAt[id];
    final episode = number != null && id.startsWith('anilist:')
        ? '$id:s1:e$number'
        : resume?.episodeId;
    final latest =
        number != null && episode != null && section.key == 'latest_episodes'
        ? ContinueWatchingItem(
            animeId: id,
            episodeId: episode,
            animeTitle: card.displayTitle,
            seasonNumber: 1,
            episodeNumber: number,
            progressSeconds: 0,
            updatedAt: date ?? DateTime.now(),
            airedAt: date,
            coverImageUrl: card.coverImageUrl,
            bannerImageUrl: card.bannerImageUrl,
            durationSeconds: resume?.episodeId == episode
                ? resume?.durationSeconds
                : null,
          )
        : null;
    final mark = latest == null
        ? null
        : () => ref.read(markEpisodeWatchedProvider)(latest);
    final poster = PosterCard(
      compact: AppShell.isPhone(context) && !observe,
      key: ValueKey((id, number)),
      card: card,
      badge: number == null ? null : 'ÉP. $number',
      subtitle: date == null ? viewing?.label(card) : releaseDate(date),
      progress: card.isMovie
          ? resume?.progress ?? viewing?.fraction(card)
          : viewing?.fraction(card),
      progressLabel: date == null ? null : viewing?.label(card),
      onTap: () => context.push('/catalog/$id', extra: card),
      onMarkWatched: mark,
      onPlay: episode == null
          ? null
          : () => context.push('/player/$episode?animeId=$id'),
    );
    return latest == null
        ? AnimeContextMenu(card: card, child: poster)
        : ContinueWatchingContextMenu(
            item: latest,
            onMarkWatched: mark,
            child: poster,
          );
  }
}

class _SeeAll extends StatelessWidget {
  const _SeeAll({required this.section});
  final HomeSection section;

  @override
  Widget build(BuildContext context) => TextButton(
    style: AppShell.isPhone(context)
        ? TextButton.styleFrom(
            foregroundColor: context.palette.galleryAccent,
            textStyle: Theme.of(context).textTheme.labelMedium,
            minimumSize: const Size(48, 48),
            padding: const EdgeInsets.only(left: 8),
            visualDensity: VisualDensity.standard,
          )
        : null,
    onPressed: () => context.push(
      '/home/category/${Uri.encodeComponent(section.key)}',
      extra: section,
    ),
    child: const Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('Voir tout'),
        Icon(Icons.chevron_right_rounded, size: 19),
      ],
    ),
  );
}

class CategoryScreen extends ConsumerStatefulWidget {
  const CategoryScreen({super.key, required this.initial});
  final HomeSection initial;
  @override
  ConsumerState<CategoryScreen> createState() => _CategoryScreenState();
}

class _CategoryScreenState extends ConsumerState<CategoryScreen> {
  final _extra = <String, AnimeCard>{};
  final _scroll = ScrollController();
  int _page = 2;
  bool _loading = false, _failed = false, _more = false;
  String get keyName => widget.initial.key;

  @override
  void initState() {
    super.initState();
    _more =
        const {'top_month', 'current_season', 'movies'}.contains(keyName) &&
        ref.read(homeRepositoryProvider) is LocalCatalog;
    _scroll.addListener(_checkPage);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _checkPage() {
    if (mounted &&
        _more &&
        !_failed &&
        !_loading &&
        _scroll.hasClients &&
        _scroll.position.extentAfter < 300) {
      _load();
    }
  }

  Future<void> _load() async {
    if (!_more || _loading || !mounted) return;
    final repo = ref.read(homeRepositoryProvider);
    if (repo is! LocalCatalog) return;
    final revision = ref.read(searchRevisionProvider);
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final page = await repo.categoryPage(keyName, _page);
      if (!mounted ||
          ref.read(homeRepositoryProvider) != repo ||
          ref.read(searchRevisionProvider) != revision) {
        return;
      }
      setState(() {
        for (final card in page.items) {
          _extra[card.id] = card;
        }
        _more = page.hasNext;
        _page++;
      });
      if (_more) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _checkPage());
      }
    } on Exception {
      if (mounted && ref.read(searchRevisionProvider) == revision) {
        setState(() => _failed = true);
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final sections = ref.watch(homeSectionsProvider).valueOrNull;
    final section = keyName == galleryDiscoveries
        ? ref.watch(
            AppShell.isPhone(context) ? forYouProvider : desktopForYouProvider,
          )
        : sections?.where((s) => s.key == keyName).firstOrNull ??
              (sections == null
                  ? widget.initial
                  : HomeSection(key: keyName, title: widget.initial.title));
    ref.listen(searchRevisionProvider, (_, _) {
      setState(() {
        _extra.clear();
        _failed = false;
        _page = 2;
        _more = const {
          'top_month',
          'current_season',
          'movies',
        }.contains(keyName);
      });
    });
    final episodes = switch (keyName) {
      'resume' =>
        ref.watch(continueWatchingProvider).valueOrNull ??
            const <ContinueWatchingItem>[],
      'up_next' =>
        ref.watch(nextEpisodesProvider).valueOrNull ??
            const <ContinueWatchingItem>[],
      _ => null,
    };
    final rail = episodes == null
        ? null
        : _episodeRail(context, ref, episodes, upNext: keyName == 'up_next');
    final index = _extra.isEmpty
        ? null
        : ref.watch(browseIndexProvider).valueOrNull;
    final progress = ref.watch(viewingProvider).valueOrNull;
    final cards = seriesCards(
      {
        for (final c in section.items) c.id: c,
        for (final id in _extra.keys)
          if (index?[id] case final card?) id: card,
      }.values.where((card) => progress?[card.id]?.hide(card) != true),
    );
    final count = episodes?.length ?? cards.length;
    final scale = MediaQuery.textScalerOf(context);
    final gutter = MediaQuery.sizeOf(context).width < 720
        ? Space.md
        : Space.gutter;
    return EscapeBack(
      child: Scaffold(
        backgroundColor: context.palette.canvas,
        body: SafeArea(
          child: NotificationListener<ScrollMetricsNotification>(
            onNotification: (event) {
              if (event.depth == 0 && _more) {
                WidgetsBinding.instance.addPostFrameCallback(
                  (_) => _checkPage(),
                );
              }
              return false;
            },
            child: CustomScrollView(
              controller: _scroll,
              slivers: [
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(
                    gutter,
                    AppShell.topInset,
                    gutter,
                    Space.lg,
                  ),
                  sliver: SliverToBoxAdapter(
                    child: Row(
                      children: [
                        BackButton(onPressed: () => pageBack(context)),
                        const SizedBox(width: Space.sm),
                        Expanded(
                          child: Text(
                            keyName == 'top_month'
                                ? 'Tendances'
                                : section.title,
                            style: Theme.of(context).textTheme.headlineMedium,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                SliverPadding(
                  padding: EdgeInsets.symmetric(horizontal: gutter),
                  sliver: SliverLayoutBuilder(
                    builder: (context, constraints) {
                      final width = constraints.crossAxisExtent;
                      final columns = math.max(
                        1,
                        ((width + Space.md) /
                                ((rail == null ? 160 : 290) + Space.md))
                            .floor(),
                      );
                      final cell = (width - (columns - 1) * Space.md) / columns;
                      return SliverGrid.builder(
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: columns,
                          crossAxisSpacing: Space.md,
                          mainAxisSpacing: Space.md,
                          mainAxisExtent: rail == null
                              ? cell / MediaRatio.poster + scale.scale(76)
                              : cell / MediaRatio.thumbnail +
                                    Space.md +
                                    scale.scale(52),
                        ),
                        itemCount: count,
                        itemBuilder: (_, index) => rail == null
                            ? _HomePoster(
                                section: section,
                                initial: cards[index],
                                observe: true,
                              )
                            : rail.tile(episodes![index]),
                      );
                    },
                  ),
                ),
                if (count == 0)
                  const SliverToBoxAdapter(
                    child: Center(child: Text('Aucun épisode pour le moment.')),
                  ),
                if (_more && (_loading || _failed))
                  SliverToBoxAdapter(
                    child: Center(
                      child: _failed
                          ? TextButton.icon(
                              onPressed: _load,
                              icon: const Icon(Icons.refresh),
                              label: const Text('Réessayer'),
                            )
                          : const NyanimLoading('Chargement…', inline: true),
                    ),
                  ),
                const SliverToBoxAdapter(child: SizedBox(height: Space.xxxl)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
