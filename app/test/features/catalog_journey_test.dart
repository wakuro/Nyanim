import 'dart:async';
import 'dart:math' as math;

import 'package:anima/core/di/providers.dart';
import 'package:anima/core/result.dart';
import 'package:anima/core/theme/app_theme.dart';
import 'package:anima/core/theme/appearance_controller.dart';
import 'package:anima/domain/entities/anime.dart';
import 'package:anima/domain/entities/episode.dart';
import 'package:anima/domain/entities/user_anime_state.dart';
import 'package:anima/domain/repositories/catalog_repository.dart';
import 'package:anima/features/catalog/catalog_controller.dart';
import 'package:anima/features/catalog/catalog_screen.dart';
import 'package:anima/features/catalog/menus/episode_menu.dart';
import 'package:anima/features/catalog/widgets/episode_tile.dart';
import 'package:anima/shared/widgets/media/smart_image.dart';
import 'package:anima/shared/widgets/menu/context_menu.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';

class _Catalog extends Mock implements CatalogRepository {}

const _episode = Episode(
  id: 'e1',
  seasonNumber: 1,
  episodeNumber: 1,
  title: 'La traversée',
  sourceCount: 3,
  durationSeconds: 1480,
  overview: 'Une île apparaît au large de la côte.',
  tmdbVoteAverage: 8.7,
);
const _series = Anime(
  id: 'a',
  canonicalTitle: 'Les îles de la mer intérieure',
  kind: 'tv',
  status: 'releasing',
  averageScore: 9.1,
  genres: ['Science-fiction et fantastique', 'Aventure'],
  synopsis: 'Au printemps, les habitants de la côte voient apparaître de nouvelles îles. Une jeune navigatrice prend la mer pour tenter de les cartographier.',
  episodes: [
    _episode,
    Episode(id: 'e2', seasonNumber: 1, episodeNumber: 2),
  ],
);

