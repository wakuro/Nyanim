part of 'metadata.dart';

// Ne décoder que les logos explicitement associés à l’œuvre. La langue
// appartient au fichier, jamais à la page qui le présente.
Future<String?> _bestLogo(
  Dio dio,
  List<_Visual> images,
  Set<String> excluded,
  void Function() onFailure,
) async {
  int trust(_Visual i) => _logoLanguage(i.language) * 45 + (i.tmdb ? 6 : 0);
  final candidates =
      images
          .where((i) => i.kind == 'logo' && !excluded.contains(i.url))
          .toList()
        ..sort((a, b) {
          final preference = trust(b).compareTo(trust(a));
          return preference == 0 ? b.pixels.compareTo(a.pixels) : preference;
        });
  final seen = <String>{};
  String? best;
  var score = -1.0;
  for (final image in candidates.where((i) => seen.add(i.url)).take(6)) {
    // Un logo d’une langue moins prioritaire ne pourra plus gagner.
    if (trust(image) + 35 < score) break;
    final double? quality;
    try {
      quality = await _logoQuality(dio, image.url);
    } on DioException catch (error) {
      if (error.response?.statusCode != 404 && !CancelToken.isCancel(error)) {
        onFailure();
      }
      continue;
    }
    if (quality == null) continue;
    final value = quality + trust(image);
    if (value > score) {
      best = image.url;
      score = value;
    }
  }
  return best;
}

Future<double?> _logoQuality(Dio dio, String url) async {
  const maxBytes = 6 * 1024 * 1024;
  final cancel = CancelToken();
  final response = await dio.get<List<int>>(
    url,
    options: Options(
      responseType: ResponseType.bytes,
      followRedirects: false,
      receiveTimeout: const Duration(seconds: 5),
    ),
    cancelToken: cancel,
    onReceiveProgress: (read, total) {
      if (read > maxBytes || total > maxBytes) cancel.cancel();
    },
  );
  final bytes = response.data;
  if (bytes == null || bytes.isEmpty || bytes.length > maxBytes) return null;
  final buffer = await ui.ImmutableBuffer.fromUint8List(
    bytes is Uint8List ? bytes : Uint8List.fromList(bytes),
  );
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  ui.Image? image;
  try {
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    final w = descriptor.width, h = descriptor.height;
    if (w < 1 || h < 1 || w * h > 32000000) return null;
    // Garder les dimensions natives pour le score, échantillonner les pixels
    // sur une petite copie proportionnelle pour ne pas bloquer l'interface.
    final scale = math.min(1.0, 192 / math.max(w, h));
    codec = await descriptor.instantiateCodec(
      targetWidth: math.max(1, (w * scale).round()),
      targetHeight: math.max(1, (h * scale).round()),
    );
    image = (await codec.getNextFrame()).image;
    final pixels = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (pixels == null) return null;
    final rgba = pixels.buffer.asUint8List();
    var visible = 0, clear = 0, edges = 0;
    final stride = image.width * 4;
    bool contrast(int i, int j) {
      for (var c = 0; c < 4; c++) {
        if ((rgba[i + c] - rgba[j + c]).abs() > 12) return true;
      }
      return false;
    }

    for (var i = 0; i < rgba.length; i += 4) {
      if (rgba[i + 3] > 12) visible++;
      if (rgba[i + 3] < 240) clear++;
      if ((i % stride != 0 && contrast(i, i - 4)) ||
          (i >= stride && contrast(i, i - stride))) {
        edges++;
      }
    }
    if (visible == 0 || edges == 0) return null;
    final area = image.width * image.height;
    // Bonus seulement : ni l’opacité, ni une silhouette verticale, ni
    // une petite taille ne retirent un logo de la sélection.
    return (clear > area * .02 ? 12 : 0) +
        (w > h ? 3 : 0) +
        10 * math.min(1.0, math.sqrt(w * h) / 650) +
        10 * math.min(1.0, edges / area * 10);
  } on Exception {
    return null;
  } finally {
    image?.dispose();
    codec?.dispose();
    descriptor?.dispose();
    buffer.dispose();
  }
}
