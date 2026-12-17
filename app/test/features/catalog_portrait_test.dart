import 'package:anima/core/di/providers.dart';
import 'package:anima/core/result.dart';
import 'package:anima/core/theme/app_theme.dart';
import 'package:anima/domain/entities/anime.dart';
import 'package:anima/domain/entities/episode.dart';
import 'package:anima/domain/entities/user_anime_state.dart';
import 'package:anima/domain/repositories/catalog_repository.dart';
import 'package:anima/domain/repositories/sync_repository.dart';
import 'package:anima/features/catalog/catalog_controller.dart';
import 'package:anima/features/catalog/catalog_screen.dart';
import 'package:anima/features/catalog/menus/anime_menu.dart';
import 'package:anima/features/catalog/widgets/episode_tile.dart';
import 'package:anima/features/home/home_controller.dart';
import 'package:anima/shared/widgets/media/smart_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';

class _Catalog extends Mock implements CatalogRepository {}

const _id = 'anilist:11';
const _summary =
    'Un équipage explore les îles de la mer intérieure. '
    'Au fil du voyage, de nouvelles terres apparaissent sur la carte et les '
    'navigateurs retrouvent les traces de leurs compagnons.';

void main() {
  Future<void> render(
    WidgetTester t, {
    String start = _id,
    Size size = const Size(390, 844),
    double scale = 1,
    int count = 28,
    int resume = 3,
    bool twoSeasons = false,
    List<Override> extra = const [],
  }) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = size;
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(t.view.resetPhysicalSize);
    final anime = Anime(
      id: _id,
      canonicalTitle: 'Îles',
      kind: 'tv',
      status: 'finished',
      seasonYear: 2023,
      genres: const ['Adventure'],
      synopsis: 'Ancien résumé',
      episodes: [
        if (twoSeasons)
          const Episode(
            id: 'special',
            seasonNumber: 0,
            episodeNumber: 1,
            titleFr: 'Hors-série',
          ),
        for (var i = 1; i <= count; i++)
          Episode(
            id: 'e$i',
            seasonNumber: 1,
            episodeNumber: i,
            titleFr: 'Traversée $i',
            durationSeconds: 1440,
            stillImageUrl: 'demo://e$i',
          ),
      ],
    );
    final router = GoRouter(
      initialLocation: '/catalog/$start',
      routes: [
        ShellRoute(
          builder: (_, _, child) => Scaffold(body: child),
          routes: [
            GoRoute(
              path: '/catalog/:id',
              builder: (_, state) =>
                  CatalogScreen(animeId: state.pathParameters['id']!),
            ),
          ],
        ),
        GoRoute(
          path: '/player/:id',
          builder: (_, state) => Text(state.uri.toString()),
        ),
      ],
    );
    addTearDown(router.dispose);
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          catalogRepositoryProvider.overrideWithValue(_Catalog()),
          animeDetailProvider(_id).overrideWith((_) async => anime),
          storedDetailProvider(_id).overrideWith((_) async => null),
          cachedCardProvider(_id).overrideWith(
            (_) => Stream.value(
              const AnimeCard(
                id: _id,
                canonicalTitle: 'Îles',
                titleFr: 'Les îles',
                kind: 'tv',
                status: 'finished',
                synopsis: _summary,
                bannerImageUrl: 'demo://mer',
              ),
            ),
          ),
          animeStateProvider(_id).overrideWith((_) => Stream.value(null)),
          animeEpisodeProgressProvider(_id).overrideWith(
            (_) => Stream.value({
              'e$resume': UserEpisodeProgress(
                episodeId: 'e$resume',
                animeId: _id,
                progressSeconds: 720,
                updatedAt: DateTime.utc(2026),
              ),
            }),
          ),
          menuStatesProvider.overrideWith((_) => Stream.value({})),
          continueWatchingProvider.overrideWith((_) => Stream.value([])),
          filmVersionsProvider.overrideWith((_, _) async => ['VF · 1080p']),
          ...extra,
        ],
        child: MaterialApp.router(
          routerConfig: router,
          theme: scale == 1 ? AppTheme.dark() : AppTheme.light(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(scale),
              padding: const EdgeInsets.only(top: 44, bottom: 24),
            ),
            child: child!,
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  testWidgets('Frieren change de saison dans la fiche et lit le bon épisode', (
    t,
  ) async {
    const first = 'anilist:154587';
    const second = 'anilist:182255';
    await render(
      t,
      start: first,
      extra: [
        for (final id in [first, second]) ...[
          animeDetailProvider(id).overrideWith(
            (_) async => Anime(
              id: id,
              canonicalTitle: 'Frieren',
              kind: 'tv',
              status: 'finished',
              episodes: [
                Episode(
                  id: '$id:s1:e1',
                  seasonNumber: 1,
                  episodeNumber: 1,
                  titleFr: 'Départ $id',
                ),
              ],
            ),
          ),
          cachedCardProvider(id).overrideWith((_) => Stream.value(null)),
          animeStateProvider(id).overrideWith((_) => Stream.value(null)),
          animeEpisodeProgressProvider(id)
              .overrideWith((_) => Stream.value({})),
          relatedProvider(id).overrideWith(
            (_) async => [
              for (final other in [first, second])
                if (other != id)
                  AnimeCard(
                    id: other,
                    canonicalTitle: 'Frieren',
                    kind: 'tv',
                    status: 'finished',
                  ),
            ],
          ),
        ],
      ],
    );
    await t.tap(find.text('Saison 1'));
    await t.pumpAndSettle();
    await t.tap(find.text('Saison 2'));
    await t.pumpAndSettle();
    await t.tap(find.text('1. Départ $second'));
    await t.pumpAndSettle();
    expect(find.text('/player/$second:s1:e1?animeId=$second'), findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.text('Saison 2'), findsOneWidget);
  });

  testWidgets('390 : décor plein cadre, reprise, rail préchauffé et lecture', (
    t,
  ) async {
    final warmed = <String, int>{};
    await render(
      t,
      extra: [
        warmEpisodeProvider.overrideWith((_, key) async {
          warmed[key.$2.id] = key.$3;
          return 2;
        }),
      ],
    );
    final banner = find.byWidgetPredicate(
      (w) => w is SmartImage && w.url == 'demo://mer',
    );
    expect(t.getRect(banner).top, 0);
    expect(t.getSize(banner).height, greaterThan(390));
    expect(t.getTopLeft(find.byTooltip('Retour')).dy, inInclusiveRange(44, 60));
    expect(find.text('Les îles'), findsOneWidget);
    expect(find.text('2023 · Aventure · 28 épisodes · VF'), findsOneWidget);
    expect(find.text('Reprendre · Ép. 3').hitTestable(), findsOneWidget);
    expect(find.text('12 min restantes').hitTestable(), findsOneWidget);
    final current = find.text('3. Traversée 3');
    expect(t.getTopLeft(current).dx, closeTo(20, 1));
    expect(t.getTopLeft(find.text('4. Traversée 4')).dx, greaterThan(180));
    expect(warmed['e3'], 0);
    expect(warmed['e4'], 1);
    expect(warmed, isNot(contains('e28')));
    await t.drag(current, const Offset(-240, 0));
    await t.pumpAndSettle();
    final fifth = find.text('5. Traversée 5');
    final position = t.getTopLeft(fifth);
    await t.tap(fifth);
    await t.pumpAndSettle();
    expect(find.text('/player/e5?animeId=$_id'), findsOneWidget);
    // Le plein écran du lecteur impose temporairement le paysage.
    t.view.physicalSize = const Size(844, 390);
    await t.pumpAndSettle();
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    t.view.physicalSize = const Size(390, 844);
    await t.pumpAndSettle();
    expect(t.getTopLeft(fifth), position);
  });

  testWidgets(
    '320 : une saison présente dans les épisodes reste accessible sans index',
    (t) async {
      await render(t, size: const Size(320, 640), twoSeasons: true);
      await t.ensureVisible(find.text('Saison 1'));
      await t.tap(find.text('Saison 1'));
      await t.pumpAndSettle();
      await t.tap(find.text('Saison 0'));
      await t.pumpAndSettle();
      expect(find.text('1. Hors-série'), findsOneWidget);
      expect(find.text('1 épisode'), findsOneWidget);
      await t.ensureVisible(find.text('Lire · Ép. 1', skipOffstage: false));
      await t.pumpAndSettle();
      await t.tap(find.text('Lire · Ép. 1'));
      await t.pumpAndSettle();
      expect(find.text('/player/special?animeId=$_id'), findsOneWidget);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.text('1. Hors-série'), findsOneWidget);
    },
  );

  testWidgets(
    '390 : le résumé corrigé se déplie et le bouton principal reprend le bon épisode',
    (t) async {
      await render(t);
      await t.tap(find.text('Suite'));
      await t.pumpAndSettle();
      expect(find.text(_summary), findsOneWidget);
      expect(find.text('Ancien résumé'), findsNothing);
      await t.ensureVisible(find.text('Réduire'));
      await t.pumpAndSettle();
      await t.tap(find.text('Réduire'));
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('Reprendre · Ép. 3'));
      await t.pumpAndSettle();
      await t.tap(find.text('Reprendre · Ép. 3'));
      await t.pumpAndSettle();
      expect(find.text('/player/e3?animeId=$_id'), findsOneWidget);
    },
  );

  testWidgets('Lire dans le menu revient à la même fiche sans la dédoubler', (
    t,
  ) async {
    await render(t);
    await t.tap(find.byTooltip('Plus d’options'));
    await t.pumpAndSettle();
    await t.tap(find.text('Lire'));
    await t.pumpAndSettle();
    expect(find.text('/player/e3?animeId=$_id'), findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.byType(CatalogScreen, skipOffstage: false), findsOneWidget);
  });

  testWidgets('liste, favori et menus de correction accessibles au toucher', (
    t,
  ) async {
    final writes = <String>[];
    final entry = UserAnimeState(
      animeId: _id,
      status: WatchStatus.planToWatch,
      totalWatchTimeSeconds: 0,
      episodesWatched: 0,
      updatedAt: DateTime.utc(2026),
    );
    await render(
      t,
      extra: [
        addToLibraryProvider.overrideWithValue((id) async {
          writes.add('liste:$id');
          return Result.ok(LibraryChange(entry));
        }),
        toggleFavoriteProvider.overrideWithValue((id) async {
          writes.add('favori:$id');
          return Result.ok(LibraryChange(entry.copyWith(isFavorite: true)));
        }),
      ],
    );
    await t.tap(find.byTooltip('Ajouter à ma liste'));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Marquer comme favori'));
    await t.pumpAndSettle();
    expect(writes, ['liste:$_id', 'favori:$_id']);
    expect(find.byTooltip('Retirer des favoris'), findsOneWidget);
    await t.tap(find.byTooltip('Plus d’options'));
    await t.pumpAndSettle();
    expect(find.text('Modifier les métadonnées…'), findsOneWidget);
    expect(find.text('Changer les images…'), findsOneWidget);
    await t.tapAt(const Offset(5, 5));
    await t.pumpAndSettle();
    await t.longPress(find.text('3. Traversée 3'));
    await t.pumpAndSettle();
    expect(find.text('Changer la vignette…'), findsOneWidget);
    await t.tap(find.text('Choisir la source…'));
    await t.pumpAndSettle();
    expect(find.text('/player/e3?animeId=$_id&sources=1'), findsOneWidget);
  });

  testWidgets(
    '320 à 200 % : le menu de suivi est utilisable avant le premier ajout',
    (t) async {
      WatchStatus? selected;
      await render(
        t,
        size: const Size(320, 640),
        scale: 2,
        extra: [
          setWatchStatusProvider.overrideWithValue((id, status) async {
            selected = status;
            return Result.ok(
              LibraryChange(
                UserAnimeState(
                  animeId: id,
                  status: status,
                  totalWatchTimeSeconds: 0,
                  episodesWatched: 0,
                  updatedAt: DateTime.utc(2026),
                ),
              ),
            );
          }),
        ],
      );
      final bookmark = find.byTooltip('Ajouter à ma liste');
      await t.ensureVisible(bookmark);
      await t.pumpAndSettle();
      await t.longPress(bookmark);
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('En pause'));
      await t.pumpAndSettle();
      await t.tap(find.text('En pause'));
      await t.pumpAndSettle();
      expect(selected, WatchStatus.onHold);
      expect(find.byTooltip('En pause · Statut et favoris'), findsOneWidget);
    },
  );

  testWidgets(
    '320 à 200 % : reprise absolue, changement de plage et liste détaillée',
    (t) async {
      await render(
        t,
        size: const Size(320, 640),
        scale: 2,
        count: 122,
        resume: 62,
      );
      expect(find.text('Reprendre · Ép. 62'), findsOneWidget);
      await t.scrollUntilVisible(
        find.text('Épisodes 51 à 100'),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await t.pumpAndSettle();
      expect(find.text('62. Traversée 62'), findsOneWidget);
      await t.tap(find.text('Épisodes 51 à 100'));
      await t.pumpAndSettle();
      expect(
        t.getRect(find.text('Épisodes 101 à 122')).right,
        lessThanOrEqualTo(320),
      );
      await t.tap(find.text('Épisodes 101 à 122'));
      await t.pumpAndSettle();
      expect(find.text('101. Traversée 101'), findsOneWidget);
      expect(find.text('Lire · Ép. 101', skipOffstage: false), findsOneWidget);
      await t.ensureVisible(find.text('22 épisodes'));
      await t.pumpAndSettle();
      await t.tap(find.text('22 épisodes'));
      await t.pumpAndSettle();
      await t.scrollUntilVisible(
        find.text('Traversée 101'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(
        t.widget<EpisodeTile>(find.byType(EpisodeTile).first).episode.id,
        'e101',
      );
      expect(find.byTooltip('Choisir la source'), findsWidgets);
      expect(t.takeException(), isNull);
    },
  );
}
