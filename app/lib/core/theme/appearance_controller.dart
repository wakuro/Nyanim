import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_palette.dart';
import 'clay_tokens.dart';

enum ColorPalette {
  plum('Prune', AppPalette.kSeed),
  ocean('Océan', Color(0xFF305E78)),
  sage('Sauge', Color(0xFF44654C)),
  amber('Ambre', Color(0xFF805120)),
  iris('Iris', Color(0xFF57448C)),
  coral('Corail', Color(0xFF913F42)),
  lagoon('Lagon', Color(0xFF246761)),
  slate('Ardoise', Color(0xFF4A5264));

  const ColorPalette(this.label, this.seed);

  final String label;
  final Color seed;
}

const carouselIntervals = [
  Duration(seconds: 6),
  Motion.carousel,
  Duration(seconds: 15),
];

typedef Appearance = ({
  ColorPalette palette,
  ColorPalette? iconPalette,
  ThemeMode mode,
  bool autoRotate,
  Duration interval,
  bool reduceMotion,
});

final appearanceControllerProvider = Provider<AppearanceController>((ref) {
  final controller = AppearanceController();
  ref.onDispose(controller.dispose);
  return controller;
});

/// Préférence de l'appareil, partagée entre les sessions de l'application.
class AppearanceController extends ValueNotifier<Appearance> {
  AppearanceController()
    : super((
        palette: ColorPalette.plum,
        iconPalette: null,
        mode: ThemeMode.dark,
        autoRotate: true,
        interval: Motion.carousel,
        reduceMotion: false,
      )) {
    _restored = _restore();
  }

  static const _key = 'appearance';
  final _preferences = SharedPreferences.getInstance();
  late final Future<void> _restored;
  Future<void> _pendingSave = Future.value();
  bool _ready = false;
  bool _disposed = false;

  Future<void> _restore() async {
    try {
      final prefs = await _preferences;
      if (_disposed) return;
      final saved = prefs.getString(_key)?.split(':');
      final seconds = prefs.getInt('carouselSeconds');
      value = (
        palette: ColorPalette.values.asNameMap()[saved?.first] ?? value.palette,
        iconPalette: ColorPalette.values
            .asNameMap()[prefs.getString('iconPalette')],
        mode: ThemeMode.values.asNameMap()[saved?.last] ?? value.mode,
        autoRotate: prefs.getBool('autoRotate') ?? value.autoRotate,
        interval: carouselIntervals.firstWhere(
          (d) => d.inSeconds == seconds,
          orElse: () => value.interval,
        ),
        reduceMotion: prefs.getBool('reduceMotion') ?? value.reduceMotion,
      );
    } on Exception catch (error) {
      debugPrint('Préférences d’apparence indisponibles : $error');
    } finally {
      _ready = true;
    }
  }

  Future<bool> select({
    ColorPalette? palette,
    ColorPalette? iconPalette,
    bool followTheme = false,
    ThemeMode? mode,
    bool? autoRotate,
    Duration? interval,
    bool? reduceMotion,
  }) async {
    if (!_ready) await _restored;
    if (_disposed) return false;
    final next = (
      palette: palette ?? value.palette,
      iconPalette: followTheme ? null : iconPalette ?? value.iconPalette,
      mode: mode ?? value.mode,
      autoRotate: autoRotate ?? value.autoRotate,
      interval: interval ?? value.interval,
      reduceMotion: reduceMotion ?? value.reduceMotion,
    );
    value = next;
    // Les écritures suivent l'ordre des clics, même si on change vite d'avis.
    final save = _pendingSave.then((_) async {
      try {
        final prefs = await _preferences;
        final results = await Future.wait([
          if (followTheme)
            prefs.remove('iconPalette')
          else if (iconPalette != null)
            prefs.setString('iconPalette', iconPalette.name),
          if (palette != null || mode != null)
            prefs.setString(_key, '${next.palette.name}:${next.mode.name}'),
          if (autoRotate != null) prefs.setBool('autoRotate', autoRotate),
          if (interval != null)
            prefs.setInt('carouselSeconds', interval.inSeconds),
          if (reduceMotion != null) prefs.setBool('reduceMotion', reduceMotion),
        ]);
        return results.every((saved) => saved);
      } on Exception catch (error) {
        debugPrint('Apparence non enregistrée : $error');
        return false;
      }
    });
    _pendingSave = save.then<void>((_) {});
    return save;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
