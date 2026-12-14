import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:anima/core/theme/app_theme.dart';
import 'package:anima/shared/widgets/media/media_rail.dart';

/// Une vignette survolée grandit et projette son halo hors de sa rangée.
///
/// Le rail doit malgré tout retenir ce qui défile hors cadre. Il découpait
/// donc dans les deux sens, et tranchait net le haut de la vignette survolée
/// sur une ligne horizontale invisible, juste sous le titre de section : à
/// l'écran, la carte semblait passer sous le titre.
void main() {
  Future<void> poser(WidgetTester tester) => tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.dark(),
      home: Scaffold(
        body: MediaRail(
          title: 'Top 10 du mois',
          itemCount: 6,
          itemWidth: 176,
          itemHeight: 320,
          itemBuilder: (_, i) => ColoredBox(color: Color(0xFF303030 + i)),
        ),
      ),
    ),
  );

  testWidgets('la découpe du rail ne s\'applique qu\'à l\'axe qui défile', (
    tester,
  ) async {
    await poser(tester);

    final liste = tester.widget<ListView>(find.byType(ListView));
    expect(
      liste.clipBehavior,
      Clip.none,
      reason: 'c\'est la découpe du rail qui décide, pas celle de la liste',
    );

    final decoupe = tester
        .widgetList<ClipRect>(find.byType(ClipRect))
        .where((c) => c.clipper != null)
        .single;
    final zone = decoupe.clipper!.getClip(const Size(800, 320));

    expect(zone.left, 0, reason: 'ce qui défile reste retenu');
    expect(zone.right, 800);
    expect(zone.top, lessThan(0), reason: 'le survol respire vers le haut');
    expect(zone.bottom, greaterThan(320));
  });

  testWidgets(
    'les flèches suivent les changements de largeur sans défilement préalable',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(1440, 720);
      addTearDown(t.view.reset);
      await poser(t);
      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(t.getCenter(find.byType(ListView)));
      await t.pumpAndSettle();
      final right = find.byIcon(Icons.chevron_right_rounded);
      expect(right.hitTestable(), findsNothing);
      t.view.physicalSize = const Size(1050, 720);
      await t.pumpAndSettle();
      expect(right.hitTestable(), findsOneWidget);
      await t.tap(right);
      await t.pumpAndSettle();
      expect(
        find.byIcon(Icons.chevron_left_rounded).hitTestable(),
        findsOneWidget,
      );
    },
  );

  testWidgets('la marge de survol ne coûte aucune hauteur de page', (
    tester,
  ) async {
    await poser(tester);

    // La rangée occupe exactement sa hauteur de vignette : le débordement se
    // peint dans le blanc voisin, il ne le crée pas.
    final rail = tester.getRect(find.byType(ListView));
    expect(rail.height, 320);
  });
}
