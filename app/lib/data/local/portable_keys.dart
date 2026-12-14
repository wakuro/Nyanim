part of 'database.dart';

/// Même numérotation que la migration serveur 0016. Les correspondances ne
/// servent que pendant la transaction, y compris pour un lot déjà en vol.
extension on AppDatabase {
  Future<void> _migratePortableKeys() async {
    final uuid = RegExp(
      r'^[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$',
    );
    final works = <String, String>{};
    final episodes = <String, String>{};
    final keys = <String, Set<String>>{};
    String work(String id) =>
        works[id] ?? (uuid.hasMatch(id) ? 'legacy:$id' : id);
    final cards = await customSelect(
      'SELECT id,tmdb_id,media_type,kind FROM cached_animes',
    ).get();
    for (final card in cards) {
      final id = card.read<String>('id');
      if (!uuid.hasMatch(id)) continue;
      final tmdb = card.readNullable<int>('tmdb_id');
      final type =
          card.readNullable<String>('media_type') ??
          (card.read<String>('kind') == 'movie' ? 'movie' : 'tv');
      if (tmdb != null && tmdb > 0 && (type == 'tv' || type == 'movie')) {
        (keys['tmdb:$type:$tmdb'] ??= {}).add(id);
      }
    }
    for (final entry in keys.entries) {
      if (entry.value.length == 1) works[entry.value.single] = entry.key;
    }
    final rows = await customSelect(
      'SELECT id,anime_id,season_number,episode_number FROM cached_episodes',
    ).get();
    keys.clear();
    for (final e in rows) {
      final id = e.read<String>('id');
      final parent = e.read<String>('anime_id');
      final season = e.read<int>('season_number');
      final number = e.read<int>('episode_number');
      if (!uuid.hasMatch(id) ||
          !uuid.hasMatch(parent) ||
          season < 0 ||
          number < 0) {
        continue;
      }
      (keys['${work(parent)}:s$season:e$number'] ??= {}).add(id);
    }
    for (final entry in keys.entries) {
      if (entry.value.length == 1) episodes[entry.value.single] = entry.key;
    }
    final ids = await customSelect(
      '''SELECT id FROM cached_animes UNION SELECT anime_id FROM anime_states
      UNION SELECT anime_id FROM episode_progress_table UNION SELECT anime_id FROM cached_episodes
      UNION SELECT anime_id FROM cached_seasons''',
    ).get();
    for (final row in ids) {
      final id = row.read<String>('id');
      if (uuid.hasMatch(id)) works[id] = work(id);
    }
    await customStatement(
      'CREATE TEMP TABLE portable_keys (old TEXT PRIMARY KEY, portable TEXT NOT NULL)',
    );
    Future<void> remap(
      Map<String, String> mapping,
      Map<String, String> columns,
    ) async {
      if (mapping.isEmpty) return;
      await batch((b) {
        for (final e in mapping.entries) {
          b.customStatement('INSERT INTO portable_keys VALUES (?,?)', [
            e.key,
            e.value,
          ]);
        }
      });
      for (final entry in columns.entries) {
        final column = entry.value;
        await customStatement(
          'UPDATE ${entry.key} SET $column=(SELECT portable FROM portable_keys WHERE old=$column) WHERE $column IN (SELECT old FROM portable_keys)',
        );
      }
      await customStatement('DELETE FROM portable_keys');
    }

    await remap(works, {
      'cached_animes': 'id',
      'anime_states': 'anime_id',
      'episode_progress_table': 'anime_id',
      'cached_episodes': 'anime_id',
      'cached_seasons': 'anime_id',
    });
    await remap(episodes, {
      'cached_episodes': 'id',
      'episode_progress_table': 'episode_id',
    });
    await customStatement('DROP TABLE portable_keys');
    for (final section in await select(cachedHomeSections).get()) {
      final ids = section.animeIdsCsv.split('\u001f').map(work).join('\u001f');
      await customStatement(
        'UPDATE cached_home_sections SET anime_ids_csv=? WHERE key=?',
        [ids, section.key],
      );
    }
    for (final row in await select(syncOutbox).get()) {
      final payload = jsonDecode(row.payloadJson) as Map<String, dynamic>;
      if (payload['anime_id'] case final String id) {
        payload['anime_id'] = work(id);
      }
      if (payload['episode_id'] case final String id) {
        payload['episode_id'] = episodes[id] ?? id;
      }
      final key = switch (row.entityType) {
        OutboxEntityType.animeState => work(row.entityKey),
        OutboxEntityType.episodeProgress =>
          episodes[row.entityKey] ?? row.entityKey,
        _ => row.entityKey,
      };
      await customStatement(
        'UPDATE sync_outbox SET entity_key=?, payload_json=? WHERE id=?',
        [key, jsonEncode(payload), row.id],
      );
    }
  }
}
