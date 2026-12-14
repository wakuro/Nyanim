import 'dart:async';

import 'package:anima/core/di/providers.dart';
import 'package:anima/core/result.dart';
import 'package:anima/core/theme/app_theme.dart';
import 'package:anima/domain/entities/anime.dart';
import 'package:anima/domain/repositories/catalog_repository.dart';
import 'package:anima/features/taste/taste_controller.dart';
import 'package:anima/features/home/home_controller.dart';
import 'package:anima/features/taste/taste_screen.dart';
import 'package:anima/features/taste/taste_settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class _Catalog extends Mock implements CatalogRepository {}

const _offline = AppFailure(code: 'network_error', message: 'Hors connexion.');
const _favorite = AnimeCard(
  id: '1',
  canonicalTitle: 'Nana',
  kind: 'tv',
  status: 'finished',
);
const _rejected = AnimeCard(
  id: '2',
  canonicalTitle: 'Pluto',
  kind: 'tv',
  status: 'finished',
);
const _existing = TasteSelection(loved: [_favorite], disliked: [_rejected]);

void main() {
  late _Catalog catalog;

  setUp(() {
    catalog = _Catalog();
    when(() => catalog.getTaste())
        .thenAnswer((_) async => const Result.err(_offline));
    when(
      () => catalog.setTaste(
        lovedIds: any(named: 'lovedIds'),
        dislikedIds: any(named: 'dislikedIds'),
      ),
    ).thenAnswer((_) async => const Result.err(_offline));
  });

  Future<void> open(WidgetTester t, {VoidCallback? onSkip}) async {
    await t.pumpWidget(
      ProviderScope(
        overrides: [catalogRepositoryProvider.overrideWithValue(catalog)],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: onSkip == null
                ? const TasteSettingsScreen()
                : SingleChildScrollView(
                    child: TasteScreen(onSkip: onSkip, submitLabel: 'Terminer'),
                  ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, Finder target) async {
    await t.ensureVisible(target);
    await t.pumpAndSettle();
    await t.tap(target);
    await t.pumpAndSettle();
  }

  testWidgets(
    'après un échec de lecture, réessayer récupère les deux listes avant tout ajout',
    (t) async {
      await open(t);
      expect(find.textContaining('Hors connexion.'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      expect(find.text('Enregistrer mes goûts'), findsNothing);
      when(() => catalog.getTaste())
          .thenAnswer((_) async => const Result.ok(_existing));
      await tap(t, find.text('Réessayer'));
      expect(find.text('Nana'), findsOneWidget);
      expect(find.text('Pluto'), findsOneWidget);
      when(() => catalog.searchTaste('mon')).thenAnswer(
        (_) async => const Result.ok([
          TasteSuggestion(tmdbId: 3, animeId: '3', title: 'Monster'),
        ]),
      );
      await t.enterText(find.byType(TextField), 'mon');
      await t.pump(const Duration(milliseconds: 350));
      await t.pumpAndSettle();
      await tap(t, find.byTooltip("J'adore"));
      await tap(t, find.text('Enregistrer mes goûts'));
      verify(() => catalog.setTaste(lovedIds: ['1', '3'], dislikedIds: ['2']))
          .called(1);
      // L'échec d'écriture n'est pas une erreur de chargement.
      expect(find.textContaining('Hors connexion.'), findsOneWidget);
      expect(find.text('Réessayer'), findsNothing);
      expect(find.widgetWithText(InputChip, 'Monster'), findsOneWidget);
      expect(find.text('mon'), findsOneWidget);
      verify(() => catalog.getTaste()).called(3);
    },
  );

  test(
    'le contrôleur refuse tout envoi pendant la lecture et après son échec',
    () async {
      final pending = Completer<Result<TasteSelection, AppFailure>>();
      when(() => catalog.getTaste()).thenAnswer((_) => pending.future);
      final container = ProviderContainer(
        overrides: [catalogRepositoryProvider.overrideWithValue(catalog)],
      );
      addTearDown(container.dispose);
      container.listen(tasteControllerProvider, (_, _) {});
      final controller = container.read(tasteControllerProvider.notifier);
      controller.toggle(_favorite, loveIt: true);
      await controller.submit();
      pending.complete(const Result.err(_offline));
      await pending.future;
      controller.toggle(_rejected, loveIt: true);
      await controller.submit();
      verifyNever(
        () => catalog.setTaste(
          lovedIds: any(named: 'lovedIds'),
          dislikedIds: any(named: 'dislikedIds'),
        ),
      );
      expect(container.read(tasteControllerProvider).canSubmit, isFalse);
    },
  );

  test(
    'Mes goûts réutilise la sélection déjà reçue par le carrousel',
    () async {
      final container = ProviderContainer(
        overrides: [catalogRepositoryProvider.overrideWithValue(catalog)],
      );
      addTearDown(container.dispose);
      await container.read(heroTasteProvider.notifier).updateTaste(_existing);
      final selection = container.read(tasteControllerProvider);
      expect(selection.loved.single.id, '1');
      expect(selection.disliked.single.id, '2');
      expect(selection.loading, isFalse);
      verifyNever(catalog.getTaste);
      when(catalog.getTaste).thenAnswer(
        (_) async => const Result.ok(TasteSelection(loved: [_favorite])),
      );
      container.listen(tasteControllerProvider, (_, _) {});
      final controller = container.read(tasteControllerProvider.notifier);
      controller.toggle(_rejected, loveIt: true);
      await controller.submit();
      verifyNever(
        () => catalog.setTaste(
          lovedIds: any(named: 'lovedIds'),
          dislikedIds: any(named: 'dislikedIds'),
        ),
      );
      expect(
        container.read(tasteControllerProvider).error,
        contains('autre appareil'),
      );
      expect(container.read(tasteControllerProvider).loved, [
        _favorite,
        _rejected,
      ]);
      container.invalidate(tasteControllerProvider);
      expect(container.read(tasteControllerProvider).disliked, isEmpty);
    },
  );

  testWidgets('l’inscription permet toujours de passer si la lecture échoue', (
    t,
  ) async {
    var skipped = false;
    await open(t, onSkip: () => skipped = true);
    expect(find.byType(TextField), findsOneWidget);
    final controller = ProviderScope.containerOf(
      t.element(find.byType(TasteScreen)),
    ).read(tasteControllerProvider.notifier);
    controller.toggle(_favorite, loveIt: true);
    await t.pumpAndSettle();
    await tap(t, find.text('Terminer'));
    verify(() => catalog.setTaste(lovedIds: ['1'], dislikedIds: [])).called(1);
    expect(find.widgetWithText(InputChip, 'Nana'), findsOneWidget);
    await tap(t, find.text('Plus tard'));
    expect(skipped, isTrue);
  });

  test('une réponse d’enregistrement tardive ne remplace pas les modifications suivantes', () async {
    when(() => catalog.getTaste())
        .thenAnswer((_) async => const Result.ok(_existing));
    final pending = Completer<Result<TasteSelection, AppFailure>>();
    when(() => catalog.setTaste(lovedIds: ['1'], dislikedIds: ['2']))
        .thenAnswer((_) => pending.future);
    final container = ProviderContainer(
      overrides: [catalogRepositoryProvider.overrideWithValue(catalog)],
    );
    addTearDown(container.dispose);
    container.listen(tasteControllerProvider, (_, _) {});
    await container.pump();
    final controller = container.read(tasteControllerProvider.notifier);
    final saving = controller.submit();
    controller.toggle(_rejected, loveIt: true);
    pending.complete(const Result.ok(_existing));
    await saving;
    final state = container.read(tasteControllerProvider);
    expect(state.loved.map((card) => card.id), ['1', '2']);
    expect(state.disliked, isEmpty);
    expect(state.saved, isFalse);
    expect(state.canSubmit, isTrue);
  });
}
