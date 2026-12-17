import 'package:anima/core/theme/app_theme.dart';
import 'package:anima/shared/widgets/clay/clay_tappable.dart';
import 'package:anima/shared/widgets/nyanim_loading.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const target = Key('target');
  Future<void> mount(
    WidgetTester t, {
    bool accessible = false,
    VoidCallback? onTap,
  }) async {
    await t.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: MediaQuery(
          data: MediaQueryData(accessibleNavigation: accessible),
          child: Center(
            child: ClayTappable(
              onTap: onTap ?? () {},
              builder: (_, _, _) =>
                  const SizedBox(key: target, width: 200, height: 200),
            ),
          ),
        ),
      ),
    );
  }

  for (final accessible in [false, true]) {
    testWidgets(
      'Survol en pixels sur une grande carte, navigation accessible $accessible',
      (t) async {
        final old = FocusManager.instance.highlightStrategy;
        FocusManager.instance.highlightStrategy =
            FocusHighlightStrategy.alwaysTraditional;
        addTearDown(() => FocusManager.instance.highlightStrategy = old);
        await mount(t, accessible: accessible);
        final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        addTearDown(mouse.removePointer);
        final center = t.getCenter(find.byKey(target));
        await mouse.moveTo(center);
        await t.pumpAndSettle();
        expect(
          t.getCenter(find.byKey(target)),
          center.translate(0, accessible ? 0 : -2),
        );
      },
    );
  }

  testWidgets(
    'La respiration se suspend hors scène et s’arrête en mouvement réduit',
    (t) async {
      Future<void> show({
        bool visible = true,
        bool reduced = false,
        bool accessible = false,
      }) => t.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: MediaQuery(
            data: MediaQueryData(
              disableAnimations: reduced,
              accessibleNavigation: accessible,
            ),
            child: TickerMode(
              enabled: visible,
              child: const NyanimLoading('Chargement'),
            ),
          ),
        ),
      );
      await show();
      await t.pump(const Duration(milliseconds: 400));
      expect(t.binding.hasScheduledFrame, isTrue);
      await show(visible: false);
      await t.pump();
      expect(t.binding.hasScheduledFrame, isFalse);
      await show();
      await t.pump();
      expect(t.binding.hasScheduledFrame, isTrue);
      await show(reduced: true);
      await t.pump();
      expect(t.binding.hasScheduledFrame, isFalse);
      await show(accessible: true);
      await t.pump();
      expect(t.binding.hasScheduledFrame, isFalse);
      expect(find.bySemanticsLabel('Chargement'), findsOneWidget);
    },
  );

  testWidgets('Après deux respirations, seul le tampon vidéo reste animé', (
    t,
  ) async {
    Future<void> show(Widget child) => t.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery(
          data: const MediaQueryData(),
          child: Center(child: child),
        ),
      ),
    );
    await show(const WaitingCat.brief());
    await t.pump(const Duration(seconds: 7));
    await t.pump();
    expect(t.binding.hasScheduledFrame, isFalse);
    await show(const WaitingCat(width: 64));
    await t.pump(const Duration(seconds: 7));
    expect(t.binding.hasScheduledFrame, isTrue);
  });

  testWidgets('Retour tactile dès le contact, annulé sans activation', (
    t,
  ) async {
    var taps = 0;
    await mount(t, onTap: () => taps++);
    final box = find.byKey(target);
    final before = t.getTopLeft(box);
    final finger = await t.startGesture(t.getCenter(box));
    await t.pump();
    await t.pump(const Duration(milliseconds: 60));
    expect(t.getTopLeft(box).dy, greaterThan(before.dy));
    await finger.cancel();
    await t.pumpAndSettle();
    expect(t.getTopLeft(box), before);
    expect(taps, 0);
  });
}
