import 'dart:async';

import 'package:anima/core/di/providers.dart';
import 'package:anima/core/theme/app_theme.dart';
import 'package:anima/data/remote/api_client.dart';
import 'package:anima/domain/entities/anime.dart';
import 'package:anima/domain/entities/continue_watching.dart';
import 'package:anima/domain/entities/user_anime_state.dart';
import 'package:anima/domain/repositories/catalog_repository.dart';
import 'package:anima/features/home/home_controller.dart';
import 'package:anima/features/library/library_screen.dart';
import 'package:anima/features/profile/profile_screen.dart';
import 'package:anima/features/profile/profile_history.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _Session extends Fake implements AccountSession {
  @override
  String get databaseFile => 'test.sqlite';
}

class _Catalog extends Fake implements CatalogRepository {}

final _state = UserAnimeState(
  animeId: 'film',
  status: WatchStatus.watching,
  totalWatchTimeSeconds: 1800,
  episodesWatched: 1,
  isFavorite: true,
  updatedAt: DateTime(2026),
);
const _cards = {
  'film': AnimeCard(
    id: 'film',
    canonicalTitle: 'Lune',
    kind: 'movie',
    status: 'finished',
    genres: ['Aventure'],
  ),
};
final _item = ContinueWatchingItem(
  animeId: 'film',
  episodeId: 'episode',
  animeTitle: 'Lune',
  seasonNumber: 1,
  episodeNumber: 1,
  progressSeconds: 1800,
  durationSeconds: 3600,
  updatedAt: DateTime(2026),
);

Future<void> _open(
  WidgetTester t, {
  bool populated = false,
  ThemeData? theme,
  Stream<List<UserAnimeState>> Function()? library,
  Stream<Map<String, AnimeCard>> Function()? cards,
  Stream<List<ContinueWatchingItem>> Function()? activity,
  Future<Map<String, dynamic>?> Function()? account,
}) async {
  t.view.physicalSize = const Size(320, 640);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  SharedPreferences.setMockInitialValues({});
  await t.pumpWidget(
    ProviderScope(
      overrides: [
        accountSessionProvider.overrideWithValue(_Session()),
        catalogRepositoryProvider.overrideWithValue(_Catalog()),
        finishedReadingsProvider.overrideWith((_, _) => Stream.value([])),
        currentUserProvider.overrideWith(
          (_) =>
              account?.call() ??
              Future.value({
                'display_name': populated ? 'CamilleDuNord' : 'Lou',
              }),
        ),
        libraryProvider.overrideWith(
          (_) => library?.call() ?? Stream.value(populated ? [_state] : []),
        ),
        libraryCardsProvider.overrideWith(
          (_) => cards?.call() ?? Stream.value(populated ? _cards : {}),
        ),
        continueWatchingProvider.overrideWith(
          (_) => activity?.call() ?? Stream.value(populated ? [_item] : []),
        ),
      ],
      child: MaterialApp(
        theme: theme ?? AppTheme.light(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(2)),
          child: child!,
        ),
        home: const Scaffold(body: ProfileScreen()),
      ),
    ),
  );
  await t.pump();
}

Future<void> _show(WidgetTester t, Finder target) async {
  await t.scrollUntilVisible(
    target,
    300,
    scrollable: find.byType(Scrollable).first,
  );
  await t.pump();
  expect(target.hitTestable(), findsOneWidget);
}

