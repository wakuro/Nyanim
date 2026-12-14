import 'package:dio/dio.dart';

import 'dto/catalog_dto.dart';

/// Compatibilité avant l'arrivée de `banner_uhd` dans l'API. Une correction
/// personnelle ne peut être remplacée ou certifiée via une autre variante.
Future<({String url, bool uhd})?> legacyBackdrop(Dio dio, String id) async {
  try {
    final response = await dio.get<Map<String, dynamic>>(
      '/api/anime/$id/images',
      options: Options(receiveTimeout: const Duration(seconds: 3)),
    );
    final set = AnimeImagesDto.fromJson(response.data!);
    if (set.animeId != id) return null;
    final personal = set.bannerImageUrl != set.defaultBannerImageUrl;
    final images = set.images
        .where(
          (i) =>
              i.kind == 'backdrop' &&
              (!personal || i.selected) &&
              i.fullUrl.isNotEmpty &&
              (i.height ?? 0) > 0 &&
              (i.width ?? 0) > i.height!,
        )
        .toList();
    bool uhd(AnimeImageDto i) => i.width! >= 3840 && i.height! >= 2160;
    images.sort((a, b) {
      if (uhd(a) != uhd(b)) return uhd(a) ? -1 : 1;
      final pixels = (b.width! * b.height!).compareTo(a.width! * a.height!);
      if (pixels != 0) return pixels;
      if ((a.lang == null) != (b.lang == null)) return a.lang == null ? -1 : 1;
      return (b.voteAverage ?? 0).compareTo(a.voteAverage ?? 0);
    });
    if (images.isEmpty) return null;
    final best = images.first;
    final url = personal ? set.bannerImageUrl : best.fullUrl;
    return url == null ? null : (url: url, uhd: uhd(best));
  } on DioException {
    return null;
  } on TypeError {
    return null;
  }
}
