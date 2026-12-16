/// Géométrie de la barre de lecture.
///
/// Une barre de progression se juge au pixel : un remplissage haut de zéro
/// est invisible, un rail large de la seule portion écoulée rétrécit sous le
/// curseur, et un remplissage centré plutôt qu'aligné à gauche ment sur la
/// position. Aucun de ces trois défauts ne fait planter quoi que ce soit —
/// d'où ces mesures, seules capables de les attraper.
library;

import 'package:anima/core/theme/app_theme.dart';
import 'package:anima/shared/widgets/clay/clay_progress.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const double _railWidth = 400;

Future<void> _pump(
  WidgetTester tester, {
  required Duration position,
  Duration total = const Duration(minutes: 10),
  double buffered = 0.5,
  ValueChanged<Duration>? onSeek,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.dark(),
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: _railWidth,
            child: ClayScrubBar(
              position: position,
              duration: total,
              buffered: buffered,
              onSeek: onSeek ?? (_) {},
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// Le remplissage écoulé — le dégradé, par opposition au tampon uni.
Finder get _elapsed => find.byKey(ClayScrubBar.elapsedKey);
Finder get _rail => find.byKey(ClayScrubBar.railKey);
Finder get _thumb => find.byKey(ClayScrubBar.thumbKey);

void main() {
  testWidgets('la poignée reste centrée au bout du trait pendant le survol', (
    tester,
  ) async {
    await _pump(tester, position: const Duration(minutes: 1));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    await mouse.moveTo(tester.getCenter(_rail));
    await tester.pump();
    await tester.pump(Motion.fast ~/ 2);
    expect(tester.getCenter(_thumb), tester.getRect(_elapsed).centerRight);
    await tester.pumpAndSettle();
    for (final seconds in [0, 60, 521, 600]) {
      await _pump(tester, position: Duration(seconds: seconds));
      expect(tester.getCenter(_thumb), tester.getRect(_elapsed).centerRight);
    }
    await mouse.removePointer();
  });

  testWidgets('le glisser suit le doigt et valide la position au relâchement', (
    tester,
  ) async {
    Duration? seek;
    await _pump(
      tester,
      position: Duration.zero,
      onSeek: (value) => seek = value,
    );
    final rail = tester.getRect(_rail);
    final drag = await tester.startGesture(rail.center);
    await drag.moveBy(const Offset(50, 0));
    final target = rail.centerLeft + const Offset(320, 0);
    await drag.moveTo(target);
    await tester.pumpAndSettle();
    expect(tester.getRect(_elapsed).centerRight, target);
    expect(tester.getCenter(_thumb), target);
    await drag.up();
    expect(seek, const Duration(minutes: 8));
  });

  testWidgets('le rail occupe toute la largeur, quelle que soit la position', (
    tester,
  ) async {
    for (final position in [
      Duration.zero,
      const Duration(minutes: 3),
      const Duration(minutes: 10),
    ]) {
      await _pump(tester, position: position);
      expect(
        tester.getSize(_rail).width,
        _railWidth,
        reason: 'le rail suit la progression au lieu de rester plein',
      );
    }
  });

  testWidgets('le remplissage a une hauteur visible', (tester) async {
    await _pump(tester, position: const Duration(minutes: 5));
    expect(
      tester.getSize(_elapsed).height,
      greaterThan(0),
      reason: 'un remplissage plat est un remplissage invisible',
    );
  });

  testWidgets('le remplissage part du bord gauche', (tester) async {
    await _pump(tester, position: const Duration(minutes: 5));
    expect(
      tester.getTopLeft(_elapsed).dx,
      moreOrLessEquals(tester.getTopLeft(_rail).dx, epsilon: 0.5),
      reason: 'centré plutôt qu\'aligné, il ment sur la position',
    );
  });

  testWidgets('la largeur du remplissage suit la fraction écoulée', (
    tester,
  ) async {
    await _pump(tester, position: const Duration(minutes: 5));
    expect(tester.getSize(_elapsed).width, moreOrLessEquals(200, epsilon: 1));

    await _pump(tester, position: const Duration(minutes: 9));
    expect(tester.getSize(_elapsed).width, moreOrLessEquals(360, epsilon: 1));
  });

  testWidgets('une durée inconnue ne remplit rien et ne casse rien', (
    tester,
  ) async {
    // À l'ouverture, mpv n'a pas encore annoncé la durée : diviser par elle
    // donnerait NaN, et Flutter refuse de peindre une largeur NaN.
    await _pump(
      tester,
      position: const Duration(minutes: 2),
      total: Duration.zero,
      buffered: 0,
    );
    expect(tester.takeException(), isNull);
    expect(tester.getSize(_elapsed).width, 0);
  });
}
