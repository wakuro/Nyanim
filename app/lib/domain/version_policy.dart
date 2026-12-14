import 'entities/episode.dart';
import 'entities/user.dart';

const preferredGroup = 'Tsundere-Raws';

String versionLabel(String language) =>
    normalizeLang(language) == 'fr' ? 'VF' : 'VOSTFR';

String? normalizeLang(String? raw) {
  final v = raw?.trim().toLowerCase().split(RegExp('[-_]')).first;
  return switch (v) {
    null || '' || 'und' || 'undefined' => null,
    'fr' ||
    'fre' ||
    'fra' ||
    'french' ||
    'français' ||
    'francais' ||
    'vf' ||
    'vff' ||
    'vfq' => 'fr',
    'ja' || 'jp' || 'jpn' || 'japanese' || 'japonais' || 'vo' => 'ja',
    'en' || 'eng' || 'english' || 'anglais' => 'en',
    _ => v.length <= 3 ? v : null,
  };
}

/// Les listes explicites de pistes priment sur les étiquettes génériques.
/// Une ancienne API peut ne fournir que VF ou VOSTFR, jamais déduire les
/// langues d'une simple mention MULTI.
List<String> _playable(EpisodeSource s) {
  final kind = s.languageKind.toLowerCase();
  final audio = s.audioLangs.map(normalizeLang).nonNulls.toSet();
  final subs = s.subLangs.map(normalizeLang).nonNulls.toSet();
  final dub = audio.contains('fr') || (audio.isEmpty && kind == 'vf');
  final explicit = kind == 'vostfr' || kind == 'subfrench';
  final sub = subs.contains('fr') || (s.subLangs.isEmpty && explicit);
  // MULTI seul ne désigne pas laquelle des pistes est originale.
  final original = audio.contains('ja') || (explicit && s.audioLangs.isEmpty)
      ? 'ja'
      : explicit
      ? audio.where((a) => a != 'fr').firstOrNull
      : null;
  return [if (sub && original != null) original, if (dub) 'fr'];
}

/// Un MULTI sans piste originale identifiée ne suffit pas pour la découverte.
bool hasVostfr(EpisodeSource source) =>
    _playable(source).any((lang) => lang != 'fr');

String? audioFor(
  EpisodeSource source, {
  required bool preferDub,
  String? manual,
}) {
  final langs = source.audioLangs;
  if (manual != null && langs.contains(manual)) return manual;
  if (preferDub && langs.contains('fr')) return 'fr';
  return langs.where((lang) => lang != 'fr').firstOrNull ?? langs.firstOrNull;
}

