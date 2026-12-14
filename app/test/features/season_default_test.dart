/// Une fiche s'ouvre là où on en est, pas au début.
///
/// Elle ouvrait la première saison peuplée quoi qu'on ait regardé. Sur une
/// œuvre dont on a vu les trois premières saisons, cela veut dire retomber
/// sur la saison 1 à chaque visite et remonter à la main jusqu'à celle qu'on
/// suit — vingt-quatre épisodes par saison, quatre saisons.
library;

import 'package:anima/domain/entities/anime.dart';
import 'package:anima/domain/entities/episode.dart';
import 'package:anima/domain/entities/user_anime_state.dart';
import 'package:anima/features/catalog/catalog_screen.dart';
import 'package:flutter_test/flutter_test.dart';

Episode _ep(int saison, int numero) => Episode(
  id: 's$saison-e$numero',
  seasonNumber: saison,
  episodeNumber: numero,
);

UserEpisodeProgress _vu(String id, {bool termine = true, int secondes = 0}) =>
    UserEpisodeProgress(
      episodeId: id,
      animeId: 'a',
      progressSeconds: secondes,
      isCompleted: termine,
      updatedAt: DateTime(2026, 9, 4),
    );

/// Quatre saisons de trois épisodes, plus deux hors-série.
final _episodes = [
  for (var s = 1; s <= 4; s++)
    for (var e = 1; e <= 3; e++) _ep(s, e),
  _ep(0, 1),
  _ep(0, 2),
];

final _saisons = [
  for (var s = 0; s <= 4; s++)
    AnimeSeasonInfo(seasonNumber: s, episodeCount: s == 0 ? 2 : 3),
];

int _defaut(Map<String, UserEpisodeProgress> progression) => defaultSeason(
  episodes: _episodes,
  progress: progression,
  seasons: _saisons,
);

void main() {
  test('sans rien de vu, on ouvre la première saison', () {
    expect(_defaut(const {}), 1);
  });

  test('trois saisons vues ouvrent la quatrième', () {
    // Le cas signalé : la fiche revenait en saison 1.
    final progression = {
      for (var s = 1; s <= 3; s++)
        for (var e = 1; e <= 3; e++) 's$s-e$e': _vu('s$s-e$e'),
    };
    expect(_defaut(progression), 4);
  });

  test('un épisode en cours l\'emporte sur tout le reste', () {
    final progression = {
      for (var s = 1; s <= 3; s++)
        for (var e = 1; e <= 3; e++) 's$s-e$e': _vu('s$s-e$e'),
      // Repris au milieu de la saison 2 : c'est là qu'on s'est arrêté, même
      // si des épisodes plus récents ont été marqués vus.
      's2-e2': _vu('s2-e2', termine: false, secondes: 640),
    };
    expect(_defaut(progression), 2);
  });

  test('tout vu ouvre la dernière saison, pas la première', () {
    // La demande explicite : une œuvre finie s'ouvre là où on l'a laissée.
    final progression = {for (final e in _episodes) e.id: _vu(e.id)};
    expect(_defaut(progression), 4);
  });

  test('des hors-série jamais vus ne détournent pas l\'ouverture', () {
    // La saison 0 vient en tête dans l'ordre des numéros. Sans traitement
    // particulier, deux OAV ignorés auraient renvoyé sur l'onglet OAV une
    // œuvre dont on suit la saison 4.
    final progression = {
      for (var s = 1; s <= 4; s++)
        for (var e = 1; e <= 3; e++) 's$s-e$e': _vu('s$s-e$e'),
    };
    expect(_defaut(progression), 4);
  });

  test('une saison déclarée mais vide n\'est jamais ouverte', () {
    // Le décompte d'une saison vient de TMDB et dépasse souvent ce qui a été
    // rapproché côté sources : ouvrir dessus donnait une fiche sans un seul
    // épisode et rien pour comprendre pourquoi.
    expect(
      defaultSeason(
        episodes: [_ep(2, 1), _ep(2, 2)],
        progress: const {},
        seasons: [
          const AnimeSeasonInfo(seasonNumber: 1, episodeCount: 12),
          const AnimeSeasonInfo(seasonNumber: 2, episodeCount: 12),
        ],
      ),
      2,
    );
  });

  test('une œuvre qui n\'a que des hors-série les ouvre', () {
    expect(
      defaultSeason(
        episodes: [_ep(0, 1)],
        progress: const {},
        seasons: [const AnimeSeasonInfo(seasonNumber: 0, episodeCount: 1)],
      ),
      0,
    );
  });

  test('une fiche encore sans épisodes ne plante pas', () {
    // L'état des premières secondes : le serveur cherche encore.
    expect(
      defaultSeason(episodes: const [], progress: const {}, seasons: _saisons),
      0,
    );
    expect(
      defaultSeason(episodes: const [], progress: const {}, seasons: const []),
      1,
    );
  });
}
