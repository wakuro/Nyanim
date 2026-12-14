import 'package:anima/core/theme/app_theme.dart';
import 'package:anima/domain/entities/anime.dart';
import 'package:anima/shared/widgets/media/poster_card.dart';
import 'package:anima/shared/widgets/media/smart_image.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'survol clair : le titre reste lisible et les actions apparaissent sans glisser en mouvement réduit',
    (t) async {
      final theme = AppTheme.light();
      final oldStrategy = FocusManager.instance.highlightStrategy;
      FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.alwaysTraditional;
      addTearDown(() => FocusManager.instance.highlightStrategy = oldStrategy);
      await t.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Scaffold(
            body: MediaQuery(
              data: const MediaQueryData(disableAnimations: true),
              child: Center(
                child: SizedBox(
                  height: 336,
                  child: PosterCard(
                    width: 176,
                    card: const AnimeCard(
                      id: 'a',
                      canonicalTitle: 'Lune',
                      kind: 'tv',
                      status: 'finished',
                    ),
                    onTap: () {},
                    onPlay: () {},
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(t.getCenter(find.byType(SmartImage)));
      await t.pump();
      await t.pump(const Duration(milliseconds: 16));
      final ink = t.widget<Text>(find.text('Lune')).style!.color!;
      final bg = theme.scaffoldBackgroundColor;
      expect(
        (bg.computeLuminance() + .05) / (ink.computeLuminance() + .05),
        greaterThanOrEqualTo(4.5),
      );
      final play = find.byTooltip('Reprendre');
      expect(
        t.getRect(find.byType(SmartImage)).contains(t.getCenter(play)),
        isTrue,
      );
      final position = t.getCenter(play);
      await t.pumpAndSettle();
      expect(t.getCenter(play), position);
    },
  );

  testWidgets(
    'la fiche au clavier et la reprise au survol restent distinctes',
    (t) async {
      final events = <String>[];
      await t.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                height: 336,
                child: PosterCard(
                  width: 176,
                  card: const AnimeCard(
                    id: 'a',
                    canonicalTitle: 'Lune',
                    kind: 'tv',
                    status: 'finished',
                  ),
                  onTap: () => events.add('fiche'),
                  onPlay: () => events.add('reprise'),
                ),
              ),
            ),
          ),
        ),
      );
      final image = find.byType(SmartImage);
      final before = t.getRect(image);
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await t.pumpAndSettle();
      expect(
        t.getSemantics(find.text('Lune')),
        isSemantics(isButton: true, isFocused: true, hasTapAction: true),
      );
      expect(t.getRect(image), before);
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(events, ['fiche']);
      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(before.center);
      await t.pumpAndSettle();
      final play = t.getCenter(find.byTooltip('Reprendre'));
      await mouse.moveTo(play);
      await t.pumpAndSettle();
      await mouse.down(play);
      await mouse.up();
      await t.pumpAndSettle();
      expect(events, ['fiche', 'reprise']);
    },
  );
}
