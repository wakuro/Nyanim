part of 'local_catalog.dart';

String _originalTmdb(String url) => url.replaceFirst(
  RegExp(r'^https://image\.tmdb\.org/t/p/w\d+/'),
  'https://image.tmdb.org/t/p/original/',
);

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
    final info =
        await metadata.artwork(
          id,
          movie:
              row.mediaType == 'movie' ||
              (row.mediaType == null && isMovieKind(row.kind)),
        ) ??
        const PublicArtwork();
    await db.transaction(() async {
      final current = await (db.select(
        db.cachedAnimes,
      )..where((t) => t.id.equals(id))).getSingleOrNull();
      final edit = (await getAnimeOverride(id)).valueOrNull;
      if (current == null ||
          edit == null ||
          current.mediaType != row.mediaType ||
          current.kind != row.kind) {
        return;
      }
      final poster =
          edit.coverImageUrl ??
          (info.posterHD || current.coverImageUrl == null ? info.poster : null);
      final replace =
          info.banner != null &&
          (current.bannerImageUrl == null || info.pixels >= 1280 * 720) &&
          (info.uhd || current.uhdBannerUrl == null) &&
          info.pixels >= (current.bannerPixels ?? 0);
      final manualBanner = edit.bannerImageUrl;
      final banner = manualBanner ?? (replace ? info.banner : null);
      var logo = edit.logoImageUrl ?? info.logo;
      if (edit.logoImageUrl == null && logo != null) {
        final images = [
          poster,
          banner,
          current.coverImageUrl,
          current.bannerImageUrl,
        ];
        if (images.nonNulls.map(_originalTmdb).contains(logo) ||
            await cache.isEpisodeImage(id, logo)) {
          logo = null;
        }
      }
      if (!info.verified &&
          logo == null &&
          poster == null &&
          banner == null &&
          info.title == null &&
          info.synopsis == null &&
          edit.title == null &&
          edit.synopsis == null) {
        return;
      }
      await (db.update(db.cachedAnimes)..where((t) => t.id.equals(id))).write(
        CachedAnimesCompanion(
          titleFr: Value.absentIfNull(edit.title ?? info.title),
          synopsisFr: Value.absentIfNull(edit.synopsis ?? info.synopsis),
          coverImageUrl: Value.absentIfNull(poster),
          logoImageUrl:
              info.verified || logo != null || current.artworkAt == null
              ? Value(logo)
              : const Value.absent(),
          bannerImageUrl: Value.absentIfNull(banner),
          bannerPixels: banner != null
              ? Value(manualBanner == null ? info.pixels : null)
              : const Value.absent(),
          uhdBannerUrl: banner != null
              ? Value(manualBanner == null && info.uhd ? info.banner : null)
              : const Value.absent(),
          artworkAt: info.verified
              ? Value(DateTime.now().toUtc())
              // Date déjà expirée : choix sûr à afficher, enrichissement à retenter.
              : current.artworkAt == null &&
                    (logo != null || poster != null || manualBanner != null)
              ? Value(DateTime.fromMillisecondsSinceEpoch(0, isUtc: true))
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
    var indexed = false;
    if (id.startsWith('anilist:')) {
      clips.addAll(await metadata.clips(id, resolveSeason: false));
      if (clips.isEmpty) {
        clips.addAll(await metadata.clips(id, displayFallback: true));
        indexed = true;
      }
    } else if (id.startsWith('tmdb:tv:')) {
      final tmdb = int.tryParse(id.split(':').last);
      if (tmdb == null) return;
      final anime = await cache.getAnime(id);
      if (anime == null || anime.episodes.isEmpty) return;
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
    if (!portable && !indexed) {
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
    if (!portable &&
        !indexed &&
        clips.values.every((clip) => clip.reference == null)) {
      clips.addAll(await metadata.clips(id));
    }
    final first = clips.values.map((c) => c.reference).nonNulls.firstOrNull;
    // Un épisode peut avoir un titre français mais aucune coordonnée TVDB.
    // Chercher uniquement sur la page attestée par un épisode adjacent.
    EpisodeReference? neighbour(int n) {
      final before = clips[n - 1]?.reference;
      final after = clips[n + 1]?.reference;
      if (before != null &&
          after != null &&
          (before.tmdb != after.tmdb ||
              before.season != after.season ||
              before.episode + 2 != after.episode)) {
        return null;
      }
      final anchor = before ?? after;
      if (anchor == null) return null;
      return (
        tmdb: anchor.tmdb,
        type: anchor.type,
        season: anchor.season,
        episode: anchor.episode + (before != null ? 1 : -1),
      );
    }

    final target = visibleEpisode == null
        ? first
        : clips[visibleEpisode]?.reference ?? neighbour(visibleEpisode);
    if (target == null) return;
    final texts = await metadata.season(target.tmdb, target.season);
    final updates = <String, EpisodeText>{};
    for (final e in clips.entries) {
      var ref = e.value.reference;
      if (ref == null && e.value.title != null) {
        final guess = neighbour(e.key);
        final title = e.value.title!.trim().toLowerCase();
        if (guess == null ||
            title.length < 4 ||
            texts[guess.episode]?.title?.trim().toLowerCase() != title ||
            texts.values
                    .where((v) => v.title?.trim().toLowerCase() == title)
                    .length !=
                1) {
          continue;
        }
        ref = guess;
      }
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
        var title = row.titleFr ?? item.title;
        // Une ancienne valeur de repli anglaise peut déjà occuper titleFr.
        if (item.title != null &&
            title != item.title &&
            (title == row.title ||
                frenchEpisodeSummary(item.title) != null &&
                    frenchEpisodeSummary(title) == null)) {
          final edit = (await getEpisodeOverride(row.id)).valueOrNull;
          if (edit != null) title = edit.title ?? item.title;
        }
        final previous = row.stillImageUrl;
        var still = previous ?? item.image;
        // Ne promouvoir qu'une miniature du même fichier, jamais une autre
        // scène ou une image choisie explicitement dans le sélecteur.
        if (previous != null &&
            item.image != null &&
            previous != item.image &&
            _originalTmdb(previous) == item.image) {
          final edit = (await getEpisodeOverride(row.id)).valueOrNull;
          if (edit != null) still = edit.stillImageUrl ?? item.image;
        }
        var summary = row.overviewFr;
        if (item.synopsis != null && frenchEpisodeSummary(summary) == null) {
          final edit = (await getEpisodeOverride(row.id)).valueOrNull;
          if (edit != null) summary = edit.synopsis ?? item.synopsis;
        }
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
}
