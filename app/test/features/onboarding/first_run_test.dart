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
import 'package:anima/features/auth/account_gateway.dart';
import 'package:anima/features/auth/register_screen.dart';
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
    'depuis une installation neuve : refus d’une adresse invalide, puis ouverture de l’inscription sur le serveur choisi',
    (t) async {
      FlutterSecureStorage.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      await FirstRunStore.requiredFor(prefs, existing: false);
      await t.pumpWidget(const ProviderScope(child: NyanimApp()));
      await t.pumpAndSettle();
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
      await tap(find.text('Continuer'));
      await tap(find.text('Créer un compte'));
      expect(find.byType(AccountGateway), findsOneWidget);
      await t.enterText(find.byType(TextField), 'http://host.example.org');
      await tap(find.text('Utiliser ce serveur'));
      expect(find.byType(RegisterScreen), findsNothing);
      await t.enterText(find.byType(TextField), 'https://host.example.org/');
      await tap(find.text('Utiliser ce serveur'));
      expect(find.byType(RegisterScreen), findsOneWidget);
      expect(
        t.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
        isTrue,
      );
      final scope = ProviderScope.containerOf(
        t.element(find.byType(RegisterScreen)),
      );
      expect(
        scope.read(appConfigProvider).apiBaseUrl,
        'https://host.example.org',
      );
      expect(scope.read(needsOnboardingProvider), isFalse);
      expect(await FirstRunStore.requiredFor(prefs, existing: true), isFalse);
      await tap(find.text('https://host.example.org'));
      await t.enterText(find.byType(TextField), 'https://other.example.org');
      await tap(find.text('Utiliser ce serveur'));
      expect(find.text('https://other.example.org'), findsOneWidget);
      expect(
        t.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
        isFalse,
      );
      expect(prefs.getString('account.server'), 'https://other.example.org');
      await t.pumpWidget(const SizedBox());
    },
  );
  test('une installation existante est dispensée, un démarrage interrompu reprend même après création du cache', () async {
    final prefs = await SharedPreferences.getInstance();
    expect(await FirstRunStore.requiredFor(prefs, existing: true), isFalse);
    await prefs.clear();
    expect(await FirstRunStore.requiredFor(prefs, existing: false), isTrue);
    expect(await FirstRunStore.requiredFor(prefs, existing: true), isTrue);
    expect(
      resolveAuthRedirect(
        isAuthenticated: false,
        needsOnboarding: true,
        location: '/home',
      ),
      '/onboarding/language',
    );
    expect(
      resolveAuthRedirect(
        isAuthenticated: false,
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
        await tap(find.text('Continuer'));
        await tap(
          size.width >= 900 ? find.text('Retour') : find.byTooltip('Retour'),
        );
        expect(find.text('3 œuvres choisies'), findsOneWidget);
        await tap(find.text('Continuer'));
        expect(await db.select(db.animeStates).get(), isEmpty);
        await tap(find.text('Continuer sans compte'));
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
