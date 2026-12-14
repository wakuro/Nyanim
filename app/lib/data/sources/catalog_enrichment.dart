part of 'local_catalog.dart';

/// Les pages publiques n'ont pas accès aux sessions des fournisseurs. Ne
/// jamais y envoyer un titre, une clé privée ou une adresse d'instance.
extension CatalogEnrichment on LocalCatalog {
  Future<void> enrichCard(String id) async {
    final db = store.db;
    final row = await (db.select(
      db.cachedAnimes,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
    if (row == null ||
        (row.artworkAt != null &&
            DateTime.now().difference(row.artworkAt!) <
                const Duration(days: 3))) {
      return;
    }
    final info = await metadata.artwork(
      id,
      movie:
          row.mediaType == 'movie' ||
          (row.mediaType == null && isMovieKind(row.kind)),
    );
    if (info == null) return;
    await db.transaction(() async {
      final current = await (db.select(
        db.cachedAnimes,
      )..where((t) => t.id.equals(id))).getSingleOrNull();
      final edit = (await getAnimeOverride(id)).valueOrNull;
      if (current == null || edit == null) return;
      final replace =
          edit.bannerImageUrl == null &&
          info.banner != null &&
          (info.uhd || current.uhdBannerUrl == null) &&
          info.pixels >= (current.bannerPixels ?? 0);
      await (db.update(db.cachedAnimes)..where((t) => t.id.equals(id))).write(
        CachedAnimesCompanion(
          titleFr: Value.absentIfNull(edit.title ?? info.title),
          synopsisFr: Value.absentIfNull(edit.synopsis ?? info.synopsis),
          logoImageUrl: Value.absentIfNull(
            edit.logoImageUrl ?? current.logoImageUrl ?? info.logo,
          ),
          bannerImageUrl: replace ? Value(info.banner) : const Value.absent(),
          bannerPixels: replace ? Value(info.pixels) : const Value.absent(),
          uhdBannerUrl: replace
              ? Value(info.uhd ? info.banner : null)
              : const Value.absent(),
          artworkAt: info.verified
              ? Value(DateTime.now().toUtc())
              : const Value.absent(),
        ),
      );
    });
  }

  /// La grille peut afficher les captures ani.zip sans attendre le texte de
  /// TMDB. Une page par saison réelle, jamais une requête par épisode.
  Stream<Anime> enrichEpisodes(
    String id, {
    int? visibleSeason,
    int? visibleEpisode,
  }) async* {
    final clips = <int, EpisodeClip>{};
    if (id.startsWith('anilist:')) {
      clips.addAll(await metadata.clips(id, resolveSeason: false));
    } else if (id.startsWith('tmdb:tv:')) {
      final tmdb = int.tryParse(id.split(':').last);
      if (tmdb == null) return;
      final anime = await cache.getAnime(id);
      if (anime == null) return;
      final selected = visibleSeason ?? anime.episodes.first.seasonNumber;
      for (final e in anime.episodes) {
        if (e.seasonNumber != selected || selected <= 0) continue;
        clips[e.episodeNumber] = (
          title: null,
          image: null,
          reference: (
            tmdb: tmdb,
            type: 'tv',
            season: e.seasonNumber,
            episode: e.episodeNumber,
          ),
        );
      }
    }
    if (clips.isEmpty) return;
    final portable = id.startsWith('tmdb:');
    String key(int n, EpisodeReference? ref) =>
        portable ? '$id:s${ref!.season}:e${ref.episode}' : '$id:s1:e$n';
    if (!portable && visibleEpisode == null) {
      await _writeClips(id, {
        for (final e in clips.entries)
          if (e.value.image != null || e.value.title != null)
            key(e.key, e.value.reference): (
              title: e.value.title,
              image: e.value.image,
              synopsis: null,
            ),
      });
      if (await cache.getAnime(id) case final anime?) yield anime;
    }
    if (!cache.french) return;
    if (!portable && clips.values.every((clip) => clip.reference == null)) {
      clips.addAll(await metadata.clips(id));
    }
    final first = clips.values.map((c) => c.reference).nonNulls.firstOrNull;
    final target = visibleEpisode == null
        ? first
        : clips[visibleEpisode]?.reference;
    if (target == null) return;
    final texts = await metadata.season(target.tmdb, target.season);
    final updates = <String, EpisodeText>{};
    for (final e in clips.entries) {
      final ref = e.value.reference;
      if (ref == null ||
          ref.season != target.season ||
          ref.tmdb != target.tmdb) {
        continue;
      }
      final text = texts[ref.episode];
      if (text != null) updates[key(e.key, ref)] = text;
    }
    if (updates.isEmpty) return;
    await _writeClips(id, updates);
    if (await cache.getAnime(id) case final anime?) yield anime;
  }

  Future<void> _writeClips(String id, Map<String, EpisodeText> updates) async {
    final db = store.db;
    await db.transaction(() async {
      final rows = await (db.select(
        db.cachedEpisodes,
      )..where((t) => t.animeId.equals(id))).get();
      final patches = <String, CachedEpisodesCompanion>{};
      for (final row in rows) {
        final item = updates[row.id];
        if (item == null) continue;
        final title = row.titleFr ?? item.title;
        final still = row.stillImageUrl ?? item.image;
        final summary = row.overviewFr ?? item.synopsis;
        if (title == row.titleFr &&
            still == row.stillImageUrl &&
            summary == row.overviewFr) {
          continue;
        }
        patches[row.id] = CachedEpisodesCompanion(
          titleFr: Value(title),
          stillImageUrl: Value(still),
          overviewFr: Value(summary),
        );
      }
      await db.batch((b) {
        for (final entry in patches.entries) {
          b.update(
            db.cachedEpisodes,
            entry.value,
            where: (t) => t.id.equals(entry.key),
          );
        }
      });
    });
  }

  Future<EpisodeSources> _nyaaSources(
    Anime anime,
    Episode episode,
    Preferences prefs,
  ) async {
    final numbers = anime.id.startsWith('anilist:') && !isMovieKind(anime.kind)
        ? await _optional(
            () => metadata
                .numbering(episode.id)
                .timeout(const Duration(seconds: 2)),
          )
        : null;
    return nyaa.sources(anime, episode, prefs, numbering: numbers);
  }

  Future<void> warmEpisode(Anime anime, Episode episode) async {
    if (!LocalTorrentEngine.supported) return;
    final plugins = await store.all();
    if (!plugins.any((p) => p.active && p.isNyaa)) return;
    final prefs =
        (await settings.getPreferences()).valueOrNull ?? const Preferences();
    if (!prefs.dataSaver) {
      await _optional(() => _nyaaSources(anime, episode, prefs));
    }
  }
}
