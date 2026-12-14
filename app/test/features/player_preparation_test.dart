import 'dart:async';

import 'package:anima/core/config/app_config.dart';
import 'package:anima/core/di/providers.dart';
import 'package:anima/core/result.dart';
import 'package:anima/core/router/app_router.dart';
import 'package:anima/core/theme/app_theme.dart';
import 'package:anima/data/local/local_torrent_engine.dart';
import 'package:anima/domain/entities/anime.dart';
import 'package:anima/domain/entities/episode.dart';
import 'package:anima/domain/entities/user_anime_state.dart';
import 'package:anima/domain/repositories/catalog_repository.dart';
import 'package:anima/domain/repositories/sync_repository.dart';
import 'package:anima/features/catalog/catalog_controller.dart';
import 'package:anima/features/player/player_controller.dart';
import 'package:anima/features/player/player_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:media_kit/media_kit.dart';
import 'package:mocktail/mocktail.dart';

class _Catalog extends Mock implements CatalogRepository {}

class _Sync extends Mock implements SyncRepository {}

class _Session extends Mock implements PlayerSession {}

class _Player extends Mock implements Player {}

class _Engine extends Mock implements LocalTorrentEngine {}

void main() {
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
