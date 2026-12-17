import 'dart:async';

import 'package:anima/core/config/app_config.dart';
import 'package:anima/core/di/providers.dart';
import 'package:anima/core/result.dart';
import 'package:anima/core/router/app_router.dart';
import 'package:anima/core/theme/app_theme.dart';
import 'package:anima/data/local/local_torrent_engine.dart';
import 'package:anima/domain/entities/anime.dart';
import 'package:anima/domain/entities/continue_watching.dart';
import 'package:anima/domain/entities/episode.dart';
import 'package:anima/domain/entities/user.dart';
import 'package:anima/domain/entities/user_anime_state.dart';
import 'package:anima/domain/repositories/catalog_repository.dart';
import 'package:anima/domain/repositories/settings_repository.dart';
import 'package:anima/domain/repositories/sync_repository.dart';
import 'package:anima/features/catalog/catalog_controller.dart';
import 'package:anima/features/home/home_controller.dart';
import 'package:anima/features/player/player_controller.dart';
import 'package:anima/features/player/player_screen.dart';
import 'package:anima/features/player/skip_segments.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:media_kit/media_kit.dart';
import 'package:mocktail/mocktail.dart';

class _Catalog extends Mock implements CatalogRepository {}

class _Sync extends Mock implements SyncRepository {}

class _Settings extends Mock implements SettingsRepository {}

class _Session extends Mock implements PlayerSession {}

class _Player extends Mock implements Player {}

class _Streams extends Mock implements PlayerStream {}

class _Engine extends Mock implements LocalTorrentEngine {}

