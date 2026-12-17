import 'package:anima/core/di/providers.dart';
import 'package:anima/core/theme/app_theme.dart';
import 'package:anima/data/local/database.dart';
import 'package:anima/domain/entities/anime.dart';
import 'package:anima/domain/entities/continue_watching.dart';
import 'package:anima/domain/entities/user_anime_state.dart';
import 'package:anima/features/catalog/menus/anime_menu.dart';
import 'package:anima/features/home/home_controller.dart';
import 'package:anima/features/library/library_screen.dart';
import 'package:anima/features/profile/profile_screen.dart';
import 'package:anima/features/profile/profile_history.dart';
import 'package:anima/features/settings/playback_settings_dialog.dart';
import 'package:anima/shared/widgets/media/smart_image.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

const cards = {
  'a': AnimeCard(
    id: 'a',
    canonicalTitle: 'Aube',
    status: 'finished',
    kind: 'tv',
    bannerImageUrl: 'demo://decor',
  ),
  'b': AnimeCard(
    id: 'b',
    canonicalTitle: 'Bleu',
    status: 'finished',
    kind: 'tv',
    coverImageUrl: 'demo://bleu',
  ),
  'c': AnimeCard(
    id: 'c',
    canonicalTitle: 'Ciel',
    status: 'finished',
    kind: 'movie',
  ),
  'd': AnimeCard(
    id: 'd',
    canonicalTitle: 'Demain',
    status: 'finished',
    kind: 'tv',
  ),
  'e': AnimeCard(
    id: 'e',
    canonicalTitle: 'Été',
    status: 'finished',
    kind: 'movie',
  ),
};

final states = [
  for (final (i, id) in [...cards.keys, 'retiré'].indexed)
    UserAnimeState(
      animeId: id,
      status: switch (id) {
        'd' => WatchStatus.planToWatch,
        'e' => WatchStatus.completed,
        _ => WatchStatus.watching,
      },
      episodesWatched: i == 1 ? 4 : 2,
      totalWatchTimeSeconds: 720,
      isFavorite: id == 'e',
      isDeleted: id == 'retiré',
      updatedAt: DateTime(2026, 1, i + 1),
    ),
];

ContinueWatchingItem resume(String id, {int? duration = 1200}) =>
    ContinueWatchingItem(
      animeId: id,
      episodeId: 'ep-$id',
      animeTitle: cards[id]?.displayTitle ?? 'Retiré',
      seasonNumber: 2,
      episodeNumber: 3,
      progressSeconds: 480,
      durationSeconds: duration,
      updatedAt: DateTime(2026, 2),
      thumbnailUrl: 'demo://episode',
    );

Future<GoRouter> open(
  WidgetTester t,
  Size size, {
  bool profile = false,
  double scale = 1,
  int? duration = 1200,
  AppDatabase? db,
}) async {
  SharedPreferences.setMockInitialValues({
    'local.taste.$guestDatabaseFile': <String>['+a', '+b', '+d'],
    'playback.$guestDatabaseFile': '{"preferred_langs":["vf"]}',
  });
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = size;
  addTearDown(t.view.reset);
  final router = GoRouter(
    initialLocation: profile ? '/profile' : '/library',
    routes: [
      GoRoute(
        path: '/library',
        builder: (_, _) => const Scaffold(body: LibraryScreen()),
      ),
      GoRoute(
        path: '/profile',
        builder: (_, _) => const Scaffold(body: ProfileScreen()),
      ),
      for (final path in [
        '/auth/register',
        '/auth/login',
        '/settings',
        '/settings/taste',
        '/player/:id',
        '/catalog/:id',
        '/home',
      ])
        GoRoute(path: path, builder: (_, state) => Text(state.uri.toString())),
    ],
  );
  addTearDown(router.dispose);
  final database = db ?? AppDatabase.inMemory();
  if (db == null) addTearDown(database.close);
  await t.pumpWidget(
    ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(database),
        if (db == null)
          finishedReadingsProvider.overrideWith((_, _) => Stream.value([])),
        libraryProvider.overrideWith((_) => Stream.value(states)),
        libraryCardsProvider.overrideWith((_) => Stream.value(cards)),
        libraryMetadataProvider.overrideWith((_) async {}),
        menuStatesProvider.overrideWith((_) => Stream.value({})),
        continueWatchingProvider.overrideWith(
          (_) => Stream.value([
            if (!profile) resume('retiré'),
            resume('a', duration: duration),
            resume('c'),
          ]),
        ),
      ],
      child: MaterialApp.router(
        theme: scale == 1 ? AppTheme.dark() : AppTheme.light(),
        routerConfig: router,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
      ),
    ),
  );
  await t.pumpAndSettle();
  return router;
}

Future<void> tap(WidgetTester t, Finder target) async {
  await t.ensureVisible(target);
  await t.pumpAndSettle();
  await t.tap(target);
  await t.pumpAndSettle();
}

