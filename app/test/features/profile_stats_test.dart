/// Aucun chiffre du profil ne doit être coupé.
///
/// Les quatre tuiles vivaient dans une grille à rapport de forme imposé,
/// elle-même logée dans la hauteur restante du bloc. Quand cette hauteur ne
/// suffisait pas au rapport demandé, la seconde rangée passait sous le bord :
/// « Œuvres suivies 10 » et « Terminées 4 » se lisaient coupés en deux.
///
/// Ces mesures fixent le contrat — les quatre valeurs sont peintes, entières,
/// et dans les bornes du bloc — sur les tailles de fenêtre où l'écran bascule
/// entre ses deux dispositions.
library;

import 'package:anima/core/theme/app_theme.dart';
import 'package:anima/domain/entities/anime.dart';
import 'package:anima/domain/entities/user_anime_state.dart';
import 'package:anima/features/home/home_controller.dart';
import 'package:anima/features/library/library_screen.dart';
import 'package:anima/features/profile/profile_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

UserAnimeState _etat(
  String id,
  WatchStatus statut, {
  int episodes = 28,
  int secondes = 3600,
}) => UserAnimeState(
  animeId: id,
  status: statut,
  totalWatchTimeSeconds: secondes,
  episodesWatched: episodes,
  updatedAt: DateTime(2026, 9, 4),
);

/// Dix œuvres, dont quatre terminées : les chiffres de la capture.
final _etats = [
  for (var i = 0; i < 6; i++) _etat('a$i', WatchStatus.watching),
  for (var i = 0; i < 4; i++) _etat('b$i', WatchStatus.completed),
];

final _catalogue = {
  for (var i = 0; i < 6; i++)
    'a$i': AnimeCard(
      id: 'a$i',
      canonicalTitle: 'Alpha $i',
      kind: 'tv',
      status: 'releasing',
      genres: const ['Action', 'Aventure'],
    ),
  for (var i = 0; i < 4; i++)
    'b$i': AnimeCard(
      id: 'b$i',
      canonicalTitle: 'Bravo $i',
      kind: 'movie',
      status: 'finished',
    ),
};

Future<void> _poser(WidgetTester tester, Size fenetre) async {
  tester.view.physicalSize = fenetre;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        libraryProvider.overrideWith((ref) => Stream.value(_etats)),
        libraryCardsProvider.overrideWith((ref) => Stream.value(_catalogue)),
        continueWatchingProvider.overrideWith((ref) => Stream.value(const [])),
        currentUserProvider.overrideWith(
          (ref) async => {'display_name': 'Emile'},
        ),
      ],
      child: MaterialApp(
        theme: AppTheme.dark(),
        home: const Scaffold(body: ProfileScreen()),
      ),
    ),
  );
  await tester.pump();
}

/// Le bloc qui contient une tuile, repéré par son titre.
Rect _blocDe(WidgetTester tester, String titre) {
  final tuile = find.ancestor(
    of: find.text(titre),
    matching: find.byType(Container),
  );
  return tester.getRect(tuile.first);
}

void main() {
  // Deux largeurs de part et d'autre du seuil où l'écran passe de deux
  // colonnes à une seule : c'est là que la hauteur disponible change.
  for (final (nom, fenetre) in [
    ('large', const Size(1440, 900)),
    ('étroite', const Size(900, 1000)),
  ]) {
    testWidgets('les quatre chiffres sont peints en entier — $nom', (
      tester,
    ) async {
      await _poser(tester, fenetre);

      // Les intitulés et leurs valeurs.
      expect(find.text('Épisodes vus'), findsOneWidget);
      expect(find.text('Œuvres suivies'), findsOneWidget);
      expect(find.text('Terminées'), findsOneWidget);
      expect(find.text('10'), findsWidgets);
      expect(find.text('4'), findsWidgets);

      // La rangée du bas est **entièrement** dans la fenêtre : c'est elle
      // qui débordait, et un simple `findsOneWidget` ne l'aurait pas vu —
      // un widget rendu hors cadre est trouvé quand même.
      final bas = _blocDe(tester, 'Œuvres suivies');
      expect(bas.bottom, lessThanOrEqualTo(fenetre.height));
      expect(bas.height, greaterThan(60), reason: 'tuile écrasée');
    });
  }

  testWidgets('les deux tuiles d\'une rangée ont la même hauteur', (
    tester,
  ) async {
    // « Œuvres suivies » n'a pas toujours de ligne de détail, « Terminées »
    // si. Sans alignement, la rangée ressemble à un défaut plutôt qu'à une
    // différence de contenu.
    await _poser(tester, const Size(1440, 900));

    expect(
      _blocDe(tester, 'Œuvres suivies').height,
      _blocDe(tester, 'Terminées').height,
    );
  });

  testWidgets('un compte vide n\'affiche pas de pourcentage inventé', (
    tester,
  ) async {
    // Diviser par zéro n'a pas de sens, et « 0 % du suivi » sur une
    // bibliothèque vide dirait quelque chose de faux.
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          libraryProvider.overrideWith(
            (ref) => Stream.value(const <UserAnimeState>[]),
          ),
          libraryCardsProvider.overrideWith(
            (ref) => Stream.value(const <String, AnimeCard>{}),
          ),
          currentUserProvider.overrideWith(
            (ref) async => {'display_name': 'Emile'},
          ),
          continueWatchingProvider.overrideWith(
            (ref) => Stream.value(const []),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const Scaffold(body: ProfileScreen()),
        ),
      ),
    );
    await tester.pump();

    expect(find.textContaining('% du suivi'), findsNothing);
    expect(find.text('bibliothèque vide'), findsOneWidget);
  });
}
