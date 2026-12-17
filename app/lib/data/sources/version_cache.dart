part of 'local_catalog.dart';

const _versionLife = Duration(hours: 6);

// Les cartes AniList ont déjà les alias nécessaires à la recherche. Ne pas
// télécharger une fiche complète par carte du carrousel au démarrage.
Anime _forEpisode(AnimeCard card, int n) => Anime(
  id: card.id,
  canonicalTitle: card.canonicalTitle,
  titleRomaji: card.titleRomaji,
  titleEnglish: card.titleEnglish,
  titleNative: card.titleNative,
  titleFr: card.titleFr,
  kind: card.kind,
  mediaType: card.mediaType,
  status: card.status,
  seasonYear: card.seasonYear,
  numberOfSeasons: 1,
  numberOfEpisodes: card.episodeCount,
  episodes: [
    Episode(id: _episodeKey(card.id, n), seasonNumber: 1, episodeNumber: n),
  ],
);

SourceDto _encodeVersion(EpisodeSource s) => SourceDto(
  id: s.id,
  infoHash: s.infoHash,
  // Une instance privée lit par identifiant, pas via son éventuel lien signé.
  magnetUri: s.id.startsWith('nyaa:') ? s.magnetUri : '',
  resolution: s.resolution,
  videoCodec: s.videoCodec,
  audioCodec: s.audioCodec,
  languageKind: s.languageKind,
  audioLangs: s.audioLangs,
  subLangs: s.subLangs,
  sourcePlatform: s.sourcePlatform,
  sizeBytes: s.sizeBytes,
  seeders: s.seeders,
  leechers: s.leechers,
  flags: s.flags,
  releaseGroup: s.releaseGroup,
  swarmHealth: s.swarmHealth,
  supportsInlineLanguageSwitch: s.supportsInlineLanguageSwitch,
);

EpisodeSources? _decodeVersions(CachedVersion row) {
  final age = DateTime.now().toUtc().difference(row.checkedAt);
  if (age.isNegative || age >= _versionLife) return null;
  try {
    final versions = (jsonDecode(row.candidates) as List)
        .map(
          (s) => CatalogRepositoryImpl.sourceEntity(
            SourceDto.fromJson(s as Map<String, dynamic>),
          ),
        )
        .toList();
    if (versions.isEmpty) return null;
    // Les anciens lots ne précisent pas si les numéros sont absolus.
    if (versions.any(
      (s) =>
          s.id.startsWith('nyaa:') &&
          s.flags.contains('batch') &&
          !s.flags.contains('absolute_batch') &&
          s.seasonBatchStart == null,
    )) {
      return null;
    }
    return EpisodeSources(
      episodeId: row.target,
      seasonNumber: row.season,
      episodeNumber: row.number,
      absoluteNumber: row.absolute,
      ranked: versions,
    );
  } on FormatException {
    return null;
  } on TypeError {
    return null;
  }
}

extension VersionCache on LocalCatalog {
  Stream<bool> watchPlayableVostfr(String id, String episodeId) {
    final db = store.db;
    final query = db.select(db.vostfrProofs)
      ..where((p) => p.animeId.equals(id) & p.episodeId.equals(episodeId));
    return _withExpiry(query.watch()).asyncMap((rows) async {
      final active = (await store.all())
          .where((p) => p.active && (localPlayback || !p.isNyaa))
          .map(_sourceKey)
          .toSet();
      final now = DateTime.now().toUtc();
      return rows.any(
        (p) =>
            active.contains(p.source) &&
            !p.checkedAt.isAfter(now) &&
            now.difference(p.checkedAt) < _proofLife,
      );
    }).distinct();
  }

  // Une référence VF reste un repli, mais une publication VOSTFR exacte
  // impose de consulter à nouveau le fournisseur, même dans la même seconde.
  Future<bool> _needsVostfr(
    CachedVersion row,
    EpisodeSources saved, {
    bool confirm = false,
  }) async {
    if (saved.candidates.any(
      (s) => hasVostfr(s) && !s.flags.contains('unbounded_batch'),
    )) {
      return false;
    }
    if (confirm) return true;
    final db = store.db;
    if (db.isClosing) return false;
    final proof =
        await (db.select(db.vostfrProofs)..where(
              (p) =>
                  p.source.equals(row.source) &
                  p.animeId.equals(row.animeId) &
                  p.episodeId.equals(row.episodeId),
            ))
            .getSingleOrNull();
    return proof != null &&
        !proof.checkedAt.isBefore(row.checkedAt) &&
        !proof.checkedAt.isAfter(DateTime.now());
  }

