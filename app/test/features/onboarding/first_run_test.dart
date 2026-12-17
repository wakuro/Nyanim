import 'package:anima/core/di/providers.dart';
import 'package:anima/core/router/app_router.dart';
import 'package:anima/core/theme/app_theme.dart';
import 'package:anima/data/local/database.dart';
import 'package:anima/data/repositories/first_run_store.dart';
import 'package:anima/data/repositories/local_settings.dart';
import 'package:anima/domain/entities/anime.dart';
import 'package:anima/domain/repositories/catalog_repository.dart';
import 'package:anima/features/home/home_controller.dart';
import 'package:anima/features/library/library_screen.dart';
import 'package:anima/features/onboarding/first_run.dart';
import 'package:anima/main.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Catalog extends Mock implements CatalogRepository {}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  testWidgets(
    'un ancien serveur ne restaure aucune session et le parcours reste local',
    (t) async {
      SharedPreferences.setMockInitialValues({
        'account.server': 'https://ancien.example.org',
      });
      FlutterSecureStorage.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      await FirstRunStore.requiredFor(prefs, existing: false);
      final db = AppDatabase.inMemory();
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            homeRefreshProvider.overrideWith((_) async {}),
          ],
          child: const NyanimApp(),
        ),
      );
      await t.pumpAndSettle();
      final container = ProviderScope.containerOf(
        t.element(find.byType(NyanimApp)),
        listen: false,
      );
      expect(container.exists(sessionChangesProvider), isFalse);
      expect(find.byType(FirstRunScreen), findsOneWidget);
      Future<void> tap(Finder f) async {
        await Scrollable.ensureVisible(t.element(f), alignment: .5);
        await t.pumpAndSettle();
        await t.tap(f);
        await t.pumpAndSettle();
      }

      await tap(find.text('Continuer'));
      for (final id in starterCards.keys.take(3)) {
        await tap(find.byKey(ValueKey(id)));
      }
      await tap(find.text('Terminer'));
      expect(container.read(routerProvider).state.uri.path, '/home');
      expect(container.read(profileKeyProvider), guestDatabaseFile);
      expect(container.read(accountSessionProvider), isNull);
      expect(find.textContaining('compte'), findsNothing);
      expect(await FirstRunStore.requiredFor(prefs, existing: true), isFalse);
      await t.pumpWidget(const SizedBox());
      await t.pump(Duration.zero);
      await db.close();
    },
  );
  test('une installation existante est dispensée, un démarrage interrompu reprend même après création du cache', () async {
    final prefs = await SharedPreferences.getInstance();
    expect(await FirstRunStore.requiredFor(prefs, existing: true), isFalse);
    await prefs.clear();
    expect(await FirstRunStore.requiredFor(prefs, existing: false), isTrue);
    expect(await FirstRunStore.requiredFor(prefs, existing: true), isTrue);
    expect(
      resolveLocalRedirect(needsOnboarding: true, location: '/home'),
      '/onboarding/language',
    );
    expect(
      resolveLocalRedirect(
        needsOnboarding: true,
        location: '/onboarding/language',
      ),
      isNull,
    );
  });

  test('les goûts initiaux classent les vraies sorties même si les œuvres choisies en sont absentes', () async {
    final prefs = await SharedPreferences.getInstance();
    await FirstRunStore.save(
      guestDatabaseFile,
      'vf',
      starterCards.values.take(3).toList(),
    );
    expect(await FirstRunStore.requiredFor(prefs, existing: true), isFalse);
    final container = ProviderContainer(
      overrides: [
        catalogRepositoryProvider.overrideWithValue(_Catalog()),
        homeRefreshProvider.overrideWith((_) async {}),
        continueWatchingProvider.overrideWith((_) => Stream.value([])),
        homeSectionsProvider.overrideWith(
          (_) => Stream.value([
            HomeSection(
              key: 'top_month',
              title: 'Top',
              items: [
                for (var i = 0; i < 9; i++)
                  AnimeCard(
                    id: 'test$i',
                    canonicalTitle: 'Titre $i',
                    kind: 'tv',
                    status: 'finished',
                    coverImageUrl: 'https://example.org/$i',
                    genres: [i == 8 ? 'Aventure' : 'Sport'],
                  ),
              ],
            ),
          ]),
        ),
      ],
    );
    addTearDown(container.dispose);
    container.listen(forYouProvider, (_, __) {});
    await container.read(homeSectionsProvider.future);
    await Future<void>.delayed(Duration.zero);
    expect(container.read(forYouProvider).items.first.id, 'test8');
    expect(
      container
          .read(forYouProvider)
          .items
          .every((c) => c.id.startsWith('test')),
      isTrue,
    );
    expect(
      (await LocalSettingsRepository(
        'other',
      ).getPreferences()).valueOrNull!.onboardingCompleted,
      isFalse,
    );
  });

  for (final size in [
    const Size(390, 844),
    const Size(1120, 720),
    const Size(320, 568),
    const Size(844, 390),
  ]) {
    testWidgets(
      '$size : recherche, minimum de trois, retour et enregistrement local',
      (t) async {
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = size;
        addTearDown(t.view.reset);
        final db = AppDatabase.inMemory();
        addTearDown(db.close);
        final container = ProviderContainer(
          overrides: [
            databaseProvider.overrideWithValue(db),
            catalogRepositoryProvider.overrideWithValue(_Catalog()),
            needsOnboardingProvider.overrideWith((_) => true),
          ],
        );
        addTearDown(container.dispose);
        await t.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: AppTheme.dark(),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: TextScaler.linear(size.width == 320 ? 2 : 1),
                ),
                child: child!,
              ),
              home: const FirstRunScreen(),
            ),
          ),
        );
        await t.pumpAndSettle();
        Future<void> tap(Finder f) async {
          await Scrollable.ensureVisible(t.element(f), alignment: .5);
          await t.pumpAndSettle();
          await t.tap(f);
          await t.pumpAndSettle();
          expect(t.takeException(), isNull);
        }

        await tap(find.text('VF'));
        await tap(find.text('Continuer'));
        await tap(find.byKey(const ValueKey('anilist:154587')));
        await tap(find.byKey(const ValueKey('anilist:151807')));
        expect(
          t.widget<FilledButton>(find.byType(FilledButton)).onPressed,
          isNull,
        );
        await t.enterText(find.byType(TextField), 'your name');
        await t.pump();
        expect(find.byKey(const ValueKey('anilist:154587')), findsNothing);
        await tap(find.byKey(const ValueKey('anilist:21519')));
        expect(find.text('Terminer'), findsOneWidget);
        await tap(
          size.width >= 900 ? find.text('Retour') : find.byTooltip('Retour'),
        );
        await tap(find.text('Continuer'));
        expect(find.text('3 œuvres choisies'), findsOneWidget);
        expect(await db.select(db.animeStates).get(), isEmpty);
        await tap(find.text('Terminer'));
        final states = await db.select(db.animeStates).get();
        expect(
          states.map((s) => s.animeId),
          unorderedEquals(starterCards.keys.take(3)),
        );
        for (final state in states) {
          expect(state.status, 'completed');
          expect(state.totalWatchTimeSeconds, 0);
          expect(state.episodesWatched, 0);
          expect(state.isFavorite, isFalse);
        }
        expect(await db.select(db.episodeProgressTable).get(), isEmpty);
        expect(await db.select(db.watchedSessions).get(), isEmpty);
        expect(await db.select(db.vostfrProofs).get(), isEmpty);
        expect(await db.select(db.syncOutbox).get(), isEmpty);
        container.listen(libraryProvider, (_, __) {});
        await container.read(libraryProvider.future);
        final offline = await container.read(libraryCardsProvider.future);
        expect(offline.keys, unorderedEquals(starterCards.keys.take(3)));
        expect(offline['anilist:154587']?.displayTitle, 'Frieren');
        expect(await db.select(db.cachedAnimes).get(), isEmpty);
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getStringList('local.taste.$guestDatabaseFile'), [
          '+anilist:154587',
          '+anilist:151807',
          '+anilist:21519',
        ]);
        expect(
          (await LocalSettingsRepository(
            guestDatabaseFile,
          ).getPreferences()).valueOrNull!.preferredLangs,
          ['vf'],
        );
        expect(container.read(needsOnboardingProvider), isFalse);
      },
    );
  }
}
