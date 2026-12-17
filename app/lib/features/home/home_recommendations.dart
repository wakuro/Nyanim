part of 'home_controller.dart';

/// Une visite dure tant que l'accueil ou sa grille est monté. Ni une écriture
/// du catalogue, ni le retour d'une fiche ne relisent les dernières sélections.
final _visitProvider = Provider.autoDispose<_Visit?>((ref) {
  final profile = ref.watch(profileKeyProvider);
  if (!ref.watch(heroTasteProvider.select((taste) => taste != null))) {
    return null;
  }
  final controller = ref.read(heroTasteProvider.notifier);
  final prefs =
      controller._cachedPreferences ??
      ref.watch(_preferencesProvider).valueOrNull;
  if (prefs == null && ref.watch(_preferencesProvider).isLoading) return null;
  final visit = _Visit(prefs, profile);
  // Un choix explicite peut changer le classement en cours de visite.
  // Garder l'historique d'avant la visite pour ne pas pénaliser ses favoris.
  ref.listen(heroTasteProvider, (_, _) {
    for (final rotation in [
      visit.posters,
      visit.banners,
      visit.mobileRail,
      visit.desktopRail,
    ]) {
      rotation._order = const [];
    }
  });
  return visit;
});

final _preferencesProvider = FutureProvider<SharedPreferences?>(
  (ref) => ref.read(heroTasteProvider.notifier)._preferences(),
);

class _Visit {
  _Visit(SharedPreferences? prefs, String profile)
    : posters = _Rotation(prefs, 'home.posters.$profile'),
      banners = _Rotation(prefs, 'home.banners.$profile'),
      mobileRail = _Rotation(prefs, 'home.discoveries.phone.$profile'),
      desktopRail = _Rotation(prefs, 'home.discoveries.desktop.$profile');

  final _Rotation posters, banners, mobileRail, desktopRail;
}

class _Rotation {
  _Rotation(this._prefs, this._key)
    : _history = _prefs?.getStringList(_key) ?? const [];

  final SharedPreferences? _prefs;
  final String _key;
  final List<String> _history;
  List<String> _order = const [];

  /// Les identifiants mémorisés ne fournissent jamais de fiches. Le flux de
  /// l'accueil reste l'unique autorité sur la VOSTFR et la progression.
  List<AnimeCard> select(
    List<AnimeCard> ranked,
    int limit, {
    bool all = false,
  }) {
    final available = {for (final c in ranked) seriesKey(c.id): c};
    final items = <AnimeCard>[];
    for (final id in _order) {
      if (available.remove(id) case final card?) items.add(card);
    }
    // D'abord les nouveautés, dans l'ordre personnalisé. Les œuvres déjà
    // proposées reviennent des plus anciennes aux plus récentes.
    final recent = <AnimeCard>[];
    for (final id in _history) {
      if (available.remove(id) case final card?) recent.add(card);
    }
    items.addAll(available.values);
    items.addAll(recent);
    final result = all ? items : items.take(limit).toList();
    final next = [for (final c in result) seriesKey(c.id)];
    final shown = next.take(limit).toList();
    if (shown.isNotEmpty && !listEquals(shown, _order.take(limit).toList())) {
      // La tête passe en dernier même si tout le catalogue tient à l'écran.
      final history = <String>{..._history}..removeAll(shown);
      history.addAll(shown.skip(1));
      history.add(shown.first);
      // Conserver un tour complet, sinon les premières tendances évincées
      // de l'historique repassent devant les œuvres encore inédites.
      final capacity = ranked.length + limit;
      final bounded = history.skip(
        (history.length - capacity).clamp(0, history.length),
      );
      _prefs?.setStringList(_key, bounded.toList()).ignore();
    }
    _order = next;
    return result;
  }
}

const discoveryLimit = 20;

HomeSection _forYou(Ref ref, {required bool phone}) {
  const empty = HomeSection(key: galleryDiscoveries, title: 'Pour toi');
  final visit = ref.watch(_visitProvider);
  final taste = ref.watch(heroTasteProvider);
  if (visit == null || taste == null) return empty;
  final sections = ref.watch(homeSectionsProvider).valueOrNull ?? const [];
  final watching = ref.watch(continueWatchingProvider).valueOrNull ?? const [];
  final known = {
    ...taste.loved.map(seriesKey),
    for (final item in watching) seriesKey(item.animeId),
  };
  final featured = ref.watch(
    phone ? visibleGalleryProvider : heroItemsProvider,
  );
  final excluded = {
    ...known,
    ...taste.disliked.map(seriesKey),
    for (final card in featured) seriesKey(card.id),
  };
  final favorites = ref.read(heroTasteProvider.notifier).genresFor(taste.loved);
  final related = {
    for (final card in sections.expand((s) => s.items))
      if (known.contains(seriesKey(card.id))) ...genreKeys(card.genres),
  };
  int score(AnimeCard card) => genreKeys(card.genres).fold(0, (value, genre) {
    if (favorites.contains(genre)) return value + 2;
    return related.contains(genre) ? value + 1 : value;
  });
  final suggestions = sections
      .where((s) => s.key == 'for_you')
      .expand((s) => s.items);
  final candidates = [
    ...suggestions,
    ...ref.watch(_availablePostersProvider),
  ].where((c) => excluded.add(seriesKey(c.id)));
  final ranked =
      [
        for (final (i, card) in candidates.indexed)
          (card: card, rank: i, score: score(card)),
      ]..sort(
        (a, b) => a.score == b.score
            ? a.rank.compareTo(b.rank)
            : b.score.compareTo(a.score),
      );
  final rotation = phone ? visit.mobileRail : visit.desktopRail;
  return HomeSection(
    key: empty.key,
    title: empty.title,
    items: rotation.select(
      [for (final entry in ranked) entry.card],
      discoveryLimit,
      all: true,
    ),
  );
}