List<EpisodeSource> rankVersions(
  Iterable<EpisodeSource> sources,
  Preferences preferences,
) {
  final preferDub =
      Preferences.preferredVersion(preferences.preferredLangs) == 'vf';
  final seen = <String>{};
  final ranked =
      <({EpisodeSource source, List<String> audio, List<int> rank})>[];
  int order(List<String> values, String value) {
    final index = values.indexOf(value);
    return index < 0 ? values.length : index;
  }

  for (final (index, s) in sources.indexed) {
    final audio = _playable(s);
    if (audio.isEmpty) continue;
    final multi =
        s.languageKind.toLowerCase() == 'multi' ||
        s.flags.contains('multilingual') ||
        audio.length > 1;
    final max = preferences.maxFileSizeMb;
    ranked.add((
      source: s,
      audio: audio,
      rank: [
        if (s.sourcePlatform == 'nyaa' &&
            !s.id.startsWith('api:') &&
            s.seeders == 0)
          1
        else
          0,
        if (s.releaseGroup?.toLowerCase() == preferredGroup.toLowerCase())
          0
        else if (multi)
          2
        else
          1,
        if (s.seeders < preferences.minSeeders) 1 else 0,
        if (max != null && max > 0 && s.sizeBytes > max * 1024 * 1024) 1 else 0,
        if (preferences.dataSaver) s.sizeBytes > 0 ? s.sizeBytes : 1 << 60,
        order(preferences.preferredResolutions, s.resolution),
        order(preferences.preferredCodecs, s.videoCodec),
        if (preferences.preferMultiAudio && audio.length > 1) 0 else 1,
        s.flags.contains('batch') ? 1 : 0,
        -s.seeders,
        index,
      ],
    ));
  }
  ranked.sort((a, b) {
    for (var i = 0; i < a.rank.length; i++) {
      final diff = a.rank[i].compareTo(b.rank[i]);
      if (diff != 0) return diff;
    }
    return 0;
  });
  // Séparer les langues après le tri pour conserver le rang d'un MULTI
  // dans les deux versions, y compris si sa première piste est invalidée.
  final result = <EpisodeSource>[];
  for (final preferred in [true, false]) {
    for (final (priority, entry) in ranked.indexed) {
      if (entry.audio.any((lang) => (lang == 'fr') == preferDub) != preferred) {
        continue;
      }
      final s = entry.source;
      if (!seen.add(s.infoHash.isEmpty ? s.id : s.infoHash.toLowerCase())) {
        continue;
      }
      final audio = entry.audio;
      final vo = audio.any((a) => a != 'fr');
      result.add(
        EpisodeSource(
          id: s.id,
          infoHash: s.infoHash,
          magnetUri: s.magnetUri,
          resolution: s.resolution,
          videoCodec: s.videoCodec,
          audioCodec: s.audioCodec,
          languageKind: audio.length > 1
              ? 'multi'
              : vo
              ? 'vostfr'
              : 'vf',
          sourcePlatform: s.sourcePlatform,
          sizeBytes: s.sizeBytes,
          seeders: s.seeders,
          leechers: s.leechers,
          audioLangs: audio,
          subLangs: vo ? const ['fr'] : const [],
          flags: s.flags,
          releaseGroup: s.releaseGroup,
          isDefault: result.isEmpty,
          priorityWithinVersion: priority,
          swarmHealth: s.swarmHealth,
          supportsInlineLanguageSwitch: audio.length > 1,
        ),
      );
    }
  }
  return result;
}

/// Ordre de lecture et du sélecteur, en tenant compte des pistes déjà vérifiées.
Iterable<(EpisodeSource, String?)> playbackVersions(
  Iterable<EpisodeSource> candidates, {
  required bool preferDub,
  Map<String, List<String>> verified = const {},
}) sync* {
  final ordered = candidates.indexed.toList()
    ..sort((a, b) {
      final diff = a.$2.priorityWithinVersion.compareTo(
        b.$2.priorityWithinVersion,
      );
      return diff != 0 ? diff : a.$1.compareTo(b.$1);
    });
  for (final dub in [preferDub, !preferDub]) {
    for (final (_, source) in ordered) {
      final tracks = verified[source.id] ?? source.audioLangs;
      if (tracks.isEmpty &&
          !verified.containsKey(source.id) &&
          dub == preferDub) {
        yield (source, null);
      } else {
        final lang = tracks.where((l) => (l == 'fr') == dub).firstOrNull;
        if (lang != null) yield (source, lang);
      }
    }
  }
}

EpisodeSources selectVersions({
  required String episodeId,
  required int season,
  required int episode,
  required int? absolute,
  required Iterable<EpisodeSource> sources,
  required Preferences preferences,
}) {
  final ranked = rankVersions(sources, preferences);
  final groups = <String, List<EpisodeSource>>{};
  for (final source in ranked) {
    (groups[source.resolution] ??= []).add(source);
  }
  final best = ranked.firstOrNull;
  final inline = best?.audioLangs ?? const <String>[];
  return EpisodeSources(
    episodeId: episodeId,
    seasonNumber: season,
    episodeNumber: episode,
    absoluteNumber: absolute,
    defaultSource: best,
    ranked: ranked,
    preferDub: Preferences.preferredVersion(preferences.preferredLangs) == 'vf',
    sourcesByResolution: groups,
    totalSources: ranked.length,
    inlineAudioTracks: inline,
    languagesRequiringSwitch: ranked
        .expand((s) => s.audioLangs)
        .toSet()
        .difference(inline.toSet())
        .toList(),
  );
}
