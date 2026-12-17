/// Un clic sur un épisode doit le lancer.
///
/// La tuile est enveloppée dans une zone de menu contextuel — clic droit,
/// ctrl+clic, appui long. Trois reconnaisseurs se disputent donc le même
/// pointeur, et l'arène des gestes n'a pas d'issue évidente : si l'un d'eux
/// s'adjuge le clic ordinaire, la tuile ne réagit plus du tout. Pas de
/// message, pas d'écran noir — rien. C'est exactement ce qu'on ne pourrait
/// pas diagnostiquer depuis une capture d'écran.
library;

import 'package:anima/core/theme/app_theme.dart';
import 'package:anima/domain/entities/episode.dart';
import 'package:anima/features/catalog/menus/episode_menu.dart';
import 'package:anima/features/catalog/widgets/episode_tile.dart';
import 'package:anima/shared/widgets/media/smart_image.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

const _episode = Episode(
  id: 'ep-1',
  seasonNumber: 4,
  episodeNumber: 21,
  title: 'Chronoa la Brave – Partie 2',
  sourceCount: 2,
);

Future<int> _poser(WidgetTester tester, {required VoidCallback onPlay}) async {
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 260,
              child: EpisodeContextMenu(
                episode: _episode,
                animeId: 'a',
                siblings: const [_episode],
                child: EpisodeTile(
                  episode: _episode,
                  tone: AppTheme.dark().colorScheme.primary,
                  onPlay: onPlay,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  return 0;
}

void main() {
  testWidgets('la vignette prend le relais si le visuel HD échoue', (
    tester,
  ) async {
    for (final rail in [true, false]) {
      const hd = 'demo://hd';
      const thumbnail = 'demo://miniature';
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(
            body: SizedBox(
              width: 260,
              child: EpisodeTile(
                key: ValueKey(rail),
                inRail: rail,
                tone: Colors.black,
                onPlay: () {},
                episode: const Episode(
                  id: 'ep',
                  seasonNumber: 1,
                  episodeNumber: 1,
                  stillImageUrl: hd,
                  thumbnailUrl: thumbnail,
                ),
              ),
            ),
          ),
        ),
      );
      SmartImage image() => tester.widget(find.byType(SmartImage));
      expect(image().url, hd);
      image().onError?.call(hd);
      await tester.pump();
      expect(image().url, thumbnail);
    }
  });

  testWidgets('un clic ordinaire lance l\'épisode', (tester) async {
    var lances = 0;
    await _poser(tester, onPlay: () => lances++);

    await tester.tap(find.byType(EpisodeTile));
    await tester.pump();

    expect(lances, 1, reason: 'le clic n\'a atteint personne');
  });

  testWidgets('un clic droit n\'en lance pas la lecture', (tester) async {
    var lances = 0;
    await _poser(tester, onPlay: () => lances++);

    await tester.tap(find.byType(EpisodeTile), buttons: kSecondaryButton);
    await tester.pumpAndSettle();

    expect(lances, 0);
  });

  testWidgets('ctrl+clic ouvre le menu au lieu de lancer', (tester) async {
    // Sur macOS, l'embarqueur ne traduit pas ctrl+clic en clic droit : il
    // arrive comme un clic primaire. Sans traitement, on verrait la lecture
    // démarrer derrière le menu qu'on vient d'ouvrir.
    var lances = 0;
    await _poser(tester, onPlay: () => lances++);

    await simulateKeyDownEvent(LogicalKeyboardKey.controlLeft);
    addTearDown(() => simulateKeyUpEvent(LogicalKeyboardKey.controlLeft));
    await tester.tap(find.byType(EpisodeTile));
    await tester.pumpAndSettle();

    expect(lances, 0, reason: 'la lecture partait derrière le menu');
  });

  testWidgets('le clic droit sur un épisode corrige l\'épisode, pas l\'œuvre', (
    tester,
  ) async {
    // Le seul menu d'épisode qui proposait de changer images et
    // métadonnées ouvrait les éditeurs de la série entière.
    await _poser(tester, onPlay: () {});

    await tester.tap(find.byType(EpisodeTile), buttons: kSecondaryButton);
    await tester.pumpAndSettle();

    expect(find.text('Modifier les métadonnées…'), findsOneWidget);
    expect(find.text('Changer la vignette…'), findsOneWidget);
    expect(find.text('Restaurer l\'épisode d\'origine'), findsOneWidget);
    expect(find.text('Changer les images…'), findsNothing);
  });
}
