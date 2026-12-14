import 'package:anima/core/theme/app_theme.dart';
import 'package:anima/features/player/widgets/player_loader.dart';
import 'package:anima/features/player/widgets/player_controls.dart';
import 'package:anima/shared/widgets/brand_mark.dart';
import 'package:anima/shared/widgets/clay/clay_progress.dart';
import 'package:media_kit/media_kit.dart';
import 'package:mocktail/mocktail.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _Player extends Mock implements Player {}

class _Streams extends Mock implements PlayerStream {}

void main() {
  testWidgets('attente sans mouvement : chat fixe et annulation à 200 %', (
    t,
  ) async {
    await t.binding.setSurfaceSize(const Size(320, 480));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: MediaQuery(
            data: const MediaQueryData(
              disableAnimations: true,
              textScaler: TextScaler.linear(2),
            ),
            child: PlayerLoader(
              title: 'Démarrage…',
              message: 'En attente de la première image.',
              onCancel: () {},
            ),
          ),
        ),
      ),
    );
    expect(find.byType(BrandMark), findsOneWidget);
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('Annuler et revenir'));
    expect(find.text('Annuler et revenir').hitTestable(), findsOneWidget);
  });

  testWidgets(
    'lecteur compact : accès aux sources et sauts bornés par le menu',
    (t) async {
      await t.binding.setSurfaceSize(const Size(320, 480));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final player = _Player();
      final streams = _Streams();
      when(() => player.stream).thenReturn(streams);
      when(() => player.state).thenReturn(
        const PlayerState(
          position: Duration(seconds: 4),
          duration: Duration(seconds: 20),
        ),
      );
      when(() => streams.position).thenAnswer((_) => const Stream.empty());
      when(() => streams.duration).thenAnswer((_) => const Stream.empty());
      when(() => streams.buffer).thenAnswer((_) => const Stream.empty());
      when(() => streams.playing).thenAnswer((_) => const Stream.empty());
      when(() => streams.volume).thenAnswer((_) => const Stream.empty());
      Duration? seek;
      var sources = false;
      var tapped = false;
      await t.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(
            body: Stack(
              fit: StackFit.expand,
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => tapped = true,
                ),
                PlayerControls(
                  player: player,
                  title: 'Clair de lune',
                  subtitle: 'S01 É02',
                  visible: true,
                  onBack: () {},
                  onSeek: (target) => seek = target,
                  onToggleSources: () => sources = true,
                  onNext: () {},
                  onToggleFullScreen: () {},
                ),
              ],
            ),
          ),
        ),
      );
      expect(t.takeException(), isNull);
      await t.tapAt(const Offset(160, 200));
      expect(tapped, isTrue);
      await t.tap(find.byTooltip('Options de lecture'));
      await t.pumpAndSettle();
      await t.tap(find.text('Reculer de 10 s'));
      await t.pumpAndSettle();
      expect(seek, Duration.zero);
      await t.tap(find.byTooltip('Sources et langues'));
      expect(sources, isTrue);
      when(() => player.state).thenReturn(
        const PlayerState(
          position: Duration(hours: 1, minutes: 20),
          duration: Duration(hours: 2),
        ),
      );
      await t.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(2)),
              child: PlayerControls(
                key: const ValueKey('film'),
                player: player,
                title: 'Clair de lune',
                subtitle: 'Film',
                visible: true,
                onBack: () {},
                onSeek: (target) => seek = target,
                onToggleSources: () {},
                onToggleFullScreen: () {},
              ),
            ),
          ),
        ),
      );
      expect(t.takeException(), isNull);
      expect(t.getSize(find.byType(ClayScrubBar)).width, greaterThan(100));
      await t.tap(find.byType(ClayScrubBar));
      expect(seek, const Duration(hours: 1));
    },
  );
  testWidgets('la sortie reste accessible après le masquage des commandes', (
    tester,
  ) async {
    var cancelled = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: PlayerLoader(
            title: 'Recherche des sources…',
            message: 'Recherche en cours.',
            onCancel: () => cancelled = true,
          ),
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 5));
    await tester.tap(find.text('Annuler et revenir'));
    expect(cancelled, isTrue);
  });
}
