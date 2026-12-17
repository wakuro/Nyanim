part of 'first_run.dart';

class _Choices extends ConsumerStatefulWidget {
  const _Choices({
    required this.wide,
    required this.chosen,
    required this.changed,
  });
  final bool wide;
  final Map<String, AnimeCard> chosen;
  final VoidCallback changed;
  @override
  ConsumerState<_Choices> createState() => _ChoicesState();
}

class _ChoicesState extends ConsumerState<_Choices> {
  final input = TextEditingController();
  Timer? debounce;
  bool searching = false;
  List<AnimeCard> results = [];
  int revision = 0;

  @override
  void dispose() {
    debounce?.cancel();
    input.dispose();
    super.dispose();
  }

  void search(String value) {
    final request = ++revision;
    debounce?.cancel();
    final term = value.trim();
    setState(() {
      results = [];
      searching = term.length >= 2;
    });
    if (!searching) return;
    debounce = Timer(const Duration(milliseconds: 110), () async {
      try {
        final repo = ref.read(catalogRepositoryProvider);
        final first = repo.search(term);
        final all = repo.searchEverywhere(term);
        all.ignore();
        final response = await first;
        if (!mounted || request != revision) return;
        setState(() {
          results = response.valueOrNull ?? [];
          searching = results.isEmpty;
        });
        final hits = (await all).valueOrNull;
        if (mounted && request == revision && hits != null) {
          final local = {for (final c in results) c.id: c};
          results = TitleSearch(term)
              .results(
                local,
                hits.where((h) => h.isCatalogued).toList(),
                SearchKind.all,
                catalogMatches: local.keys.toSet(),
              )
              .map((hit) => local[hit.animeId] ?? hit.toCard())
              .toList();
        }
      } catch (_) {
        /* La sélection embarquée fonctionne aussi hors ligne. */
      }
      if (mounted && request == revision) setState(() => searching = false);
    });
  }

  void toggle(AnimeCard card) {
    final chosen = widget.chosen;
    final selected = chosen.keys
        .where((id) => seriesKey(id) == seriesKey(card.id))
        .firstOrNull;
    if (selected != null) {
      chosen.remove(selected);
    } else {
      if (chosen.length >= kTasteMaxPerSide) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              '5 œuvres maximum. Retire une affiche pour en choisir une autre.',
            ),
          ),
        );
        return;
      }
      chosen[card.id] = card;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    widget.changed();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final query = input.text.trim();
    final matcher = TitleSearch(query);
    final cards = <String, AnimeCard>{
      for (final c in [...starterCards.values, ...widget.chosen.values])
        if (query.isEmpty || matcher.matches(c)) c.id: c,
      for (final c in results)
        if (!starterCards.containsKey(c.id) ||
            !matcher.matches(starterCards[c.id]!))
          c.id: c,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: input,
          onChanged: search,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            hintText: 'Rechercher une œuvre',
            filled: true,
            fillColor: p.surfaceRaised,
            prefixIcon: const Icon(Icons.search_rounded),
            suffixIcon: query.isEmpty
                ? null
                : IconButton(
                    tooltip: 'Effacer',
                    icon: const Icon(Icons.close),
                    onPressed: () {
                      input.clear();
                      search('');
                    },
                  ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(26),
              borderSide: BorderSide.none,
            ),
          ),
        ),
        SizedBox(
          height: 16,
          child: searching
              ? const Center(child: LinearProgressIndicator(minHeight: 2))
              : null,
        ),
        if (cards.isEmpty && !searching)
          const Padding(
            padding: EdgeInsets.only(top: 30),
            child: Text(
              'Aucune œuvre trouvée. Essaie un autre titre ou efface ta recherche.',
              textAlign: TextAlign.center,
            ),
          ),
        LayoutBuilder(
          builder: (context, c) {
            final cols = widget.wide
                ? 5
                : c.maxWidth < 280
                ? 2
                : 3;
            final gap = widget.wide ? 14.0 : 10.0;
            final width = (c.maxWidth - gap * (cols - 1)) / cols;
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                for (final card in seriesCards(cards.values))
                  SizedBox(
                    width: width - .01,
                    height: width * 1.5,
                    child: _Pick(
                      key: ValueKey(card.id),
                      card: card,
                      selected: widget.chosen.keys.any(
                        (id) => seriesKey(id) == seriesKey(card.id),
                      ),
                      onTap: () => toggle(card),
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _Pick extends StatelessWidget {
  const _Pick({
    super.key,
    required this.card,
    required this.selected,
    required this.onTap,
  });
  final AnimeCard card;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      label: card.displayTitle,
      button: true,
      selected: selected,
      child: Tooltip(
        message: card.displayTitle,
        excludeFromSemantics: true,
        child: Material(
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              _Poster(card),
              if (selected)
                DecoratedBox(
                  decoration: BoxDecoration(
                    border: Border.all(width: 3, color: p.galleryAccent),
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              Positioned(
                top: 6,
                right: 6,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: selected ? p.galleryAccent : Colors.black54,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: selected ? p.galleryAccent : Colors.white70,
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(3),
                    child: Icon(
                      selected ? Icons.check_rounded : Icons.add_rounded,
                      size: 18,
                      color: selected
                          ? Theme.of(context).colorScheme.onPrimary
                          : Colors.white,
                    ),
                  ),
                ),
              ),
              Material(
                type: MaterialType.transparency,
                child: InkWell(onTap: onTap),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Poster extends StatelessWidget {
  const _Poster(this.card);
  final AnimeCard card;
  @override
  Widget build(BuildContext context) {
    final url = card.coverImageUrl;
    if (url != null && url.startsWith('assets/welcome/')) {
      return Image.asset(url, fit: BoxFit.cover, excludeFromSemantics: true);
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        SmartImage(url: url),
        Align(
          alignment: Alignment.bottomCenter,
          child: Container(
            width: double.infinity,
            color: Colors.black87,
            padding: const EdgeInsets.all(6),
            child: Text(
              card.displayTitle,
              style: const TextStyle(color: Colors.white, fontSize: 12),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
      ],
    );
  }
}

class _Fan extends StatelessWidget {
  const _Fan(this.cards);
  final List<AnimeCard> cards;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) {
      final w = math.min(108.0, c.maxWidth * .31);
      return SizedBox(
        height: w * 1.5 + 84,
        child: Stack(
          alignment: Alignment.center,
          children: [
            for (final (i, side) in [(2, -1), (1, 1), (0, 0)])
              Transform.translate(
                offset: Offset(w * .76 * side, side == 0 ? -5 : 5),
                child: Transform.rotate(
                  angle: side * .155,
                  child: Material(
                    elevation: 8,
                    borderRadius: BorderRadius.circular(14),
                    clipBehavior: Clip.antiAlias,
                    child: SizedBox(
                      width: w,
                      height: w * 1.5,
                      child: _Poster(cards[i]),
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
    },
  );
}
