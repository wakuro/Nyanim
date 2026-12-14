import 'dart:ui' as ui;

import 'package:anima/core/theme/app_palette.dart';
import 'package:anima/core/theme/appearance_controller.dart';
import 'package:anima/core/theme/desktop_icon.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'seul le dernier choix est envoyé en PNG à la fenêtre',
    (t) async {
      SharedPreferences.setMockInitialValues({});
      final controller = AppearanceController();
      addTearDown(controller.dispose);
      final calls = <MethodCall>[];
      const channel = MethodChannel('anima/window');
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call);
        throw MissingPluginException();
      });
      Future<void> change(ColorPalette palette) async {
        await controller.select(palette: palette);
        await t.pumpWidget(
          Theme(
            data: ThemeData.dark(),
            child: DesktopIcon(
              appearance: controller.value,
              child: const SizedBox(),
            ),
          ),
        );
      }

      await change(ColorPalette.iris);
      await t.pump(const Duration(milliseconds: 80));
      await change(ColorPalette.coral);
      await t.pump(const Duration(milliseconds: 80));
      expect(calls, isEmpty);
      await t.pump(const Duration(milliseconds: 50));
      final size = defaultTargetPlatform == TargetPlatform.windows ? 256 : 1024;
      final expected = await t.runAsync(
        () => renderIcon((ColorPalette.coral, Brightness.dark), size: size),
      );
      // Le codec, la rastérisation et l'encodage PNG tournent hors de
      // l'horloge simulée du test. Rendre la main au moteur entre deux pumps.
      final elapsed = Stopwatch()..start();
      while (calls.isEmpty && elapsed.elapsed < const Duration(seconds: 5)) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await t.pump();
      }
      await t.pump();
      expect(calls.single.method, 'setAppIcon');
      expect(calls.single.arguments, expected);
      expect(t.takeException(), isNull);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.windows,
    }),
  );
  test(
    'le système pilote le mode automatique, une icône fixe reste identique',
    () async {
      SharedPreferences.setMockInitialValues({
        'appearance': 'lagoon:system',
        'iconPalette': 'ancienne',
      });
      final controller = AppearanceController();
      addTearDown(controller.dispose);
      await controller.select();
      for (final mode in Brightness.values) {
        expect(iconStyle(controller.value, mode), (ColorPalette.lagoon, mode));
      }
      await controller.select(iconPalette: ColorPalette.iris);
      await controller.select(palette: ColorPalette.coral);
      for (final mode in Brightness.values) {
        expect(iconStyle(controller.value, mode), (
          ColorPalette.iris,
          Brightness.dark,
        ));
      }
    },
  );

  for (final size in [256, 1024]) {
    test(
      'PNG $size : coins transparents et chat contrasté dans les deux modes',
      () async {
        for (final mode in Brightness.values) {
          final bytes = await renderIcon((
            ColorPalette.lagoon,
            mode,
          ), size: size);
          final codec = await ui.instantiateImageCodec(bytes);
          final image = (await codec.getNextFrame()).image;
          final data = (await image.toByteData())!;
          expect((image.width, image.height), (size, size));
          expect(data.getUint8(3), 0);
          final p = AppPalette.fromSeed(ColorPalette.lagoon.seed, mode);
          for (final (row, expected) in [
            (size ~/ 2, p.isDark ? p.accentSoft : p.brandDeep),
            (size ~/ 5, p.isDark ? p.brand : p.accentSoft),
          ]) {
            final start = (size * row + size ~/ 2) * 4;
            for (var c = 0; c < 3; c++) {
              expect(
                data.getUint8(start + c),
                closeTo((expected.toARGB32() >> ((2 - c) * 8)) & 255, 2),
              );
            }
          }
          image.dispose();
          codec.dispose();
        }
      },
    );
  }
}
