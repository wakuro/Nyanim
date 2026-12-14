import 'dart:async';

import 'package:anima/core/result.dart';
import 'package:anima/core/theme/app_theme.dart';
import 'package:anima/domain/entities/anime.dart';
import 'package:anima/domain/entities/user_anime_state.dart';
import 'package:anima/domain/repositories/sync_repository.dart';
import 'package:anima/features/catalog/catalog_controller.dart';
import 'package:anima/features/catalog/widgets/library_action.dart';
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final entry = UserAnimeState(
    animeId: 'a',
    status: WatchStatus.planToWatch,
    updatedAt: DateTime.utc(2026),
    episodesWatched: 0,
    totalWatchTimeSeconds: 0,
  );
  const add = 'Ajouter à ma liste';
  late Completer<Result<LibraryChange, AppFailure>> save;
  late int writes;
  late int undos;
  late int haptics;

  Future<void> render(WidgetTester tester, {bool narrow = false}) async {
    save = Completer();
    writes = undos = haptics = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'HapticFeedback.vibrate') haptics++;
        return null;
      },
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          addToLibraryProvider.overrideWithValue((_) {
            writes++;
            return save.future;
          }),
          setWatchStatusProvider.overrideWithValue(
            (_, status) async =>
                Result.ok(LibraryChange(entry.copyWith(status: status))),
          ),
          toggleFavoriteProvider.overrideWithValue(
            (_) async =>
                Result.ok(LibraryChange(entry.copyWith(isFavorite: true))),
          ),
        ],
        child: MaterialApp(
          theme: narrow ? AppTheme.light() : AppTheme.dark(),
          home: Scaffold(
            body: Center(
              child: MediaQuery(
                data: MediaQueryData(
                  textScaler: TextScaler.linear(narrow ? 2 : 1),
                  disableAnimations: narrow,
                ),
                child: SizedBox(
                  width: narrow ? 220 : 700,
                  child: Wrap(
                    children: [
                      LibraryAction(
                        animeId: 'a',
                        state: entry.copyWith(
                          isDeleted: true,
                          isFavorite: true,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('le fond éclairé couvre le libellé et le chevron', (t) async {
    await render(t);
    final control = find.byType(LibraryAction);
    final area = t.getRect(control);
    final pointer = await t.createGesture(kind: PointerDeviceKind.mouse);
    await pointer.addPointer(location: Offset.zero);
    addTearDown(pointer.removePointer);
    final background = find.descendant(
      of: control,
      matching: find.byWidgetPredicate(
        (w) =>
            w is DecoratedBox &&
            w.decoration is BoxDecoration &&
            (w.decoration as BoxDecoration).color != null,
      ),
    );
    for (final part in [
      find.text(add),
      find.byIcon(Icons.expand_more_rounded),
    ]) {
      await pointer.moveTo(t.getCenter(part));
      await t.pumpAndSettle();
      expect(
        background.evaluate().any(
          (e) =>
              (e.findRenderObject()! as RenderBox).size == area.size &&
              ((e.widget as DecoratedBox).decoration as BoxDecoration)
                      .color!
                      .a >
                  0,
        ),
        isTrue,
      );
    }
  });

  void succeed() => save.complete(
    Result.ok(
      LibraryChange(
        entry,
        undo: () async {
          undos++;
          return const Result.ok(Unit.value);
        },
      ),
    ),
  );

  testWidgets('double appui : une validation, une impulsion, annulation', (
    tester,
  ) async {
    await render(tester);
    final bounds = tester.getRect(find.byType(LibraryAction));
    await tester.tap(find.text(add));
    await tester.tap(find.text(add));
    await tester.pump();
    expect(writes, 1);
    expect(find.text('Ajout…'), findsOneWidget);
    expect(find.byIcon(Icons.check_rounded), findsNothing);
    expect(haptics, 0);
    succeed();
    await tester.pumpAndSettle();
    expect(haptics, 1);
    expect(tester.getRect(find.byType(LibraryAction)), bounds);
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);
    expect(find.text('À voir'), findsOneWidget);
    await tester.tap(find.text('Annuler'));
    await tester.pumpAndSettle();
    expect(undos, 1);
    expect(find.text(add), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets(
    'erreur locale puis réessai clavier, sans animation et texte ×2',
    (tester) async {
      await render(tester, narrow: true);
      final bounds = tester.getRect(find.byType(LibraryAction));
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      save.complete(Result.err(AppFailure.unknown('Écriture impossible.')));
      await tester.pumpAndSettle();
      expect(find.text('Écriture impossible.'), findsOneWidget);
      expect(find.byIcon(Icons.check_rounded), findsNothing);
      expect(haptics, 0);
      save = Completer();
      await tester.tap(find.text(add));
      succeed();
      await tester.pump();
      expect(writes, 2);
      expect(find.byIcon(Icons.add_rounded), findsNothing);
      expect(find.byIcon(Icons.check_rounded), findsOneWidget);
      expect(tester.getRect(find.byType(LibraryAction)), bounds);
      expect(haptics, 0);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      expect(find.text('Annuler'), findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  testWidgets('statuts et favori disponibles avant même l’ajout', (
    tester,
  ) async {
    await render(tester);
    await tester.tap(find.byTooltip('Statut et favoris'));
    await tester.pumpAndSettle();
    expect(find.text('Marquer comme favori'), findsOneWidget);
    await tester.tap(find.text('En cours'));
    await tester.pumpAndSettle();
    expect(find.text('En cours'), findsOneWidget);
    await tester.tap(find.text('En cours'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Marquer comme favori'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.favorite_rounded), findsOneWidget);
    expect(writes, 0);
  });

  testWidgets('écran de 320 px à 200 % : le menu reste accessible au clavier', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 640));
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await render(tester, narrow: true);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('Marquer comme favori'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Marquer comme favori'), findsNothing);
    expect(writes, 0);
  });
}
