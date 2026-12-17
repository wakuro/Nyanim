import 'dart:async';

import 'package:anima/core/result.dart';
import 'package:anima/core/theme/app_theme.dart';
import 'package:anima/domain/entities/anime.dart';
import 'package:anima/domain/entities/user_anime_state.dart';
import 'package:anima/domain/repositories/sync_repository.dart';
import 'package:anima/features/catalog/catalog_controller.dart';
import 'package:anima/features/catalog/menus/anime_menu.dart';
import 'package:anima/features/home/home_controller.dart';
import 'package:anima/features/library/library_screen.dart';
import 'package:anima/features/search/browse_index.dart';
import 'package:anima/shared/widgets/clay/clay_progress.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

final _cards = {
  for (var i = 0; i < 6; i++)
    '$i': AnimeCard(
      id: '$i',
      canonicalTitle: 'Titre $i',
      kind: 'tv',
      status: 'finished',
      episodeCount: i == 0 ? 12 : null,
      coverImageUrl: 'demo://$i',
    ),
};

UserAnimeState _entry(String id) => UserAnimeState(
  animeId: id,
  status: WatchStatus.watching,
  episodesWatched: 3,
  updatedAt: DateTime.utc(2026),
  totalWatchTimeSeconds: 0,
);

Future<void> _render(
  WidgetTester t,
  Stream<List<UserAnimeState>> states, {
  List<Override> overrides = const [],
  double width = 360,
  double scale = 1,
  ValueNotifier<bool>? showLibrary,
}) async {
  t.view.physicalSize = Size(width, 960);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    ProviderScope(
      overrides: [
        libraryProvider.overrideWith((_) => states),
        continueWatchingProvider.overrideWith((_) => Stream.value([])),
        menuStatesProvider.overrideWith((_) => Stream.value({})),
        libraryCardsProvider.overrideWith((_) => Stream.value(_cards)),
        libraryMetadataProvider.overrideWith((_) async {}),
        browseIndexProvider.overrideWith((_) => Stream.value(_cards)),
        ...overrides,
      ],
      child: MaterialApp(
        theme: AppTheme.light(),
        home: MediaQuery(
          data: MediaQueryData(
            size: Size(width, 960),
            textScaler: TextScaler.linear(scale),
            disableAnimations: true,
          ),
          child: Scaffold(
            body: showLibrary == null
                ? const LibraryScreen()
                : ValueListenableBuilder<bool>(
                    valueListenable: showLibrary,
                    builder: (_, visible, _) =>
                        visible ? const LibraryScreen() : const Text('Accueil'),
                  ),
          ),
        ),
      ),
    ),
  );
  await t.pumpAndSettle();
}

Future<void> _seeAll(WidgetTester t) async {
  await t.tap(find.text('Voir tout'));
  await t.pumpAndSettle();
}

