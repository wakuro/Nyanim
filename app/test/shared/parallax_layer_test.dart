/// Amplitude réelle du parallaxe.
///
/// La couche appliquait deux translations : un `Transform.translate` en
/// pixels, et un `AnimatedSlide` dont l'offset est une *fraction de la taille
/// de l'enfant* — nourri du même décalage en pixels divisé par 100. Sur un
/// bandeau large, ce « pour cent » pesait des dizaines de pixels, soit bien
/// plus que l'amplitude demandée, et l'image sortait de son cadre.
///
/// Ces mesures fixent le contrat : le déplacement vaut `amplitude × parallaxe
/// de profondeur`, en pixels, et rien de plus.
library;

import 'package:anima/core/theme/clay_tokens.dart';
import 'package:anima/shared/widgets/spatial/spatial_stage.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const Key _markKey = Key('parallax-enfant');
const double _stage = 400;
const double _amplitude = 16;

Future<Offset> _shiftAtCorner(WidgetTester tester, Depth depth) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: _stage,
            height: _stage,
            child: SpatialStage(
              amplitude: _amplitude,
              child: ParallaxLayer(
                depth: depth,
                child: SizedBox.expand(
                  child: ColoredBox(
                    color: const Color(0xFF000000),
                    child: SizedBox.shrink(key: _markKey),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  final rest = tester.getTopLeft(find.byKey(_markKey));

  // Presque le coin inférieur droit : le pointeur normalisé y vaut (1, 1),
  // donc le décalage est maximal. Un pixel en retrait, car survoler la
  // bordure exacte déclenche la sortie plutôt que le survol.
  final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await gesture.addPointer(location: Offset.zero);
  await tester.pump();
  await gesture.moveTo(
    tester.getBottomRight(find.byType(SpatialStage)) - const Offset(1, 1),
  );
  await tester.pumpAndSettle();

  final shift = tester.getTopLeft(find.byKey(_markKey)) - rest;
  // Retiré ici plutôt qu'en fin de test : une mesure peut en suivre une
  // autre, et deux pointeurs simultanés font échouer le suivi de souris.
  await gesture.removePointer();
  await tester.pump();
  return shift;
}

void main() {
  testWidgets('le décalage vaut l\'amplitude fois la profondeur, en pixels', (
    tester,
  ) async {
    final shift = await _shiftAtCorner(tester, Depth.background);
    final attendu = _amplitude * Depth.background.parallax; // 16 × 0,14

    expect(shift.dx, moreOrLessEquals(attendu, epsilon: 0.5));
    expect(shift.dy, moreOrLessEquals(attendu, epsilon: 0.5));
  });

  testWidgets('une couche plus proche bouge plus, dans le même rapport', (
    tester,
  ) async {
    final fond = await _shiftAtCorner(tester, Depth.background);
    final devant = await _shiftAtCorner(tester, Depth.raised);

    expect(
      devant.dx / fond.dx,
      moreOrLessEquals(
        Depth.raised.parallax / Depth.background.parallax,
        epsilon: 0.05,
      ),
    );
  });

  testWidgets('le déplacement reste très inférieur à la taille de la scène', (
    tester,
  ) async {
    // Le garde-fou qui manquait : un décalage proportionnel à l'enfant
    // plutôt qu'à l'amplitude grandit avec la scène, et finit par sortir du
    // cadre quelle que soit la découpe posée autour.
    final shift = await _shiftAtCorner(tester, Depth.floating);
    expect(shift.dx.abs(), lessThan(_stage * 0.05));
  });
}
