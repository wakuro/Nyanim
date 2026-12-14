part of 'database.dart';

/// Avant la v14 le cache ne distinguait pas les galeries des films de
/// celles des séries homonymes. Les identifiants de suivi restent valides.
extension on AppDatabase {
  Future<void> _resetArtwork() async {
    const publicWork = "(anime_id LIKE 'anilist:%' OR anime_id LIKE 'tmdb:%')";
    for (final table in ['cached_versions', 'vostfr_proofs']) {
      await customStatement(
        "DELETE FROM $table WHERE source <> 'nyaa' AND $publicWork",
      );
    }
    await customStatement(
      "DELETE FROM source_aliases WHERE portable LIKE 'tmdb:%'",
    );
    await customStatement('''UPDATE cached_animes SET
      canonical_title = CASE WHEN canonical_title = title_fr THEN
        COALESCE(title_romaji, title_english, title_native, canonical_title) ELSE canonical_title END,
      title_fr = NULL, synopsis_fr = NULL, artwork_at = NULL,
      logo_image_url = NULL, uhd_banner_url = NULL, banner_pixels = NULL,
      cover_image_url = CASE WHEN cover_image_url LIKE 'https://%.anilist.co/%' THEN cover_image_url END,
      banner_image_url = CASE WHEN banner_image_url LIKE 'https://%.anilist.co/%' THEN banner_image_url END
      WHERE id LIKE 'anilist:%' OR id LIKE 'tmdb:%' ''');
    await customStatement('''UPDATE cached_episodes SET
      title = CASE WHEN title IS NOT title_fr THEN title END,
      title_fr = NULL, overview_fr = NULL, still_image_url = NULL,
      thumbnail_url = CASE WHEN thumbnail_url NOT LIKE 'https://%.tmdb.org/%'
        AND thumbnail_url NOT LIKE 'https://%.thetvdb.com/%' THEN thumbnail_url END
      WHERE $publicWork''');

    final profile = profileKey;
    if (profile == null) return;
    final prefs = await SharedPreferences.getInstance();
    final prefix = 'edits:${Uri.encodeComponent(profile)}:';
    // Seules les fiches corrigées nécessitent une écriture individuelle.
    for (final key in prefs.getKeys().where((k) => k.startsWith(prefix))) {
      final suffix = key.substring(prefix.length);
      final episode = suffix.startsWith('episode:');
      if (!episode && !suffix.startsWith('anime:')) continue;
      final id = suffix.substring(suffix.indexOf(':') + 1);
      if (episode) {
        final row = await customSelect(
          'SELECT id FROM cached_episodes WHERE id = ? AND $publicWork',
          variables: [Variable(id)],
        ).getSingleOrNull();
        if (row == null) continue;
      } else if (!id.startsWith('anilist:') && !id.startsWith('tmdb:')) {
        continue;
      }
      final raw = prefs.get(key);
      if (raw is! String) continue;
      final dynamic data;
      try {
        data = jsonDecode(raw);
      } on FormatException {
        continue;
      }
      if (data is! Map<String, dynamic>) continue;
      String? text(String field) =>
          data[field] is String ? data[field] as String : null;
      final title = text('title');
      final summary = text('synopsis');
      final original = data['_original'];
      if (original is Map<String, dynamic>) {
        // « Rétablir » ne doit pas faire réapparaître les images écartées.
        if (episode &&
            original['title'] == original['titleFr'] &&
            original.containsKey('title')) {
          original['title'] = null;
        }
        for (final field in [
          'titleFr',
          'synopsisFr',
          'overviewFr',
          'stillImageUrl',
          'logoImageUrl',
          'uhdBannerUrl',
          'bannerPixels',
        ]) {
          if (original.containsKey(field)) original[field] = null;
        }
        for (final field in [
          'bannerImageUrl',
          'coverImageUrl',
          'thumbnailUrl',
        ]) {
          final url = original[field];
          if (url is String &&
              Uri.tryParse(url)?.host.endsWith('.anilist.co') != true) {
            original[field] = null;
          }
        }
        if (jsonEncode(data) != raw &&
            !await prefs.setString(key, jsonEncode(data))) {
          throw StateError('Impossible de mettre à jour les visuels du profil');
        }
      }
      if (episode) {
        await customStatement(
          '''UPDATE cached_episodes SET title_fr=?, overview_fr=?, still_image_url=? WHERE id=?''',
          [title, summary, text('still_image_url'), id],
        );
      } else {
        final logo = text('logo_image_url');
        await customStatement(
          '''UPDATE cached_animes SET title_fr=?, synopsis_fr=?,
          cover_image_url=COALESCE(?,cover_image_url), banner_image_url=COALESCE(?,banner_image_url),
          logo_image_url=?, artwork_at=? WHERE id=?''',
          [
            title,
            summary,
            text('cover_image_url'),
            text('banner_image_url'),
            logo,
            logo == null ? null : 0,
            id,
          ],
        );
      }
    }
  }
}
