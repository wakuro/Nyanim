part of 'catalog_screen.dart';

String _episodeCount(int count) => '$count épisode${count > 1 ? 's' : ''}';

class _EpisodeViewButton extends StatelessWidget {
  const _EpisodeViewButton({
    required this.count,
    required this.rail,
    required this.onPressed,
  });

  final int count;
  final bool rail;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: onPressed,
    style: TextButton.styleFrom(
      foregroundColor: context.palette.galleryAccent,
      padding: EdgeInsets.zero,
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Text(
            _episodeCount(count),
            semanticsLabel: rail
                ? 'Voir les ${_episodeCount(count)} en détail'
                : 'Afficher le rail',
            style: Theme.of(context).textTheme.titleSmall
                ?.copyWith(color: context.palette.galleryAccent),
          ),
        ),
        Icon(
          rail ? Icons.chevron_right_rounded : Icons.expand_less_rounded,
          size: 20,
        ),
      ],
    ),
  );
}

class _EpisodeRail extends StatefulWidget {
  const _EpisodeRail({
    super.key,
    required this.episodes,
    required this.resume,
    required this.tile,
    required this.onVisible,
  });

  final List<Episode> episodes;
  final Episode? resume;
  final Widget Function(int) tile;
  final ValueChanged<Episode>? onVisible;

  @override
  State<_EpisodeRail> createState() => _EpisodeRailState();
}

class _EpisodeRailState extends State<_EpisodeRail> {
  static const _gap = 10.0;
  ScrollController? _controller;

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context).width;
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final width =
        ((screen - _portraitGutter) / 2 - 20).clamp(140.0, 220.0) *
        scale.clamp(1.0, 1.5);
    final extent = width + _gap;
    final episodes = widget.episodes;
    if (_controller == null) {
      final start = episodes.indexWhere((e) => e.id == widget.resume?.id);
      _controller = ScrollController(
        initialScrollOffset: start > 0 ? start * extent : 0,
      );
    }
    return Padding(
      padding: const EdgeInsets.only(left: _portraitGutter),
      child: SizedBox(
        height: EpisodeTile.railExtentFor(width, scale),
        child: CustomScrollView(
          // Le passage en paysage du lecteur démonte le rail. Restaurer la
          // position choisie même si la reprise a changé pendant la lecture.
          key: PageStorageKey((episodes.first.id, extent)),
          scrollDirection: Axis.horizontal,
          controller: _controller,
          slivers: [
            SliverLayoutBuilder(
              builder: (context, constraints) {
                final index = (constraints.scrollOffset / extent).floor().clamp(
                  0,
                  episodes.length - 1,
                );
                widget.onVisible?.call(episodes[index]);
                return SliverPadding(
                  padding: const EdgeInsets.only(right: _portraitGutter - _gap),
                  sliver: SliverFixedExtentList.builder(
                    itemExtent: extent,
                    itemCount: episodes.length,
                    itemBuilder: (_, i) => Padding(
                      padding: const EdgeInsets.only(right: _gap),
                      child: widget.tile(i),
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