void main() {
  for (final action in [
    'retour',
    'automatique',
    'économie de données',
    'suite non confirmée',
    'à suivre',
    'ajout tardif',
    'refus du rail',
    'similaire manuel',
    'fin avant décompte',
    'annuler',
    'reculer',
    'pause',
    'suggestion retirée',
    'fin sans chapitre',
    'retour système',
    'retour pendant la lecture',
    'retour après changement',
  ]) {
    final mobile =
        action == 'retour après changement' ||
        action == 'retour pendant la lecture';
    Future<void> scenario(WidgetTester t) async {
      final chrome = <MethodCall>[];
      if (mobile) {
        t.view.physicalSize = const Size(320, 568);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            chrome.add(call);
            return null;
          },
        );
      }
      const source = EpisodeSource(
        id: 'version',
        infoHash: 'abc',
        magnetUri: '',
        resolution: '1080p',
        videoCodec: '',
        audioCodec: '',
        languageKind: 'vostfr',
        sourcePlatform: '',
        sizeBytes: 1,
        seeders: 1,
        leechers: 0,
      );
      const recommendation = AnimeCard(
        id: 'autre',
        canonicalTitle: 'Autre série',
        kind: 'tv',
        status: 'finished',
      );
      final session = _Session();
      final catalog = _Catalog();
      final player = _Player();
      final streams = _Streams();
      final sync = _Sync();
      final settings = _Settings();
      when(settings.getPreferences).thenAnswer(
        (_) async =>
            Result.ok(Preferences(dataSaver: action == 'économie de données')),
      );
      final hasNext = [
        'automatique',
        'économie de données',
        'suite non confirmée',
        'annuler',
        'fin avant décompte',
        'pause',
        'reculer',
      ].contains(action);
      final inRail = [
        'automatique',
        'à suivre',
        'refus du rail',
      ].contains(action);
      final rail = StreamController<List<ContinueWatchingItem>>.broadcast();
      addTearDown(rail.close);
      ContinueWatchingItem item(String id) => ContinueWatchingItem(
        animeId: id == 'episode' ? 'anime' : id,
        animeTitle: id,
        episodeId: id,
        seasonNumber: 1,
        episodeNumber: 1,
        progressSeconds: 0,
        updatedAt: DateTime.utc(2026),
      );
      var refreshes = 0;
      final saved = <UserEpisodeProgress>[];
      final write = Completer<void>();
      if (action != 'retour') write.complete();
      registerFallbackValue(
        UserEpisodeProgress(
          episodeId: '',
          animeId: '',
          updatedAt: DateTime.utc(2026),
        ),
      );
      registerFallbackValue(DateTime.utc(2026));
      when(() => sync.upsertEpisodeProgress(any())).thenAnswer((call) {
        saved.add(call.positionalArguments.single as UserEpisodeProgress);
        return write.future;
      });
      when(
        () => sync.pushWatchSession(
          clientSessionId: 'session',
          animeId: 'anime',
          episodeId: 'episode',
          startedAt: any(named: 'startedAt'),
          watchedSeconds: any(named: 'watchedSeconds'),
          fromPositionSeconds: any(named: 'fromPositionSeconds'),
          toPositionSeconds: any(named: 'toPositionSeconds'),
        ),
      ).thenAnswer((_) async {});
      final positions = StreamController<Duration>.broadcast();
      final ends = StreamController<bool>.broadcast();
      final errors = StreamController<String>.broadcast();
      final playing = StreamController<bool>.broadcast();
      addTearDown(playing.close);
      addTearDown(errors.close);
      addTearDown(positions.close);
      addTearDown(ends.close);
      var state = const PlayerState(
        playing: true,
        width: 640,
        height: 360,
        duration: Duration(seconds: 100),
      );
      void at(int seconds) {
        state = state.copyWith(position: Duration(seconds: seconds));
        positions.add(state.position);
      }

      when(() => player.stream).thenReturn(streams);
      when(() => player.state).thenAnswer((_) => state);
      when(() => streams.position).thenAnswer((_) => positions.stream);
      when(() => streams.completed).thenAnswer((_) => ends.stream);
      when(() => streams.error).thenAnswer((_) => errors.stream);
      when(() => streams.playing).thenAnswer((_) => playing.stream);
      when(() => streams.buffering).thenAnswer((_) => const Stream.empty());
      when(() => streams.duration).thenAnswer((_) => const Stream.empty());
      when(() => streams.buffer).thenAnswer((_) => const Stream.empty());
      when(() => streams.volume).thenAnswer((_) => const Stream.empty());
      when(player.stop).thenAnswer((_) async {});
      when(() => player.seek(const Duration(seconds: 50)))
          .thenAnswer((_) async {});
      when(() => player.seek(const Duration(seconds: 30)))
          .thenAnswer((_) async {});
      when(() => player.screenshot()).thenAnswer((_) async => Uint8List(1));
      when(() => session.player).thenReturn(player);
      when(() => session.clientSessionId).thenReturn('session');
      when(() => session.availableAudio).thenReturn(['ja']);
      when(
        () => session.open(
          any(),
          language: any(named: 'language'),
          advertised: any(named: 'advertised'),
        ),
      ).thenAnswer((_) async => at(1));
      when(session.chapters).thenAnswer(
        (_) async => [
          const Chapter(title: 'OP', start: Duration.zero),
          const Chapter(title: 'Part A', start: Duration(seconds: 15)),
          if (action != 'fin sans chapitre')
            const Chapter(title: 'ED', start: Duration(seconds: 85)),
        ],
      );
      when(() => catalog.getEpisodeSkips('episode', releaseId: 'version'))
          .thenAnswer((_) async => const Result.ok([]));
      when(() => catalog.prepareStream('episode', releaseId: 'version'))
          .thenAnswer(
            (_) async =>
                const Result.ok(EpisodeStream(url: 'file', infoHash: 'abc')),
          );
      final router = GoRouter(
        routes: [
          GoRoute(path: '/', builder: (_, _) => const Text('Fiche')),
          GoRoute(path: '/home', builder: (_, _) => const Text('Accueil')),
          GoRoute(
            path: '/reader',
            builder: (_, _) =>
                const PlayerScreen(episodeId: 'episode', animeId: 'anime'),
          ),
          GoRoute(
            path: '/player/:id',
            builder: (_, s) => mobile
                ? const PlayerScreen(
                    key: ValueKey('suite'),
                    episodeId: 'suite',
                    animeId: 'anime',
                  )
                : Text('Lecture de ${s.pathParameters['id']}'),
          ),
        ],
      );
      addTearDown(router.dispose);
      var available = true;
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            catalogRepositoryProvider.overrideWithValue(catalog),
            localTorrentFactoryProvider.overrideWithValue(() => null),
            syncRepositoryProvider.overrideWithValue(sync),
            settingsRepositoryProvider.overrideWithValue(settings),
            nextEpisodesProvider.overrideWith((_) async* {
              yield [if (inRail) item('episode'), item('Titre du rail')];
              yield* rail.stream;
            }),
            homeRefreshProvider.overrideWith((_) async {
              refreshes++;
            }),
            episodeProgressProvider('episode')
                .overrideWith((_) => Stream.value(null)),
            animeDetailProvider('anime').overrideWith(
              (_) => mobile || hasNext
                  ? const Anime(
                      id: 'anime',
                      canonicalTitle: 'Série',
                      kind: 'tv',
                      status: 'finished',
                      episodes: [
                        Episode(
                          id: 'episode',
                          seasonNumber: 1,
                          episodeNumber: 1,
                        ),
                        Episode(id: 'suite', seasonNumber: 1, episodeNumber: 2),
                      ],
                    )
                  : const Anime(
                      id: 'anime',
                      canonicalTitle: 'Série',
                      kind: 'tv',
                      status: 'finished',
                      episodes: [
                        Episode(
                          id: 'episode',
                          seasonNumber: 1,
                          episodeNumber: 1,
                        ),
                      ],
                    ),
            ),
            if (hasNext)
              episodeSourcesProvider('suite').overrideWith(
                (_) => EpisodeSources(
                  episodeId: 'suite',
                  totalSources: 1,
                  defaultSource: action == 'suite non confirmée'
                      ? null
                      : source,
                ),
              ),
            if (mobile) ...[
              episodeSourcesProvider('suite')
                  .overrideWith((_) => Completer<EpisodeSources>().future),
              episodeProgressProvider('suite')
                  .overrideWith((_) => Stream.value(null)),
              playerSessionProvider('suite').overrideWithValue(session),
            ],
            playerSessionProvider('episode').overrideWithValue(session),
            episodeSourcesProvider('episode').overrideWith(
              (_) => const EpisodeSources(
                episodeId: 'episode',
                seasonNumber: 1,
                episodeNumber: 1,
                defaultSource: source,
                totalSources: 1,
              ),
            ),
            similarPremiereProvider('anime').overrideWith(
              (_) => available
                  ? (card: recommendation, episodeId: 'autre:s1:e1')
                  : null,
            ),
          ],
          child: MaterialApp.router(
            routerConfig: router,
            theme: AppTheme.dark(),
          ),
        ),
      );
      router.push('/reader');
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      await t.pump();
      await t.pump(const Duration(milliseconds: 30));
      // La résiliation des flux du contrôle de démarrage peut se terminer
      // dans la zone racine du moteur Dart, hors de l'horloge simulée.
      await t.runAsync(() => Future<void>.delayed(Duration.zero));
      await t.pump();
      await t.runAsync(() => Future<void>.delayed(Duration.zero));
      await t.pump();
      expect(
        find.text("Passer l'intro"),
        findsOneWidget,
        reason: t
            .widgetList<Text>(find.byType(Text))
            .map((s) => s.data)
            .join(' / '),
      );
      expect(saved, isEmpty);
      if (mobile) {
        at(40);
        await t.pump(const Duration(milliseconds: 500));
        await t.tap(find.byTooltip('Sources et langues'));
        await t.pumpAndSettle();
        await t.binding.handlePopRoute();
        await t.pumpAndSettle();
        expect(find.byType(PlayerScreen), findsOneWidget);
        const point = Offset(287, 185);
        await t.tapAt(point);
        await t.pump(const Duration(milliseconds: 350));
        await t.pumpAndSettle();
        expect(find.byTooltip('Pause').hitTestable(), findsNothing);
        await t.tapAt(point);
        await t.pump(const Duration(milliseconds: 80));
        await t.tapAt(point);
        await t.pumpAndSettle();
        verify(() => player.seek(const Duration(seconds: 50))).called(1);
        const left = Offset(32, 185);
        await t.tapAt(left);
        await t.pump(const Duration(milliseconds: 80));
        await t.tapAt(left);
        await t.pumpAndSettle();
        verify(() => player.seek(const Duration(seconds: 30))).called(1);
        await t.tapAt(point);
        await t.pump(const Duration(milliseconds: 350));
        await t.pumpAndSettle();
        await t.tap(find.byTooltip('Plein écran'));
        await t.pump();
        expect(
          chrome.any((c) => c.arguments == 'SystemUiMode.immersiveSticky'),
          isTrue,
        );
        final ios =
            Theme.of(t.element(find.byType(PlayerScreen))).platform ==
            TargetPlatform.iOS;
        if (action == 'retour après changement') {
          if (ios) {
            await t.tap(find.byTooltip('Épisodes'));
            await t.pumpAndSettle();
            await t.tap(find.text('S1 · Épisode 2'));
          } else {
            await t.tap(find.byTooltip('Épisode suivant'));
          }
          await t.pump();
          await t.pump(const Duration(milliseconds: 500));
          expect(
            t.widget<PlayerScreen>(find.byType(PlayerScreen)).episodeId,
            'suite',
          );
          expect(saved.single.progressSeconds, 40);
        }
        expect(
          chrome.any((c) => c.arguments == 'SystemUiMode.edgeToEdge'),
          isFalse,
        );
        if (ios) {
          await t.dragFrom(const Offset(1, 200), const Offset(270, 0));
        } else {
          await t.binding.handlePopRoute();
        }
        await t.pump();
        await t.pump(const Duration(seconds: 1));
        await t.pump();
        expect(find.text('Fiche'), findsOneWidget);
        expect(find.byType(PlayerScreen), findsNothing);
        expect(saved.single.progressSeconds, 40);
        expect(
          chrome.any((c) => c.arguments == 'SystemUiMode.edgeToEdge'),
          isTrue,
        );
        expect(
          chrome
              .lastWhere(
                (c) => c.method == 'SystemChrome.setPreferredOrientations',
              )
              .arguments,
          isEmpty,
        );
        return;
      }
      if (action == 'suggestion retirée') available = false;
      rail.add([
        if (action == 'ajout tardif') item('episode'),
        item('Titre du rail'),
      ]);
      await t.pump();
      final container = ProviderScope.containerOf(
        t.element(find.byType(PlayerScreen)),
      );
      final refresh = container.listen(homeRefreshProvider, (_, _) {});
      addTearDown(refresh.close);
      await t.pump();
      expect(refreshes, 1);
      at(85);
      await t.pump();
      if (action == 'fin sans chapitre') {
        expect(saved, isEmpty);
        at(99);
        ends.add(true);
      }
      await t.pump();
      await t.pump();
      expect(saved.single.isCompleted, isTrue);
      final confirmed = hasNext && action != 'suite non confirmée';
      final suggestsRail = inRail && !confirmed;
      final suggestsSimilar =
          !confirmed &&
          !suggestsRail &&
          action != 'suggestion retirée' &&
          action != 'fin sans chapitre';
      expect(
        find.text('Autre série'),
        suggestsSimilar ? findsOneWidget : findsNothing,
      );
      expect(
        find.text('Titre du rail'),
        suggestsRail ? findsOneWidget : findsNothing,
      );
      expect(
        find.textContaining('S01 · É02'),
        confirmed ? findsOneWidget : findsNothing,
      );
      expect(
        find.text('Lecture dans 15 s'),
        (confirmed || suggestsRail) && action != 'économie de données'
            ? findsOneWidget
            : findsNothing,
      );
      switch (action) {
        case 'reculer':
          at(40);
        case 'pause':
          state = state.copyWith(playing: false);
          playing.add(false);
        case 'suggestion retirée':
          break;
        case 'retour':
          await t.sendKeyEvent(LogicalKeyboardKey.escape);
          await t.pump();
          expect(find.text('Accueil'), findsNothing);
          write.complete();
        case 'retour système':
          await t.binding.handlePopRoute();
        case 'annuler':
        case 'refus du rail':
          await t.tap(find.text('Annuler'));
          await t.pumpAndSettle();
          expect(find.text('Autre série'), findsOneWidget);
          expect(find.textContaining('Lecture dans'), findsNothing);
          await t.pump(const Duration(seconds: 16));
          expect(find.byType(PlayerScreen), findsOneWidget);
          at(99);
          ends.add(true);
        case 'fin avant décompte':
          at(99);
          ends.add(true);
        case 'fin sans chapitre':
          break;
        case 'automatique':
        case 'à suivre':
          await t.pump(const Duration(seconds: 14));
          expect(find.text('Lecture dans 1 s'), findsOneWidget);
          await t.pump(const Duration(seconds: 1));
        default:
          await t.pump(const Duration(seconds: 16));
          await t.tap(find.text('Lire maintenant'));
      }
      await t.pump();
      await t.pump(const Duration(seconds: 16));
      await t.pumpAndSettle();
      if (action.startsWith('retour') ||
          [
            'annuler',
            'refus du rail',
            'fin sans chapitre',
            'fin avant décompte',
          ].contains(action)) {
        expect(find.text('Accueil'), findsOneWidget);
        expect(refreshes, 2);
      } else if (['reculer', 'pause', 'suggestion retirée'].contains(action)) {
        expect(find.byType(PlayerScreen), findsOneWidget);
        expect(find.text('Autre série'), findsNothing);
      } else {
        final target = confirmed
            ? 'suite'
            : suggestsRail
            ? 'Titre du rail'
            : 'autre:s1:e1';
        expect(find.text('Lecture de $target'), findsOneWidget);
      }
      expect(saved.every((p) => p.isCompleted), isTrue);
      await t.pumpWidget(const SizedBox());
    }

    testWidgets(
      'générique et recommandation : $action',
      scenario,
      variant: mobile
          ? const TargetPlatformVariant({
              TargetPlatform.android,
              TargetPlatform.iOS,
            })
          : const DefaultTestVariant(),
    );
  }
  for (final (choose, remote) in [
    (false, false),
    (true, false),
    (true, true),
    (false, true),
  ]) {
    testWidgets(
      'pack ambigu ${remote ? 'distant' : 'local'} : ${choose ? 'relancer le fichier choisi' : 'annuler sans repli'}',
      (tester) async {
        final session = _Session();
        final player = _Player();
        final engine = _Engine();
        final catalog = _Catalog();
        when(() => session.player).thenReturn(player);
        when(player.stop).thenAnswer((_) async {});
        EpisodeSource source(String id) => EpisodeSource(
          id: id,
          infoHash: id,
          magnetUri: 'magnet:?$id',
          resolution: '1080p',
          videoCodec: '',
          audioCodec: '',
          languageKind: '',
          sourcePlatform: '',
          flags: const ['batch', 'season_start:1'],
          sizeBytes: 1,
          seeders: 1,
          leechers: 0,
        );
        final sources = EpisodeSources(
          episodeId: 'episode',
          seasonNumber: choose ? 2 : null,
          episodeNumber: choose ? 3 : null,
          absoluteNumber: choose ? 15 : null,
          defaultSource: source('pack'),
          totalSources: 2,
          sourcesByResolution: {
            '1080p': [source('autre')],
          },
        );
        final attempts = <Invocation>[];
        when(
          () => remote
              ? catalog.prepareStream(
                  any(),
                  releaseId: any(named: 'releaseId'),
                  position: any(named: 'position'),
                  fileIndex: any(named: 'fileIndex'),
                )
              : engine.prepare(
                  any(),
                  position: any(named: 'position'),
                  season: any(named: 'season'),
                  episode: any(named: 'episode'),
                  absolute: any(named: 'absolute'),
                  seasonStart: any(named: 'seasonStart'),
                  fileIndex: any(named: 'fileIndex'),
                ),
        ).thenAnswer((call) async {
          attempts.add(call);
          if (attempts.length > 1) {
            return const Result.err(AppFailure(code: 'stop', message: 'Arrêt'));
          }
          return const Result.err(
            TorrentFileSelectionRequired([
              (index: 4, name: 'A/Version.mkv', length: 700000000),
              (index: 0, name: 'B/Version.mkv', length: 800000000),
            ]),
          );
        });
        final router = GoRouter(
          routes: [
            GoRoute(path: '/', builder: (_, _) => const Text('Accueil')),
            GoRoute(
              path: '/reader',
              builder: (_, _) =>
                  const PlayerScreen(episodeId: 'episode', animeId: 'anime'),
            ),
          ],
        );
        addTearDown(router.dispose);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              localTorrentFactoryProvider.overrideWithValue(
                () => remote ? null : engine,
              ),
              catalogRepositoryProvider.overrideWithValue(catalog),
              nextEpisodesProvider.overrideWith((_) => Stream.value([])),
              syncRepositoryProvider.overrideWithValue(_Sync()),
              playerSessionProvider('episode').overrideWithValue(session),
              episodeSourcesProvider('episode').overrideWith((_) => sources),
              episodeProgressProvider('episode').overrideWith(
                (_) => Stream.value(
                  UserEpisodeProgress(
                    episodeId: 'episode',
                    animeId: 'anime',
                    updatedAt: DateTime.utc(2025),
                    progressSeconds: 60,
                    durationSeconds: 120,
                  ),
                ),
              ),
              animeDetailProvider('anime')
                  .overrideWith((_) => Completer<Anime>().future),
              recentDetailsProvider.overrideWithValue(const {
                'anime': Anime(
                  id: 'anime',
                  canonicalTitle: 'Anime',
                  kind: 'tv',
                  status: 'finished',
                  episodes: [
                    Episode(id: 'autre', seasonNumber: 1, episodeNumber: 1),
                    Episode(id: 'episode', seasonNumber: 4, episodeNumber: 5),
                  ],
                ),
              }),
            ],
            child: MaterialApp.router(
              theme: AppTheme.dark(),
              routerConfig: router,
            ),
          ),
        );
        router.push('/reader');
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.text('A/Version.mkv'), findsOneWidget);
        expect(find.text('B/Version.mkv'), findsOneWidget);
        expect(attempts, hasLength(1));
        await tester.tap(find.text(choose ? 'B/Version.mkv' : 'Annuler'));
        await tester.pumpAndSettle();
        expect(attempts, hasLength(choose ? 2 : 1));
        for (final (i, call) in attempts.indexed) {
          if (remote) {
            expect(call.positionalArguments.single, 'episode');
            expect(call.namedArguments[#releaseId], 'pack');
          } else {
            expect(call.positionalArguments.single, 'magnet:?pack');
            expect(call.namedArguments[#season], choose ? 2 : 4);
            expect(call.namedArguments[#episode], choose ? 3 : 5);
            expect(call.namedArguments[#absolute], choose ? 15 : null);
            expect(call.namedArguments[#seasonStart], 1);
          }
          expect(call.namedArguments[#position], .5);
          expect(call.namedArguments[#fileIndex], i == 0 ? null : 0);
        }
        if (!choose) expect(find.text('Accueil'), findsOneWidget);
        verifyNever(() => session.open(any(), startAt: any(named: 'startAt')));
      },
    );
  }

  testWidgets(
    'changer d’épisode conserve le plein écran jusqu’à la sortie du lecteur',
    (t) async {
      final first = _Player();
      final second = _Player();
      final players = {'a': first, 'b': second};
      var fullScreen = false;
      final writes = <bool>[];
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('anima/window'),
        (call) async {
          if (call.method == 'isFullScreen') return fullScreen;
          fullScreen = call.arguments['fullScreen'] as bool;
          writes.add(fullScreen);
          return null;
        },
      );
      final container = ProviderContainer(
        overrides: [
          authStateProvider.overrideWithValue(true),
          syncRepositoryProvider.overrideWithValue(_Sync()),
          episodeSourcesProvider.overrideWith(
            (_, _) => Completer<EpisodeSources>().future,
          ),
          episodeProgressProvider.overrideWith((_, _) => Stream.value(null)),
          playerSessionProvider.overrideWith((_, id) {
            final player = players[id]!;
            final session = _Session();
            when(() => session.player).thenReturn(player);
            when(player.stop).thenAnswer((_) async {});
            return session;
          }),
        ],
      );
      addTearDown(container.dispose);
      final router = container.read(routerProvider)..go('/player/a');
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(
            theme: AppTheme.dark(),
            routerConfig: router,
          ),
        ),
      );
      await t.pump();
      fullScreen =
          true; // Bouton vert de la fenêtre pendant le premier épisode.
      router.go('/player/b');
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
      verify(first.stop).called(1);
      verifyNever(second.stop);
      expect(writes, isEmpty);
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const SizedBox(),
        ),
      );
      await t.pump();
      verify(second.stop).called(1);
      expect(writes, [false]);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  for (final (restart, choose) in [
    (false, false),
    (true, false),
    (false, true),
  ]) {
    testWidgets(
      'annuler une préparation puis recevoir son URL (restart=$restart, choix=$choose)',
      (tester) async {
        if (choose) {
          tester.view.physicalSize = const Size(320, 640);
          tester.view.devicePixelRatio = 1;
          tester.platformDispatcher.textScaleFactorTestValue = 2;
          addTearDown(tester.view.reset);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        }
        final session = _Session();
        final player = _Player();
        final catalog = _Catalog();
        final sync = _Sync();
        final preparation = Completer<Result<EpisodeStream, AppFailure>>();
        const source = EpisodeSource(
          id: 'one',
          isDefault: true,
          infoHash: 'one',
          magnetUri: '',
          resolution: '720p',
          videoCodec: '',
          audioCodec: '',
          languageKind: 'vostfr',
          audioLangs: ['ja'],
          sourcePlatform: 'Version recommandée',
          sizeBytes: 1,
          seeders: 1,
          leechers: 0,
        );
        const second = EpisodeSource(
          id: 'two',
          infoHash: 'two',
          magnetUri: '',
          resolution: '720p',
          videoCodec: '',
          audioCodec: '',
          languageKind: 'vf',
          audioLangs: ['fr'],
          sourcePlatform: 'Autre version',
          sizeBytes: 1,
          seeders: 1,
          leechers: 0,
        );
        when(() => session.player).thenReturn(player);
        when(() => player.stop()).thenAnswer((_) async {});
        when(
          () => catalog.getEpisodeSources(
            'episode',
            untilCancelled: any(named: 'untilCancelled'),
          ),
        ).thenAnswer(
          (_) async => const Result.ok(
            EpisodeSources(
              episodeId: 'episode',
              defaultSource: source,
              totalSources: 2,
              sourcesByResolution: {
                '720p': [source, second],
              },
            ),
          ),
        );
        when(
          () => catalog.prepareStream(
            'episode',
            releaseId: any(named: 'releaseId'),
            position: restart ? null : .5,
          ),
        ).thenAnswer((_) => preparation.future);
        when(() => sync.watchEpisodeProgress('episode')).thenAnswer(
          (_) => Stream.value(
            UserEpisodeProgress(
              episodeId: 'episode',
              animeId: 'anime',
              updatedAt: DateTime.utc(2025),
              progressSeconds: 60,
              durationSeconds: 120,
            ),
          ),
        );
        final router = GoRouter(
          routes: [
            GoRoute(path: '/', builder: (_, _) => const Text('Accueil')),
            GoRoute(
              path: '/reader',
              builder: (_, _) => PlayerScreen(
                episodeId: 'episode',
                restart: restart,
                openSources: choose,
              ),
            ),
          ],
        );
        addTearDown(router.dispose);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              // Sur Mac et Windows aussi, le catalogue simulé doit contrôler
              // l’arrivée de l’URL après l’annulation à la place de WebTorrent.
              appConfigProvider.overrideWithValue(
                const AppConfig(
                  apiBaseUrl: 'https://example.invalid',
                  environment: AppEnvironment.dev,
                  demo: true,
                ),
              ),
              playerSessionProvider('episode').overrideWithValue(session),
              nextEpisodesProvider.overrideWith((_) => Stream.value([])),
              catalogRepositoryProvider.overrideWithValue(catalog),
              syncRepositoryProvider.overrideWithValue(sync),
            ],
            child: MaterialApp.router(
              theme: AppTheme.dark(),
              routerConfig: router,
            ),
          ),
        );
        router.push('/reader');
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump();
        if (choose) {
          verifyNever(
            () => catalog.prepareStream(
              'episode',
              releaseId: any(named: 'releaseId'),
              position: any(named: 'position'),
            ),
          );
          await tester.scrollUntilVisible(
            find.text('VF · 720p'),
            100,
            scrollable: find.byType(Scrollable).last,
          );
          await tester.pumpAndSettle();
          expect(find.textContaining('Autre version'), findsOneWidget);
          await tester.tap(find.text('VF · 720p'));
          await tester.pump();
        }
        verify(
          () => catalog.prepareStream(
            'episode',
            releaseId: choose ? 'two' : 'one',
            position: restart ? null : .5,
          ),
        ).called(1);
        if (restart) {
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        } else {
          await tester.tap(find.text('Annuler et revenir'));
        }
        preparation.complete(
          const Result.ok(EpisodeStream(url: 'http://unused', infoHash: 'one')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Accueil'), findsOneWidget);
        verifyNever(() => session.open(any(), startAt: any(named: 'startAt')));
        verify(() => player.stop()).called(1);
      },
    );
  }
}
