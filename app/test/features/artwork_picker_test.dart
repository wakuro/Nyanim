/// Choisir une image doit se voir.
///
/// Le sélecteur restait figé après un clic : aucune marque sur la vignette
/// cliquée pendant que le serveur rapatriait l'original, et aucune une fois
/// l'image retenue — l'interface cherchait le nom de fichier TMDB dans une
/// URL qui ne le contient plus. On ne savait même pas sur quoi on avait
/// cliqué. Ces tests fixent les trois temps du geste : pendant, après, et
/// en cas d'échec.
library;

import 'dart:async';

import 'package:anima/core/di/providers.dart';
import 'package:anima/core/result.dart';
import 'package:anima/core/theme/app_theme.dart';
import 'package:anima/domain/entities/anime.dart';
import 'package:anima/domain/entities/episode.dart';
import 'package:anima/domain/repositories/catalog_repository.dart';
import 'package:anima/features/catalog/catalog_controller.dart';
import 'package:anima/features/catalog/menus/artwork_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class _Depot extends Mock implements CatalogRepository {}

const _episode = Episode(id: 'ep-1', seasonNumber: 1, episodeNumber: 4);

AnimeArtwork _vignette(String path, {bool selected = false}) => AnimeArtwork(
  kind: 'still',
  path: path,
  thumbUrl: 'https://image.tmdb.org/t/p/w300$path',
  fullUrl: 'https://image.tmdb.org/t/p/original$path',
  selected: selected,
);

EpisodeArtworkSet _jeu({required String retenue}) => EpisodeArtworkSet(
  episodeId: _episode.id,
  images: [
    _vignette('/a.jpg', selected: retenue == '/a.jpg'),
    _vignette('/b.jpg', selected: retenue == '/b.jpg'),
  ],
);

Future<void> _ouvrir(WidgetTester tester, _Depot depot) async {
  await tester.binding.setSurfaceSize(const Size(1400, 1000));
  addTearDown(() => tester.binding.setSurfaceSize(null));

  await tester.pumpWidget(
    ProviderScope(
      overrides: [catalogRepositoryProvider.overrideWithValue(depot)],
      child: MaterialApp(
        theme: AppTheme.dark(),
        home: Consumer(
          builder: (context, ref, _) => Scaffold(
            body: TextButton(
              onPressed: () => showEpisodeArtworkPicker(
                context,
                ref,
                episode: _episode,
                animeId: 'anime-1',
              ),
              child: const Text('ouvrir'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('ouvrir'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

/// Les deux libellés sous les vignettes, dans l'ordre de la grille.
List<String> _libelles(WidgetTester tester) => tester
    .widgetList<Text>(find.textContaining('sans texte'))
    .map((t) => t.data!)
    .toList();

void main() {
  late _Depot depot;

  setUp(() {
    depot = _Depot();
    when(() => depot.getAnime(any()))
        .thenAnswer((_) async => Result.err(AppFailure.unknown('hors test')));
  });

  testWidgets('la vignette cliquée se marque pendant le rapatriement, puis '
      'devient l\'image actuelle', (tester) async {
    var retenue = '/a.jpg';
    when(() => depot.getEpisodeArtwork(_episode.id))
        .thenAnswer((_) async => Result.ok(_jeu(retenue: retenue)));
    final reponse = Completer<Result<void, AppFailure>>();
    when(
      () => depot.setEpisodeOverride(
        _episode.id,
        animeId: 'anime-1',
        stillPath: '/b.jpg',
      ),
    ).thenAnswer((_) => reponse.future);

    await _ouvrir(tester, depot);
    expect(_libelles(tester), ['Actuelle · sans texte', 'sans texte']);

    await tester.tap(find.text('sans texte'));
    await tester.pump();

    // Pendant : la vignette cliquée le dit, et la ligne d'état aussi.
    expect(find.text('Application…'), findsOneWidget);
    expect(
      find.text('Récupération de l\'image en pleine définition…'),
      findsOneWidget,
    );

    retenue = '/b.jpg';
    reponse.complete(const Result.ok(null));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    // Après : la coche a changé de vignette, et le remplacement est annoncé.
    expect(_libelles(tester), ['sans texte', 'Actuelle · sans texte']);
    expect(find.text('Vignette remplacée'), findsOneWidget);
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);
  });

  testWidgets('la fiche se met à jour même si le sélecteur est déjà fermé', (
    tester,
  ) async {
    final response = Completer<Result<void, AppFailure>>();
    when(() => depot.getEpisodeArtwork(_episode.id))
        .thenAnswer((_) async => Result.ok(_jeu(retenue: '/a.jpg')));
    when(
      () => depot.setEpisodeOverride(
        _episode.id,
        animeId: 'anime-1',
        stillPath: '/b.jpg',
      ),
    ).thenAnswer((_) => response.future);
    const updated = Anime(
      id: 'anime-1',
      canonicalTitle: 'Série',
      kind: 'tv',
      status: 'finished',
      episodes: [_episode],
    );
    when(() => depot.getAnime('anime-1'))
        .thenAnswer((_) async => const Result.ok(updated));
    await _ouvrir(tester, depot);
    final container = ProviderScope.containerOf(
      tester.element(find.text('ouvrir')),
      listen: false,
    );
    final recent = container.read(recentDetailsProvider);
    await tester.tap(find.text('sans texte'));
    await tester.pump();
    await tester.tap(find.byTooltip('Fermer'));
    await tester.pumpAndSettle();
    response.complete(const Result.ok(null));
    await tester.pumpAndSettle();
    expect(recent['anime-1'], same(updated));
    verify(() => depot.getAnime('anime-1')).called(1);
  });

  testWidgets('un échec garde la grille et dit pourquoi', (tester) async {
    when(() => depot.getEpisodeArtwork(_episode.id))
        .thenAnswer((_) async => Result.ok(_jeu(retenue: '/a.jpg')));
    when(
      () => depot.setEpisodeOverride(
        _episode.id,
        animeId: 'anime-1',
        stillPath: '/b.jpg',
      ),
    ).thenAnswer(
      (_) async => Result.err(AppFailure.network('TMDB a répondu 404')),
    );

    await _ouvrir(tester, depot);
    await tester.tap(find.text('sans texte'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('TMDB a répondu 404'), findsOneWidget);
    // Les images sont toujours là, et le choix d'avant n'a pas bougé.
    expect(_libelles(tester), ['Actuelle · sans texte', 'sans texte']);
  });
}
