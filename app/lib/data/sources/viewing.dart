part of 'local_catalog.dart';

/// Les positions temporelles des reprises et le décompte de la saison ne
/// partagent pas de dénominateur. Un épisode sauté ne complète pas la série.
class Viewing {
  final _seen = <String>{};
  int _legacy = 0;
  final _available = <int>{};
  bool _lastSeenConfirmed = false;
  bool _started = false;
  bool _completed = false;
  bool _hasRows = false;
  double? _time;
  int? _seriesCount;
  int? _seriesTotal;

  int get count => _hasRows ? _seen.length : _legacy;
  int get next {
    if (!_hasRows) return _legacy + 1;
    var n = 1;
    while (_numbers.contains(n)) {
      n++;
    }
    return n;
  }

  final _numbers = <int>{};

  double? fraction(AnimeCard card) {
    if (card.isMovie) return _time;
    final total = _seriesCount == null ? card.episodeCount : _seriesTotal;
    final watched = _seriesCount ?? count;
    if (total == null || total <= 0 || watched == 0) return null;
    return (watched / total).clamp(0, 1);
  }

  String? label(AnimeCard card) {
    final watched = _seriesCount ?? count;
    if (card.isMovie || watched == 0) return null;
    final ratio = fraction(card);
    if (ratio == null) return '$watched ép. vu${watched > 1 ? 's' : ''}';
    final percent = (ratio * 100)
        .toStringAsFixed(1)
        .replaceFirst(RegExp(r'\.0$'), '')
        .replaceFirst('.', ',');
    return '$watched/${_seriesTotal ?? card.episodeCount} ép. · $percent %';
  }

  bool hide(AnimeCard card) {
    if (_started) return false;
    final completed = _completed && !_hasRows;
    if (card.isMovie) return completed || count > 0;
    final total = card.episodeCount ?? 0;
    final ongoing = card.status == 'releasing' || card.status == 'hiatus';
    if (!ongoing && completed) return true;
    if (count == 0) return completed && _available.isEmpty;
    if (!card.id.startsWith('anilist:')) {
      return completed || total > 0 && count >= total;
    }
    final firstMissing = next;
    if (_available.contains(firstMissing) || count >= firstMissing) {
      return false;
    }
    if (total > 0 && count >= total) return true;
    // Une preuve globale ou la seule diffusion ne fixe pas le dernier numéro
    // disponible. L'épisode effectivement terminé est lui-même un repère.
    return ongoing &&
        (_lastSeenConfirmed || _available.contains(count) || completed);
  }
}

List<HomeSection> _personalize(
  List<HomeSection> sections,
  Map<String, Viewing> progress,
) {
  final result = <HomeSection>[];
  for (final section in sections) {
    final items = seriesCards(
      section.items.where((c) {
        final history = progress[c.id];
        if (history == null) return true;
        // Une nouvelle preuve peut précéder le remplacement des sections.
        // Ne pas faire ressurgir le numéro déjà vu entre ces deux écritures.
        if (section.key == 'latest_episodes' &&
            history._numbers.contains(section.episodeNumbers[c.id])) {
          return false;
        }
        return !history.hide(c);
      }),
    );
    if (items.isEmpty) continue;
    result.add(
      HomeSection(
        key: section.key,
        title: section.title,
        items: items,
        episodeNumbers: {
          for (final card in items)
            if (section.episodeNumbers[card.id] case final n?) card.id: n,
        },
        airedAt: {
          for (final card in items)
            if (section.airedAt[card.id] case final at?) card.id: at,
        },
      ),
    );
  }
  return result;
}

extension ViewingHistory on LocalCatalog {
  Stream<Map<String, Viewing>> watchViewing() {
    final db = store.db;
    return _withExpiry(
      db
          .customSelect(
            'SELECT 1',
            readsFrom: {
              db.episodeProgressTable,
              db.animeStates,
              db.sourcePlugins,
              db.vostfrProofs,
              db.cachedEpisodes,
            },
          )
          .watch(),
    ).asyncMap((_) => viewing());
  }