  // Accessible même lorsqu'une tâche de la file attend un autre fournisseur.
  Future<Map<String, EpisodeSources>> _cachedBatches(
    String id,
    String episodeId,
    List<SourcePlugin> active,
  ) async {
    final db = store.db;
    final keys = active
        .where((p) => p.active && (localPlayback || !p.isNyaa))
        .map(_sourceKey)
        .toSet();
    final rows =
        await (db.select(db.cachedVersions)..where(
              (v) =>
                  v.animeId.equals(id) &
                  v.episodeId.equals(episodeId) &
                  v.source.isIn(keys),
            ))
            .get();
    final result = <String, EpisodeSources>{};
    for (final row in rows) {
      final saved = _decodeVersions(row);
      if (saved != null && !await _needsVostfr(row, saved)) {
        result[row.source] = saved;
      }
    }
    return result;
  }

  Future<int?> cachedSourceCount(String id, String episodeId) async {
    final batches = await _cachedBatches(id, episodeId, await store.all());
    if (batches.isEmpty) return null;
    return rankVersions(
      batches.values
          .expand((b) => b.candidates)
          .where((s) => !s.flags.contains('unbounded_batch')),
      const Preferences(),
    ).length;
  }

  Future<List<String>> filmVersions(String id, String episodeId) async {
    if (store.db.isClosing) return [];
    final batches = await _cachedBatches(id, episodeId, await store.all());
    final versions = <String, Set<String>>{};
    for (final s in rankVersions(
      batches.values.expand((b) => b.candidates),
      const Preferences(),
    )) {
      for (final lang in s.audioLangs) {
        final qualities = versions.putIfAbsent(
          versionLabel(lang),
          () => <String>{},
        );
        if (RegExp(r'^\d{3,4}p$').hasMatch(s.resolution)) {
          qualities.add(s.resolution);
        }
      }
    }
    return [
      for (final v in versions.entries) [v.key, ...v.value].join(' · '),
    ];
  }

  Future<EpisodeSources?> _versions(
    SourcePlugin plugin,
    String id,
    String ep,
    Future<EpisodeSources?> Function() load, {
    bool confirmVostfr = false,
  }) async {
    final key = (_sourceKey(plugin), id, ep);
    // Rejoindre la recherche avant la lecture SQLite : elle peut se terminer
    // sans résultat (donc sans écriture de cache) pendant cette lecture.
    final pending = _resolving[key];
    if (pending != null) return pending;
    final db = store.db;
    if (db.isClosing) return null;
    final row =
        await (db.select(db.cachedVersions)..where(
              (t) =>
                  t.source.equals(key.$1) &
                  t.animeId.equals(id) &
                  t.episodeId.equals(ep),
            ))
            .getSingleOrNull();
    final saved = row == null ? null : _decodeVersions(row);
    if (saved != null &&
        !await _needsVostfr(row!, saved, confirm: confirmVostfr)) {
      return saved;
    }
    if (db.isClosing) return null;
    return _resolving.putIfAbsent(key, () async {
      try {
        final batch = saved == null ? await load() : await _optional(load);
        if (db.isClosing) return null;
        if (batch != null) {
          await _optional(() => _rememberSources(plugin, id, ep, batch));
        }
        return batch == null || batch.candidates.isEmpty
            ? saved ?? batch
            : batch;
      } finally {
        _resolving.remove(key);
      }
    });
  }

  Future<void> _saveVersions(
    SourcePlugin plugin,
    String id,
    String ep,
    EpisodeSources batch,
  ) async {
    // Un lot sans plage ne donne pas un décompte fiable pour cette tuile.
    final versions = rankVersions(batch.candidates, const Preferences());
    if (!versions.any((s) => !s.flags.contains('unbounded_batch'))) return;
    final db = store.db;
    await db
        .into(db.cachedVersions)
        .insertOnConflictUpdate(
          CachedVersion(
            animeId: id,
            episodeId: ep,
            source: _sourceKey(plugin),
            target: batch.episodeId,
            season: batch.seasonNumber,
            number: batch.episodeNumber,
            absolute: batch.absoluteNumber,
            candidates: jsonEncode(versions.map(_encodeVersion).toList()),
            checkedAt: DateTime.now().toUtc(),
          ),
        );
  }

  Future<int?> warmEpisode(Anime anime, Episode episode) async {
    if (store.db.isClosing) return null;
    if (episode.airDate?.isAfter(DateTime.now()) == true) return null;
    final prefs =
        (await settings.getPreferences()).valueOrNull ?? const Preferences();
    if (prefs.dataSaver) return null;
    final result = await _resolve(anime, episode, prefs);
    if (store.db.isClosing) return null;
    final sources = result.valueOrNull;
    if (sources == null) {
      if (result.errorOrNull?.code == _mobile.code) return null;
      throw result.errorOrNull!;
    }
    return sources.candidates
        .where((v) => !v.flags.contains('unbounded_batch'))
        .length;
  }

  Future<int?> warmCard(AnimeCard card, int number) async {
    if (!card.id.startsWith('anilist:')) return null;
    final anime = _forEpisode(card, number);
    return warmEpisode(anime, anime.episodes.single);
  }
}
