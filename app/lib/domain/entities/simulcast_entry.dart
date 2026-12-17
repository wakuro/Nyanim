import 'anime.dart';

/// Une date seule ne doit pas écraser une heure de diffusion connue.
List<SimulcastEntry> mergeAirings(Iterable<SimulcastEntry> entries) {
  final merged = <(String, Object), SimulcastEntry>{};
  for (final e in entries) {
    final key = (e.anime.id, e.episodeNumber ?? e.airsAt);
    if (e.timeIsEstimated || merged[key]?.timeIsEstimated != true) {
      merged[key] = e;
    }
  }
  return merged.values.toList()..sort((a, b) => a.airsAt.compareTo(b.airsAt));
}

/// Une case du planning de diffusion.
///
/// Le serveur déduit l'heure des publications passées : TMDB ne donne qu'une
/// date, et l'heure qu'il y accole est une convention. Quand les relevés sont
/// trop rares pour conclure, [timeIsEstimated] est faux et l'écran s'abstient
/// d'annoncer une heure qu'il ne connaît pas.
class SimulcastEntry {
  const SimulcastEntry({
    required this.anime,
    required this.airsAt,
    this.episodeNumber,
    this.timeIsEstimated = false,
  });

  final AnimeCard anime;

  /// Date **et heure** de diffusion, en heure locale.
  final DateTime airsAt;
  final int? episodeNumber;

  /// Vrai quand l'heure vient des sorties observées.
  final bool timeIsEstimated;

  /// 1 = lundi … 7 = dimanche (`DateTime.weekday`).
  int get weekday => airsAt.weekday;

  DateTime get day => DateTime(airsAt.year, airsAt.month, airsAt.day);
}