void main() {
  late _Catalog catalog;
  setUp(() => catalog = _Catalog());

  Widget app(
    Widget child, {
    AnimeCard? cache,
    ThemeData? theme,
    double scale = 1,
    Stream<Map<String, UserEpisodeProgress>>? progress,
  }) => ProviderScope(
    overrides: [
      catalogRepositoryProvider.overrideWithValue(catalog),
      cachedCardProvider('a').overrideWith((_) => Stream.value(cache)),
      animeStateProvider('a').overrideWith((_) => Stream.value(null)),
      animeEpisodeProgressProvider('a')
          .overrideWith((_) => progress ?? Stream.value({})),
    ],
    child: MaterialApp(
      theme: theme ?? (scale == 1 ? AppTheme.dark() : AppTheme.light()),
      home: Scaffold(
        body: MediaQuery(
          data: MediaQueryData(
            size: scale == 1 ? const Size(1200, 900) : const Size(320, 640),
            textScaler: TextScaler.linear(scale),
            disableAnimations: true,
          ),
          child: child,
        ),
      ),
    ),
  );

  testWidgets(
    'la réouverture conserve les épisodes si le réseau tarde puis échoue',
    (t) async {
      final visible = ValueNotifier(true);
      addTearDown(visible.dispose);
      when(() => catalog.getAnime('a'))
          .thenAnswer((_) async => const Result.ok(_series));
      await t.pumpWidget(
        app(
          ValueListenableBuilder(
            valueListenable: visible,
            builder: (_, show, _) =>
                show ? const CatalogScreen(animeId: 'a') : const SizedBox(),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('Lire S01 É01'), findsOneWidget);
      visible.value = false;
      await t.pumpAndSettle();
      final gate = Completer<Result<Anime, AppFailure>>();
      when(() => catalog.getAnime('a')).thenAnswer((_) => gate.future);
      visible.value = true;
      await t.pump();
      expect(find.text('Lire S01 É01'), findsOneWidget);
      gate.complete(Result.err(AppFailure.network('Hors ligne')));
      await t.pumpAndSettle();
      expect(find.text('2 disponibles'), findsOneWidget);
      verify(() => catalog.getAnime('a')).called(2);
    },
  );

  for (final compact in [false, true]) {
    testWidgets(
      'la bannière ne déplace pas le contenu de la fiche (compact : $compact)',
      (t) async {
        await t.binding.setSurfaceSize(
          compact ? const Size(320, 640) : const Size(1200, 900),
        );
        addTearDown(() => t.binding.setSurfaceSize(null));
        when(() => catalog.getAnime('a'))
            .thenAnswer((_) async => const Result.ok(_series));
        Future<List<Rect>> layout(String? banner) async {
          await t.pumpWidget(
            app(
              const CatalogScreen(animeId: 'a'),
              scale: compact ? 2 : 1,
              cache: AnimeCard(
                id: 'a',
                canonicalTitle: 'Cache',
                kind: 'tv',
                status: 'finished',
                coverImageUrl: 'demo://affiche',
                bannerImageUrl: banner,
              ),
            ),
          );
          await t.pumpAndSettle();
          return [
            t.getRect(find.byTooltip('Retour')),
            t.getRect(
              find
                  .byWidgetPredicate(
                    (w) => w is SmartImage && w.url == 'demo://affiche',
                  )
                  .last,
            ),
            t.getRect(find.text(_series.canonicalTitle)),
            t.getRect(find.text('Lire S01 É01')),
            t.getRect(find.text(_series.synopsis!)),
          ];
        }

        final reference = await layout(null);
        await t.pumpWidget(const SizedBox());
        final withBanner = await layout('demo://mer');
        expect(withBanner, reference);
        final backdrop = find.byWidgetPredicate(
          (w) => w is SmartImage && w.url == 'demo://mer',
        );
        expect(t.getSize(backdrop).height, compact ? 350 : 600);
      },
    );
  }

  testWidgets('Note lisible sur les quatre palettes en clair et sombre', (
    t,
  ) async {
    when(() => catalog.getAnime('a'))
        .thenAnswer((_) async => const Result.ok(_series));
    for (final palette in ColorPalette.values) {
      for (final light in [true, false]) {
        final theme = light
            ? AppTheme.light(seed: palette.seed)
            : AppTheme.dark(seed: palette.seed);
        await t.pumpWidget(
          app(const CatalogScreen(animeId: 'a'), theme: theme),
        );
        await t.pumpAndSettle();
        final ink = t
            .widget<Text>(find.text('9.1'))
            .style!
            .color!
            .computeLuminance();
        final bg = theme.scaffoldBackgroundColor.computeLuminance();
        final contrast = (math.max(bg, ink) + .05) / (math.min(bg, ink) + .05);
        expect(
          contrast,
          greaterThanOrEqualTo(4.5),
          reason: '${palette.label} ${theme.brightness}',
        );
      }
    }
  });

  for (final cached in [false, true]) {
    testWidgets('Fiche en échec, cache : $cached, puis réessai', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(1200, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      when(() => catalog.getAnime('a'))
          .thenAnswer((_) async => Result.err(AppFailure.network('503')));
      await tester.pumpWidget(
        app(
          const CatalogScreen(animeId: 'a'),
          cache: cached
              ? const AnimeCard(
                  id: 'a',
                  canonicalTitle: 'Cache',
                  kind: 'movie',
                  status: 'finished',
                )
              : null,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 9));
      if (cached) expect(find.text('Cache'), findsOneWidget);
      expect(find.text('Réessayer'), findsOneWidget);
      verify(() => catalog.getAnime('a')).called(1);
      when(() => catalog.getAnime('a'))
          .thenAnswer((_) async => const Result.ok(_series));
      await tester.ensureVisible(find.text('Réessayer'));
      await tester.tap(find.text('Réessayer'));
      await tester.pumpAndSettle();
      expect(find.text('Lire S01 É01'), findsOneWidget);
      expect(find.text('Réessayer'), findsNothing);
    });
  }

  testWidgets(
    '320 px, texte à 200 % : synopsis dépliable et accès à la seconde tuile',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      when(() => catalog.getAnime('a'))
          .thenAnswer((_) async => const Result.ok(_series));
      await tester.pumpWidget(app(const CatalogScreen(animeId: 'a'), scale: 2));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.text('Lire la suite'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Lire la suite'));
      await tester.pumpAndSettle();
      expect(find.text('Réduire'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Épisode 2'), 300);
      final tile = tester.widget<EpisodeTile>(
        find.ancestor(
          of: find.text('Épisode 2'),
          matching: find.byType(EpisodeTile),
        ),
      );
      expect(
        tile.onChangeSource,
        isNotNull,
        reason: 'Les versions Nyaa sont recherchées à la demande.',
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Lire attend la progression locale avant de choisir l’épisode', (
    tester,
  ) async {
    final stream = StreamController<Map<String, UserEpisodeProgress>>();
    addTearDown(stream.close);
    final router = GoRouter(
      initialLocation: '/catalog/a?autoplay=1',
      routes: [
        GoRoute(
          path: '/catalog/:id',
          builder: (_, state) => CatalogScreen(
            animeId: 'a',
            autoplay: state.uri.queryParameters['autoplay'] == '1',
          ),
        ),
        GoRoute(
          path: '/player/:id',
          builder: (_, state) => Text('Lecture ${state.pathParameters['id']}'),
        ),
      ],
    );
    addTearDown(router.dispose);
    final fresh = Completer<Result<Anime, AppFailure>>();
    when(() => catalog.getAnime('a')).thenAnswer((_) => fresh.future);
    await tester.pumpWidget(
      app(
        Consumer(
          builder: (_, ref, _) {
            ref.read(recentDetailsProvider)['a'] = const Anime(
              id: 'a',
              canonicalTitle: 'Série',
              kind: 'tv',
              status: 'releasing',
              episodes: [_episode],
            );
            return MaterialApp.router(
              theme: AppTheme.dark(),
              routerConfig: router,
            );
          },
        ),
        progress: stream.stream,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Lecture e1'), findsNothing);
    stream.add({
      'e1': UserEpisodeProgress(
        episodeId: 'e1',
        animeId: 'a',
        isCompleted: true,
        updatedAt: DateTime.utc(2026),
      ),
    });
    await tester.pumpAndSettle();
    expect(find.text('Lecture e1'), findsNothing);
    fresh.complete(const Result.ok(_series));
    await tester.pumpAndSettle();
    expect(find.text('Lecture e2'), findsOneWidget);
  });

  testWidgets(
    'Restaurer un épisode exige une confirmation, Échap préserve les données',
    (tester) async {
      when(() => catalog.clearEpisodeOverride('e1', animeId: 'a'))
          .thenAnswer((_) async => const Result.ok(null));
      when(() => catalog.getAnime('a'))
          .thenAnswer((_) async => const Result.ok(_series));
      await tester.pumpWidget(
        app(
          Consumer(
            builder: (context, ref, _) => TextButton(
              onPressed: () =>
                  buildEpisodeMenu(
                        context,
                        ref,
                        episode: _episode,
                        animeId: 'a',
                        siblings: [_episode],
                      )
                      .whereType<ContextMenuItem>()
                      .singleWhere((e) => e.destructive)
                      .onTap!(),
              child: const Text('Menu'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Menu'));
      await tester.pumpAndSettle();
      verifyNever(() => catalog.clearEpisodeOverride('e1', animeId: 'a'));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      verifyNever(() => catalog.clearEpisodeOverride('e1', animeId: 'a'));
      await tester.tap(find.text('Menu'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Restaurer'));
      await tester.pumpAndSettle();
      verify(() => catalog.clearEpisodeOverride('e1', animeId: 'a')).called(1);
      verify(() => catalog.getAnime('a')).called(1);
    },
  );
}
