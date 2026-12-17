import 'entities/anime.dart';

part 'series_data.dart';

/// Identité de présentation uniquement. Le suivi, les preuves et les versions
/// restent toujours rattachés à la fiche originale, y compris pour les parties.
class SeriesPart {
  const SeriesPart(this.ids, this.index, this.season, this.label);
  final List<String> ids;
  final int index;
  final int season;
  final String label;
  String get id => ids[index];
}

final _parts = _buildIndex();

Map<String, SeriesPart> _buildIndex() {
  final parts = <String, SeriesPart>{};
  for (final group in _groups) {
    final ids = List<String>.unmodifiable(group.map((e) => 'anilist:${e.$2}'));
    var part = 0;
    for (final (i, entry) in group.indexed) {
      final season = entry.$1;
      part = i > 0 && group[i - 1].$1 == season ? part + 1 : 1;
      final split =
          part > 1 || i + 1 < group.length && group[i + 1].$1 == season;
      final label = split ? 'Saison $season · Partie $part' : 'Saison $season';
      parts[ids[i]] = SeriesPart(ids, i, season, label);
    }
  }
  return parts;
}

SeriesPart? seriesPart(String id) => _parts[id];
String seriesKey(String id) => _parts[id]?.ids.first ?? id;

/// Une suite récente peut pointer vers une série déjà indexée. Ne pas choisir
/// entre deux groupes concurrents sur la seule base de leur titre.
SeriesPart? seriesAnchor(String id, Iterable<AnimeCard> related) {
  final current = seriesPart(id);
  if (current != null) return current;
  final groups = {
    for (final c in related)
      if (_parts.containsKey(c.id)) seriesKey(c.id),
  };
  return groups.length == 1 ? seriesPart(groups.single) : null;
}

typedef SeasonChoice = ({String id, String label});

/// Les liens supplémentaires ne modifient ni la clé de suivi ni l'autoplay.
List<SeasonChoice> seasonChoices(
  String id,
  String title,
  List<AnimeCard> related,
) {
  final anchor = seriesAnchor(id, related);
  final indexed = anchor?.ids ?? const <String>[];
  final labels = <String, String>{
    for (final c in related)
      if (seriesPart(c.id) == null && !c.isMovie) c.id: c.displayTitle,
    if (!indexed.contains(id)) id: title,
  };
  final result = <SeasonChoice>[];
  // Un numéro explicite peut combler un trou entre deux saisons connues.
  // Une partie ou une suite non numérotée garde son titre officiel.
  final suffix = RegExp(
    r'\s+(?:(?:season|saison)\s+)?([1-9]\d?)$',
    caseSensitive: false,
  );
  var previous = 0;
  for (final key in indexed) {
    final part = seriesPart(key)!;
    for (var n = previous + 1; n < part.season; n++) {
      final matches = labels.keys
          .where((key) => suffix.firstMatch(labels[key]!)?[1] == '$n')
          .toList();
      if (matches.length == 1) {
        result.add((id: matches.single, label: 'Saison $n'));
        labels.remove(matches.single);
      }
    }
    result.add((id: key, label: part.label));
    previous = part.season;
  }
  for (final entry in labels.entries) {
    result.add((id: entry.key, label: entry.value));
  }
  return result;
}

/// L'ordre vient du contexte (pertinence, sortie, dernière reprise…).
List<T> distinctSeries<T>(Iterable<T> items, String Function(T) id) {
  final seen = <String>{};
  return items.where((item) => seen.add(seriesKey(id(item)))).toList();
}

List<AnimeCard> seriesCards(Iterable<AnimeCard> cards) =>
    distinctSeries(cards, (c) => c.id);
