import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_palette.dart';
import 'appearance_controller.dart';

typedef IconStyle = (ColorPalette, Brightness);

// Une teinte épinglée garde le même rendu, même au changement de mode système.
IconStyle iconStyle(Appearance appearance, Brightness brightness) => (
  appearance.iconPalette ?? appearance.palette,
  appearance.iconPalette == null ? brightness : Brightness.dark,
);

const _asset = 'assets/branding/nyanim-icon.png';

// L'icône d'origine est bicolore. Son canal rouge va de 100 (fond) à
// 229 (chat) ; interpoler entre les deux conserve le lissage et l'alpha.
ColorFilter _filter(IconStyle style) {
  final (color, mode) = style;
  final p = AppPalette.fromSeed(color.seed, mode);
  final bg = (p.isDark ? p.brand : p.accentSoft).toARGB32();
  final fg = (p.isDark ? p.accentSoft : p.brandDeep).toARGB32();
  final matrix = <double>[];
  for (final shift in [16, 8, 0]) {
    final start = (bg >> shift) & 255;
    final slope = (((fg >> shift) & 255) - start) / 129;
    matrix.addAll([slope, 0, 0, 0, start - 100 * slope]);
  }
  return ColorFilter.matrix([...matrix, 0, 0, 0, 1, 0]);
}

class IconArtwork extends StatelessWidget {
  const IconArtwork({super.key, required this.style, required this.size});
  final IconStyle style;
  final double size;

  @override
  Widget build(BuildContext context) => ColorFiltered(
    colorFilter: _filter(style),
    child: Image.asset(
      _asset,
      width: size,
      height: size,
      cacheWidth: 192,
      excludeFromSemantics: true,
    ),
  );
}

Future<Uint8List> renderIcon(IconStyle style, {required int size}) async {
  final bytes = await rootBundle.load(_asset);
  final codec = await ui.instantiateImageCodec(
    Uint8List.sublistView(bytes),
    targetWidth: size,
  );
  try {
    final source = (await codec.getNextFrame()).image;
    final recorder = ui.PictureRecorder();
    Canvas(recorder)
        .drawImage(source, Offset.zero, Paint()..colorFilter = _filter(style));
    final picture = recorder.endRecording();
    source.dispose();
    try {
      final output = await picture.toImage(size, size);
      try {
        final png = await output.toByteData(format: ui.ImageByteFormat.png);
        if (png == null) throw const FormatException('PNG indisponible');
        return Uint8List.sublistView(png);
      } finally {
        output.dispose();
      }
    } finally {
      picture.dispose();
    }
  } finally {
    codec.dispose();
  }
}

/// Une seule instance au-dessus du routeur, y compris avant connexion.
class DesktopIcon extends StatefulWidget {
  const DesktopIcon({super.key, required this.appearance, required this.child});
  final Appearance appearance;
  final Widget child;

  @override
  State<DesktopIcon> createState() => _DesktopIconState();
}

class _DesktopIconState extends State<DesktopIcon> {
  static const _window = MethodChannel('anima/window');
  IconStyle? _requested;
  Timer? _timer;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _update();
  }

  @override
  void didUpdateWidget(DesktopIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    _update();
  }

  void _update() {
    if (kIsWeb ||
        ![
          TargetPlatform.macOS,
          TargetPlatform.windows,
        ].contains(defaultTargetPlatform)) {
      return;
    }
    final style = iconStyle(widget.appearance, Theme.of(context).brightness);
    if (style == _requested) return;
    _requested = style;
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 120), () async {
      try {
        final png = await renderIcon(
          style,
          size: defaultTargetPlatform == TargetPlatform.windows ? 256 : 1024,
        );
        if (mounted && _requested == style) {
          await _window.invokeMethod<void>('setAppIcon', png);
        }
      } on Exception catch (error) {
        debugPrint('Icône système indisponible : $error');
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      IconTint(palette: widget.appearance.iconPalette, child: widget.child);
}

class IconTint extends InheritedWidget {
  const IconTint({super.key, required this.palette, required super.child});
  final ColorPalette? palette;

  @override
  bool updateShouldNotify(IconTint oldWidget) => palette != oldWidget.palette;
}