  Future<Map<String, Viewing>> viewing() async {
    final db = store.db;
    final result = <String, Viewing>{};
    final states = await (db.select(
      db.animeStates,
    )..where((s) => s.isDeleted.equals(false))).get();
    for (final s in states) {
      result[s.animeId] = Viewing()
        .._completed = s.status == 'completed'
        .._legacy = s.episodesWatched;
    }
    final rows = await db.customSelect(
      '''SELECT p.anime_id, p.episode_id, p.is_completed, p.is_deleted,
      p.progress_seconds, COALESCE(p.duration_seconds,e.duration_seconds,0) AS length
      FROM episode_progress_table p LEFT JOIN cached_episodes e ON e.id=p.episode_id''',
    ).get();
    for (final row in rows) {
      final id = row.read<String>('anime_id');
      final ep = row.read<String>('episode_id');
      final v = result.putIfAbsent(id, Viewing.new);
      v._hasRows = true;
      if (row.read<bool>('is_deleted')) continue;
      final seconds = row.read<int>('progress_seconds');
      final length = row.read<int>('length');
      final fraction = length > 0 ? (seconds / length).clamp(0.0, 1.0) : null;
      if (row.read<bool>('is_completed')) {
        v._seen.add(ep);
        final n = _number(id, ep);
        if (n != null) v._numbers.add(n);
      } else if (seconds > 0) {
        v._started = true;
        v._time = fraction;
      }
    }
    if (result.isNotEmpty) {
      for (final proof in await _proofs()) {
        final v = result[proof.animeId];
        if (v == null) continue;
        final n = _number(proof.animeId, proof.episodeId) ?? 0;
        if (n > 0) v._available.add(n);
      }
      // Une ancienne confirmation de l'épisode vu peut maintenir la série
      // masquée, jamais valider un nouvel épisode ni rendre une œuvre visible.
      final history = await db.customSelect(
        '''SELECT DISTINCT p.anime_id, p.episode_id
        FROM episode_progress_table p JOIN vostfr_proofs v
        ON v.anime_id=p.anime_id AND v.episode_id=p.episode_id
        WHERE NOT p.is_deleted AND v.checked_at <= unixepoch()''',
      ).get();
      for (final row in history) {
        final id = row.read<String>('anime_id');
        final v = result[id];
        if (v != null &&
            row.read<String>('episode_id') == _episodeKey(id, v.count)) {
          v._lastSeenConfirmed = true;
        }
      }
    }
    // Cumuler seulement pour l'affichage. Les trous, la disponibilité et
    // la position du prochain épisode se calculent toujours sur la saison.
    final groups = {
      for (final id in result.keys)
        if (seriesPart(id) case final part?) part.ids,
    };
    if (groups.isNotEmpty) {
      final ids = groups.expand((ids) => ids).toSet();
      final totals = {
        for (final row in await (db.select(
          db.cachedAnimes,
        )..where((a) => a.id.isIn(ids))).get())
          if (row.status != 'not_yet_released') row.id: row.numberOfEpisodes,
      };
      for (final group in groups) {
        final members = group
            .where(
              (id) => totals.containsKey(id) || (result[id]?.count ?? 0) > 0,
            )
            .toList();
        if (members.length < 2) continue;
        final watched = members.fold(
          0,
          (n, id) => n + (result[id]?.count ?? 0),
        );
        if (watched == 0) continue;
        final complete = members.every((id) => (totals[id] ?? 0) > 0);
        final total = complete
            ? members.fold(0, (n, id) => n + totals[id]!)
            : null;
        for (final id in members) {
          result.putIfAbsent(id, Viewing.new)
            .._seriesCount = watched
            .._seriesTotal = total;
        }
      }
    }
    return result;
  }

  int? _number(String id, String ep) {
    final prefix = '$id:s1:e';
    return ep.startsWith(prefix)
        ? int.tryParse(ep.substring(prefix.length))
        : null;
  }
}
