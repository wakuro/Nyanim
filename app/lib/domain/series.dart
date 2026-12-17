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

/// L'ordre vient du contexte (pertinence, sortie, dernière reprise…).
List<T> distinctSeries<T>(Iterable<T> items, String Function(T) id) {
  final seen = <String>{};
  return items.where((item) => seen.add(seriesKey(id(item)))).toList();
}

List<AnimeCard> seriesCards(Iterable<AnimeCard> cards) =>
    distinctSeries(cards, (c) => c.id);