void main() {
  for (final (size, scale) in [
    (const Size(320, 640), 2.0),
    (const Size(390, 844), 1.0),
    (const Size(390, 844), 1.5),
    (const Size(844, 390), 1.0),
  ]) {
    testWidgets('Bibliothèque : reprise, séries et films $size × $scale', (
      t,
    ) async {
      final router = await open(t, size, scale: scale);
      expect(t.getTopLeft(find.text('Bibliothèque')).dy, lessThan(32));
      expect(find.text('Retiré'), findsNothing);
      expect(find.text('S2 E3 · 12 min restantes'), findsOneWidget);
      expect(
        t
            .widget<LinearProgressIndicator>(
              find.byType(LinearProgressIndicator).first,
            )
            .value,
        .4,
      );
      expect(find.text('Séries en cours'), findsOneWidget);
      expect(find.text('4 épisodes vus'), findsOneWidget);
      await tap(t, find.text('Aube'));
      expect(find.text('/player/ep-a?animeId=a'), findsOneWidget);
      router.pop();
      await t.pumpAndSettle();
      await t.scrollUntilVisible(
        find.text('Films à reprendre'),
        160,
        scrollable: find.byType(Scrollable).first,
      );
      await tap(t, find.text('Voir tout').last);
      await t.scrollUntilVisible(
        find.text('Ciel'),
        160,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Ciel'), findsOneWidget);
      expect(find.text('Été'), findsNothing);
      expect(t.takeException(), isNull);
    });
    testWidgets('Profil : décor, bilan local et raccourcis $size × $scale', (
      t,
    ) async {
      final router = await open(t, size, profile: true, scale: scale);
      expect(t.getTopLeft(find.text('Mon profil')).dy, lessThan(32));
      expect(find.text('Invité'), findsOneWidget);
      expect(find.byIcon(Icons.person_outline_rounded), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (w) => w is SmartImage && w.url == 'demo://decor',
        ),
        findsOneWidget,
      );
      for (final label in ['5', '12', '1 h 00']) {
        expect(find.text(label), findsOneWidget);
      }
      for (final (label, path) in [
        ('Créer un compte', '/auth/register'),
        ('Se connecter', '/auth/login'),
        ('Aube · S2 E3', '/player/ep-a?animeId=a'),
        ('Mes goûts', '/settings/taste'),
      ]) {
        await tap(t, find.text(label));
        expect(find.text(path), findsOneWidget);
        router.pop();
        await t.pumpAndSettle();
      }
      expect(find.text('3 œuvres'), findsOneWidget);
      expect(find.text('VF'), findsOneWidget);
      await tap(t, find.text('Préférences de lecture'));
      expect(find.byType(PlaybackSettingsDialog), findsOneWidget);
      if (scale == 1 && size.width == 390) {
        await tap(t, find.text('VOSTFR'));
        await tap(t, find.text('Enregistrer'));
        expect(find.byType(PlaybackSettingsDialog), findsNothing);
        expect(find.text('VOSTFR'), findsOneWidget);
      }
      await t.pumpWidget(const SizedBox.shrink());
      await t.pump(Duration.zero);
    });
  }
  testWidgets(
    'Les onglets changent réellement de collection ; durée inconnue sans pourcentage inventé',
    (t) async {
      await open(t, const Size(390, 844), duration: null);
      expect(find.textContaining('8:00'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      for (final (label, title) in [
        ('À voir', 'Demain'),
        ('Terminés', 'Été'),
        ('Favoris', 'Été'),
      ]) {
        await tap(t, find.text(label));
        expect(find.text(title), findsOneWidget);
        expect(find.text('Aube'), findsNothing);
      }
      await tap(t, find.byTooltip('Rechercher'));
      await t.enterText(find.byType(TextField), 'introuvable');
      await t.pumpAndSettle();
      expect(find.text('Aucun titre ne correspond'), findsOneWidget);
      await tap(t, find.text('Effacer les filtres'));
      expect(find.text('Aube'), findsOneWidget);
    },
  );

  testWidgets(
    'Historique : lectures terminées et en cours, sans les suppressions',
    (t) async {
      final db = AppDatabase.inMemory();
      addTearDown(db.close);
      await t.runAsync(() async {
        for (final id in ['e', 'b']) {
          await db
              .into(db.cachedAnimes)
              .insert(
                CachedAnimesCompanion.insert(
                  id: id,
                  canonicalTitle: cards[id]!.displayTitle,
                ),
              );
          await db
              .into(db.cachedEpisodes)
              .insert(
                CachedEpisodesCompanion.insert(
                  id: 'ep-$id',
                  animeId: id,
                  seasonNumber: 1,
                  episodeNumber: 1,
                ),
              );
          await db
              .into(db.episodeProgressTable)
              .insert(
                EpisodeProgressTableCompanion.insert(
                  episodeId: 'ep-$id',
                  animeId: id,
                  updatedAt: DateTime(2025),
                  progressSeconds: const Value(1200),
                  isCompleted: const Value(true),
                  isDeleted: Value(id == 'b'),
                ),
              );
        }
      });
      await open(t, const Size(390, 844), profile: true, db: db);
      await tap(t, find.text('Historique').first);
      expect(find.textContaining('Été'), findsOneWidget);
      expect(find.textContaining('Bleu'), findsNothing);
      await tap(t, find.textContaining('Ciel'));
      expect(find.text('/catalog/c'), findsOneWidget);
      await t.pumpWidget(const SizedBox.shrink());
      await t.pump(Duration.zero);
    },
  );
}
