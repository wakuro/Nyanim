import 'package:flutter/widgets.dart';

import '../../../data/sources/plugins.dart';

/// Les widgets ne reçoivent une URL réseau que tant que sa source est active.
class ArtworkScope extends InheritedWidget {
  const ArtworkScope({super.key, required this.plugins, required super.child});
  final List<SourcePlugin> plugins;

  static String? url(BuildContext context, String? value) {
    final scope = context.dependOnInheritedWidgetOfExactType<ArtworkScope>();
    return resolveArtwork(value, scope?.plugins ?? const []);
  }

  @override
  bool updateShouldNotify(ArtworkScope oldWidget) =>
      oldWidget.plugins != plugins;
}