void main() {
  testWidgets('Un téléphone large conserve deux colonnes', (t) async {
    await _render(
      t,
      Stream.value([_entry('0'), _entry('1'), _entry('2')]),
      width: 430,
    );
    await _seeAll(t);
    expect(
      t.getTopLeft(find.text('Titre 2')).dy,
      greaterThan(t.getTopLeft(find.text('Titre 0')).dy),
    );
  });
  testWidgets(
    'Un premier ajout depuis une fiche reste visible malgré le raccourci Favoris',
    (t) async {
      final stream = StreamController<List<UserAnimeState>>()..add([]);
      addTearDown(stream.close);
      await _render(
        t,
        stream.stream,
        overrides: [
          libraryKindProvider.overrideWith((_) => LibraryKind.favorites),
        ],
      );
      stream.add([_entry('0')]);
      await t.pumpAndSettle();
      expect(find.text('3 épisodes vus'), findsOneWidget);
      await _seeAll(t);
      expect(find.text('Titre 0'), findsOneWidget);
    },
  );
  testWidgets(
    'Annuler reste utilisable dans la barre partagée après navigation',
    (t) async {
      final visible = ValueNotifier(true);
      addTearDown(visible.dispose);
      var undone = false;
      await _render(
        t,
        Stream.value([]),
        showLibrary: visible,
        overrides: [
          addToLibraryProvider.overrideWithValue(
            (id) async => Result.ok(
              LibraryChange(
                _entry(id),
                undo: () async {
                  undone = true;
                  return const Result.ok(Unit.value);
                },
              ),
            ),
          ),
        ],
      );
      await t.tap(find.byTooltip('Ajouter Titre 3 à ma liste'));
      await t.pumpAndSettle();
      visible.value = false;
      await t.pumpAndSettle();
      expect(find.byType(LibraryScreen), findsNothing);
      await t.tap(find.text('Annuler'));
      await t.pumpAndSettle();
      expect(undone, isTrue);
    },
  );
  testWidgets(
    'Deux affiches par ligne, progression uniquement si le total est connu',
    (t) async {
      await _render(t, Stream.value([_entry('0'), _entry('1')]));
      await _seeAll(t);
      expect(
        t.getTopLeft(find.text('Titre 0')).dy,
        t.getTopLeft(find.text('Titre 1')).dy,
      );
      expect(find.text('En cours · 3/12 ép.'), findsOneWidget);
      expect(find.text('En cours · 3 ép. vus'), findsOneWidget);
      expect(
        t.widget<ClayProgressBar>(find.byType(ClayProgressBar)).value,
        .25,
      );
    },
  );
  testWidgets(
    'Le cœur modifie uniquement le favori et ignore un double appui',
    (t) async {
      final save = Completer<Result<LibraryChange, AppFailure>>();
      var writes = 0;
      await _render(
        t,
        Stream.value([_entry('0')]),
        overrides: [
          toggleFavoriteProvider.overrideWithValue((id) {
            expect(id, '0');
            writes++;
            return save.future;
          }),
        ],
      );
      await _seeAll(t);
      final heart = find.byTooltip('Ajouter Titre 0 aux favoris');
      await t.tap(heart);
      await t.tap(heart);
      expect(writes, 1);
      save.complete(Result.err(AppFailure.unknown('Écriture refusée')));
      await t.pumpAndSettle();
      expect(find.text('Écriture refusée'), findsOneWidget);
      expect(heart, findsOneWidget);
    },
  );
  testWidgets(
    'Ajout depuis la découverte puis annulation après disparition du rail',
    (t) async {
      final stream = StreamController<List<UserAnimeState>>()..add([]);
      addTearDown(stream.close);
      final save = Completer<Result<LibraryChange, AppFailure>>();
      String? added;
      var writes = 0;
      await _render(
        t,
        stream.stream,
        width: 1366,
        overrides: [
          addToLibraryProvider.overrideWithValue((id) {
            added = id;
            writes++;
            return save.future;
          }),
          libraryKindProvider.overrideWith((_) => LibraryKind.movies),
          librarySearchProvider.overrideWith((_) => 'ancien'),
        ],
      );
      expect(find.text('À découvrir'), findsOneWidget);
      final plus = find.byTooltip('Ajouter Titre 3 à ma liste');
      await t.tap(plus);
      await t.tap(plus);
      expect(writes, 1);
      expect(added, '3');
      final entry = _entry('3')
          .copyWith(status: WatchStatus.planToWatch, episodesWatched: 0);
      stream.add([entry]);
      await t.pumpAndSettle();
      save.complete(
        Result.ok(
          LibraryChange(
            entry,
            undo: () async {
              stream.add([]);
              return const Result.ok(Unit.value);
            },
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('Titre 3'), findsOneWidget);
      expect(find.text('À découvrir'), findsNothing);
      await t.tap(find.text('Annuler'));
      await t.pumpAndSettle();
      expect(find.text('À découvrir'), findsOneWidget);
    },
  );
  testWidgets('Un favori retiré disparaît du filtre sans ouvrir sa fiche', (
    t,
  ) async {
    final stream = StreamController<List<UserAnimeState>>()
      ..add([_entry('0').copyWith(isFavorite: true)]);
    addTearDown(stream.close);
    await _render(
      t,
      stream.stream,
      overrides: [
        libraryKindProvider.overrideWith((_) => LibraryKind.favorites),
        toggleFavoriteProvider.overrideWithValue((id) async {
          final item = _entry(id);
          stream.add([item]);
          return Result.ok(LibraryChange(item));
        }),
      ],
    );
    await t.tap(find.byTooltip('Retirer Titre 0 des favoris'));
    await t.pumpAndSettle();
    expect(find.text('Aucun titre ne correspond'), findsOneWidget);
    await t.tap(find.text('Effacer les filtres'));
    await t.pumpAndSettle();
    await _seeAll(t);
    expect(find.byTooltip('Ajouter Titre 0 aux favoris'), findsOneWidget);
  });

  testWidgets('Découverte locale à 320 px avec texte à 200 %', (t) async {
    await _render(t, Stream.value([]), width: 320, scale: 2);
    expect(find.text('Explorer le catalogue'), findsOneWidget);
    await t.ensureVisible(find.text('À découvrir'));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  });
}