void main() {
  for (final theme in [AppTheme.dark(), AppTheme.light()]) {
    testWidgets(
      'Vos genres : remplissage visible et contrasté en ${theme.brightness}',
      (t) async {
        await _open(t, populated: true, theme: theme);
        await _show(t, find.text('Aventure'));
        final bar = find.byType(FractionallySizedBox);
        final fill = find.descendant(
          of: bar,
          matching: find.byType(ColoredBox),
        );
        final stack = find
            .ancestor(of: bar, matching: find.byType(Stack))
            .first;
        final track = find
            .descendant(of: stack, matching: find.byType(ColoredBox))
            .first;
        expect(t.getSize(fill).height, greaterThan(0));
        expect(t.getSize(fill), t.getSize(track));
        final luminances = [
          for (final part in [fill, track])
            t.widget<ColoredBox>(part).color.computeLuminance(),
        ]..sort();
        expect(
          (luminances.last + .05) / (luminances.first + .05),
          greaterThanOrEqualTo(3),
        );
      },
    );
  }

  testWidgets('320 × 640 à 200 % : du profil vide à la première activité', (
    t,
  ) async {
    await _open(t);
    await _show(t, find.text('Mes goûts'));
    expect(find.text('Votre bibliothèque est vide.'), findsOneWidget);
    await _show(t, find.text('Ma bibliothèque'));
    await _show(t, find.text('À VOIR'));
    await _show(t, find.textContaining('Suivez quelques œuvres'));
    await _show(t, find.textContaining('Rien de commencé'));
    expect(find.text('Reprendre'), findsNothing);
  });

  testWidgets('320 × 640 à 200 % : bilan, raccourcis et reprise lisibles', (
    t,
  ) async {
    await _open(t, populated: true);
    await _show(t, find.text('30 min'));
    await _show(t, find.text('FILMS'));
    await _show(t, find.text('Aventure'));
    await _show(t, find.text('30 min restantes'));
    expect(
      t
          .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
          .value,
      .5,
    );
    expect(
      t.renderObject<RenderParagraph>(find.text('Lune')).didExceedMaxLines,
      isFalse,
    );
  });

  testWidgets('Le pseudo du fil reste contrasté en thème clair', (t) async {
    await _open(t);
    final handle = find.text('@Lou').first;
    final color = t.widget<Text>(handle).style!.color!;
    final canvas = t.element(handle).palette.canvas;
    expect(
      (canvas.computeLuminance() + .05) / (color.computeLuminance() + .05),
      greaterThanOrEqualTo(4.5),
    );
  });

  testWidgets('Bibliothèque : chargement, erreur, puis nouvelle lecture', (
    t,
  ) async {
    final states = StreamController<List<UserAnimeState>>();
    addTearDown(states.close);
    var attempts = 0;
    await _open(
      t,
      library: () => ++attempts == 1 ? states.stream : Stream.value([]),
    );
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('Votre bibliothèque est vide.'), findsNothing);
    states.addError(StateError('lecture'));
    await t.pumpAndSettle();
    expect(find.text('Votre bibliothèque est vide.'), findsNothing);
    await _show(t, find.text('Réessayer'));
    await t.tap(find.text('Réessayer'));
    await t.pumpAndSettle();
    await _show(t, find.text('Votre bibliothèque est vide.'));
  });

  testWidgets(
    'Compte indisponible : pas de faux pseudo et bilan local accessible',
    (t) async {
      final account = Completer<Map<String, dynamic>?>();
      await _open(t, populated: true, account: () => account.future);
      expect(find.text('@moi'), findsNothing);
      account.completeError(StateError('hors ligne'));
      await t.pumpAndSettle();
      await _show(t, find.text('Réessayer'));
      await _show(t, find.text('30 min'));
    },
  );

  testWidgets('Cache indisponible : aucun film compté comme série', (t) async {
    var attempts = 0;
    await _open(
      t,
      populated: true,
      cards: () => ++attempts == 1
          ? Stream.error(StateError('cache'))
          : Stream.value(_cards),
    );
    await _show(t, find.text('Ma bibliothèque'));
    expect(find.text('SÉRIES'), findsNothing);
    await _show(t, find.text('Réessayer'));
    await t.tap(find.text('Réessayer'));
    await t.pumpAndSettle();
    await _show(t, find.text('FILMS'));
    await _show(t, find.text('Aventure'));
  });

  testWidgets(
    'Activité en erreur : réessayer au lieu d’annoncer un historique vide',
    (t) async {
      var attempts = 0;
      await _open(
        t,
        populated: true,
        activity: () => ++attempts == 1
            ? Stream.error(StateError('activité'))
            : Stream.value([_item]),
      );
      await _show(t, find.text('Dernière lecture'));
      expect(find.textContaining('Rien de commencé'), findsNothing);
      await _show(t, find.text('Réessayer'));
      await t.tap(find.text('Réessayer'));
      await t.pumpAndSettle();
      await _show(t, find.text('30 min restantes'));
    },
  );
}
