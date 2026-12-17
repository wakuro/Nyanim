import 'dart:convert';
import 'dart:ui' show PlatformDispatcher;

import 'package:drift/drift.dart';

import '../../../domain/entities/anime.dart';
import '../../../domain/series.dart';
import '../../../domain/entities/episode.dart';
import '../../../domain/entities/continue_watching.dart';
import '../../../domain/entities/simulcast_entry.dart';
import '../../../domain/repositories/catalog_repository.dart';
import '../catalog_edits.dart';
import '../database.dart';

part 'catalog_cache_dao.g.dart';

/// Accès au cache de catalogue.
///
/// Ce DAO ne participe **jamais** à la synchronisation : on peut vider ces
/// trois tables sans perdre une seule seconde de progression. Il ne sert
/// qu'à rendre l'interface instantanée et utilisable hors-ligne.
@DriftAccessor(
  tables: [
    CachedAnimes,
    CachedEpisodes,
    CachedSeasons,
    CachedHomeSections,
    EpisodeProgressTable,
  ],
)
class CatalogCacheDao extends DatabaseAccessor<AppDatabase>
    with _$CatalogCacheDaoMixin {
  CatalogCacheDao(super.db, {bool Function()? french})
    : _french = french ?? _systemFrench;
  final bool Function() _french;
  static bool _systemFrench() =>
      PlatformDispatcher.instance.locale.languageCode == 'fr';
  bool get french => _french();

  /// Séparateur d'unité (U+001F). Ni un UUID ni un nom de genre ne peut le
  /// contenir, ce qui évite d'avoir à échapper quoi que ce soit.
  static const String _sep = '\u001F';

  String? _summary(CachedAnime a) =>
      _french() ? a.synopsisFr ?? a.synopsis : a.synopsis;

  static bool _public(String id) =>
      id.startsWith('tmdb:') || id.startsWith('anilist:');

  // Après migration, les anciens logos automatiques ne sont pas encore
  // vérifiés. Seul l'enrichissement (ou un choix explicite) lève le doute.
  static String? _logo(CachedAnime row) =>
      _public(row.id) && row.artworkAt == null ? null : row.logoImageUrl;

  // ── Écriture ──────────────────────────────────────────────────────────

  /// Fusionne des vignettes sans écraser ce qu'une fiche complète a déjà
  /// enregistré. Seul l'accueil enrichi garantit la résolution du bandeau.
  Future<void> upsertCards(
    List<AnimeCard> cards, {
    bool fromSearch = false,
  }) => transaction(() async {
    if (cards.isEmpty) return;
    final now = DateTime.now().toUtc();

    // Les vignettes de recherche et du planning peuvent être partielles.
    final ids = cards.map((c) => c.id).toList();
    final edits = await catalogEdits(attachedDatabase.profileKey, ids.toSet());
    final existing = {
      for (final row in await (select(
        cachedAnimes,
      )..where((t) => t.id.isIn(ids))).get())
        row.id: row,
    };

    // Une carte de fournisseur reste partielle, même avec banner_uhd=false.
    // Une fiche complète peut déjà contenir les choix locaux de l'utilisateur.
    bool complete(String id) =>
        _public(id) && existing[id]?.episodeCount != null;
    bool enriched(String id) => _public(id) && existing[id]?.artworkAt != null;
    bool keepBanner(AnimeCard c) =>
        existing[c.id]?.bannerImageUrl != null &&
        (complete(c.id) ||
            enriched(c.id) ||
            (existing[c.id]?.bannerPixels != null &&
                (existing[c.id]?.uhdBannerUrl != null || c.bannerUhd != true)));
    await batch((b) {
      b.insertAllOnConflictUpdate(cachedAnimes, [
        for (final c in cards)
          CachedAnimesCompanion.insert(
            id: c.id,
            // /search renvoie un titre d'affichage, souvent français, qui
            // n'est pas forcément le titre canonique de la fiche.
            canonicalTitle: fromSearch || complete(c.id)
                ? existing[c.id]?.canonicalTitle ?? c.canonicalTitle
                : c.canonicalTitle,
            titleRomaji: Value.absentIfNull(c.titleRomaji),
            titleEnglish: Value.absentIfNull(c.titleEnglish),
            titleNative: Value.absentIfNull(c.titleNative),
            tmdbId: Value.absentIfNull(c.tmdbId),
            mediaType: Value.absentIfNull(c.mediaType),
            titleFr:
                existing[c.id]?.titleFr != null &&
                    (complete(c.id) || existing[c.id]?.artworkAt != null)
                ? const Value.absent()
                : Value.absentIfNull(c.titleFr),
            coverImageUrl:
                (complete(c.id) || enriched(c.id)) &&
                    existing[c.id]?.coverImageUrl != null
                ? const Value.absent()
                : Value.absentIfNull(c.coverImageUrl),
            bannerImageUrl: keepBanner(c)
                ? const Value.absent()
                : c.bannerUhd != null
                ? Value(c.bannerImageUrl)
                : existing[c.id]?.bannerImageUrl != null
                ? const Value.absent()
                : Value.absentIfNull(c.bannerImageUrl),
            bannerPixels: keepBanner(c) || c.bannerUhd == null
                ? const Value.absent()
                : const Value(null),
            uhdBannerUrl: keepBanner(c) || c.bannerUhd == null
                ? const Value.absent()
                : Value(c.bannerUhd! ? c.bannerImageUrl : null),
            durationMinutes: c.bannerUhd == null
                ? Value.absentIfNull(c.durationMinutes)
                : Value(c.durationMinutes),
            logoImageUrl:
                enriched(c.id) ||
                    (complete(c.id) && existing[c.id]?.logoImageUrl != null)
                ? const Value.absent()
                : c.bannerUhd == null
                ? Value.absentIfNull(c.logoImageUrl)
                : Value(c.logoImageUrl),
            colorHex: edits[c.id]?['color_hex'] != null
                ? const Value.absent()
                : Value(c.colorHex),
            kind: edits[c.id]?['kind'] != null
                ? const Value.absent()
                : Value(c.kind),
            status: edits[c.id]?['status'] != null
                ? const Value.absent()
                : Value(c.status),
            seasonYear: edits[c.id]?['season_year'] != null
                ? const Value.absent()
                : Value(c.seasonYear),
            averageScore: edits[c.id]?['average_score'] != null
                ? const Value.absent()
                : c.bannerUhd == null
                ? Value.absentIfNull(c.averageScore)
                : Value(c.averageScore),
            cachedAt: Value(now),
            synopsis: complete(c.id) && existing[c.id]?.synopsis != null
                ? const Value.absent()
                : c.bannerUhd == null
                ? Value.absentIfNull(c.synopsis)
                : Value(c.synopsis),
            genresCsv: edits[c.id]?['genres'] != null
                ? const Value.absent()
                : Value(
                    c.genres.isEmpty
                        ? (existing[c.id]?.genresCsv ?? '')
                        : c.genres.join(_sep),
                  ),
            // Le nombre local sert à vérifier l'intégrité de la fiche hors ligne.
            numberOfEpisodes: Value.absentIfNull(
              switch (edits[c.id]?['number_of_episodes']) {
                final int total => total,
                _ => c.episodeCount,
              },
            ),
          ),
      ]);
    });
  });

  /// Enregistre une fiche complète : l'œuvre et tous ses épisodes.
  Future<void> upsertAnime(Anime anime, {AnimeOverride? edit}) async {
    final now = DateTime.now().toUtc();
    final public = _public(anime.id);
    final old = public
        ? await (select(
            cachedAnimes,
          )..where((t) => t.id.equals(anime.id))).getSingleOrNull()
        : null;
    final keepBanner =
        edit?.bannerImageUrl == null &&
        (anime.bannerUhd != true ||
            old?.uhdBannerUrl != null && old?.bannerPixels != null) &&
        (old?.bannerPixels != null || old?.uhdBannerUrl != null);
    final previous = <String, CachedEpisode>{
      if (public && old?.episodeCount != null)
        for (final e in await (select(
          cachedEpisodes,
        )..where((t) => t.animeId.equals(anime.id))).get())
          e.id: e,
    };

    // Un lot atomique : une seule notification Drift, même pour une longue série.
    await batch((b) {
      b.insertAllOnConflictUpdate(cachedAnimes, [
        CachedAnimesCompanion.insert(
          id: anime.id,
          canonicalTitle: anime.canonicalTitle,
          titleRomaji: Value(anime.titleRomaji),
          titleEnglish: Value(anime.titleEnglish),
          titleNative: Value(anime.titleNative),
          titleFr: Value(
            edit?.title ??
                (old?.artworkAt != null ? old?.titleFr : null) ??
                anime.titleFr ??
                old?.titleFr,
          ),
          synopsis: Value(anime.synopsis),
          synopsisFr: Value.absentIfNull(edit?.synopsis),
          studiosCsv: Value(anime.studios.join(_sep)),
          genresCsv: Value(anime.genres.join(_sep)),
          coverImageUrl: Value(
            edit?.coverImageUrl ??
                (old?.artworkAt != null ? old?.coverImageUrl : null) ??
                anime.coverImageUrl ??
                old?.coverImageUrl,
          ),
          bannerImageUrl: keepBanner
              ? const Value.absent()
              : Value(anime.bannerImageUrl),
          bannerPixels: keepBanner ? const Value.absent() : const Value(null),
          uhdBannerUrl: keepBanner || anime.bannerUhd == null
              ? const Value.absent()
              : Value(anime.bannerUhd! ? anime.bannerImageUrl : null),
          durationMinutes: Value.absentIfNull(
            anime.episodeRunTime.where((n) => n > 0).firstOrNull,
          ),
          logoImageUrl: Value(
            edit?.logoImageUrl ??
                (old?.artworkAt != null
                    ? old?.logoImageUrl
                    : anime.logoImageUrl ?? old?.logoImageUrl),
          ),
          artworkAt:
              public && old?.artworkAt == null && edit?.logoImageUrl != null
              ? Value(DateTime.fromMillisecondsSinceEpoch(0, isUtc: true))
              : const Value.absent(),
          colorHex: Value(anime.colorHex),
          kind: Value(anime.kind),
          status: Value(anime.status),
          seasonYear: Value(anime.seasonYear),
          seasonName: Value(anime.seasonName),
          averageScore: Value(anime.averageScore),
          externalPopularity: Value(anime.externalPopularity),
          voteCount: Value(anime.voteCount),
          tagline: Value(anime.tagline),
          homepage: Value(anime.homepage),
          inProduction: Value(anime.inProduction),
          originalLanguage: Value(anime.originalLanguage),
          originCountryCsv: Value(anime.originCountry.join(_sep)),
          languagesCsv: Value(anime.languages.join(_sep)),
          numberOfEpisodes: Value(anime.numberOfEpisodes),
          numberOfSeasons: Value(anime.numberOfSeasons),
          episodeRunTimeCsv: Value(
            anime.episodeRunTime.map((e) => e.toString()).join(_sep),
          ),
          tmdbType: Value(anime.tmdbType),
          lastAirDate: Value(anime.lastAirDate),
          nextAiringAt: Value(anime.nextAiringAt),
          networksCsv: Value(anime.networks.join(_sep)),
          createdByCsv: Value(anime.createdBy.join(_sep)),
          tmdbId: Value.absentIfNull(anime.tmdbId),
          mediaType: Value.absentIfNull(anime.mediaType),
          episodeCount: Value(anime.episodes.length),
          cachedAt: Value(now),
        ),
      ]);
      b.deleteWhere(cachedSeasons, (t) => t.animeId.equals(anime.id));
      b.deleteWhere(cachedEpisodes, (t) => t.animeId.equals(anime.id));
      b.insertAll(cachedSeasons, [
        for (final s in anime.seasons)
          CachedSeasonsCompanion.insert(
            animeId: anime.id,
            seasonNumber: s.seasonNumber,
            title: Value(s.title),
            episodeCount: Value(s.episodeCount),
          ),
      ]);
      b.insertAllOnConflictUpdate(cachedEpisodes, [
        for (final e in anime.episodes)
          CachedEpisodesCompanion.insert(
            id: e.id,
            animeId: anime.id,
            seasonNumber: e.seasonNumber,
            episodeNumber: e.episodeNumber,
            title: Value(e.title ?? e.titleFr),
            titleFr: Value(e.titleFr ?? previous[e.id]?.titleFr),
            thumbnailUrl: Value(e.thumbnailUrl ?? previous[e.id]?.thumbnailUrl),
            stillImageUrl: Value(
              e.stillImageUrl ?? previous[e.id]?.stillImageUrl,
            ),
            synopsis: Value(e.synopsis),
            overview: Value(e.overview),
            overviewFr: Value(e.overviewFr ?? previous[e.id]?.overviewFr),
            tmdbVoteAverage: Value(e.tmdbVoteAverage),
            tmdbVoteCount: Value(e.tmdbVoteCount),
            durationSeconds: Value(e.durationSeconds),
            sourceCount: Value(e.sourceCount),
            airDate: Value(e.airDate),
            cachedAt: Value(now),
          ),
      ]);
    });
  }

  Future<void> replaceHomeSections(
    List<HomeSection> sections, {
    bool partial = false,
  }) async {
    final now = DateTime.now().toUtc();

    await transaction(() async {
      await upsertCards(sections.expand((s) => s.items).toList());
      if (!partial) await delete(cachedHomeSections).go();
      await batch((b) {
        b.insertAllOnConflictUpdate(cachedHomeSections, [
          for (var i = 0; i < sections.length; i++)
            CachedHomeSectionsCompanion.insert(
              key: sections[i].key,
              title: sections[i].title,
              position: Value(partial ? 1000 + i : i),
              animeIdsCsv: Value(sections[i].items.map((c) => c.id).join(_sep)),
              episodeNumbersJson: Value(
                sections[i].episodeNumbers.isEmpty
                    ? null
                    : jsonEncode({
                        for (final e in sections[i].episodeNumbers.entries)
                          e.key: [
                            e.value,
                            sections[i].airedAt[e.key]?.microsecondsSinceEpoch,
                          ],
                      }),
              ),
              cachedAt: Value(now),
            ),
        ]);
      });
    });
  }

  // ── Lecture ───────────────────────────────────────────────────────────

  /// Les sections de l'accueil telles que persistées — émises avant tout
  /// appel réseau, puis ré-émises quand la réponse arrive.
  Stream<List<HomeSection>> watchHomeSections() {
    final query = customSelect(
      'SELECT * FROM cached_home_sections ORDER BY position',
      readsFrom: {
        cachedHomeSections,
        cachedAnimes,
        episodeProgressTable,
        attachedDatabase.animeStates,
        attachedDatabase.sourcePlugins,
        attachedDatabase.vostfrProofs,
      },
    );

    return query.watch().asyncMap((result) async {
      final rows = result
          .map((row) => cachedHomeSections.map(row.data))
          .toList();
      if (rows.isEmpty) return const <HomeSection>[];
      final ids = rows.expand((row) => _split(row.animeIdsCsv)).toSet();
      final animes = await (select(
        cachedAnimes,
      )..where((table) => table.id.isIn(ids))).get();
      final byId = {for (final a in animes) a.id: _toCard(a)};

      HomeSection decode(CachedHomeSection row) {
        final numbers = <String, int>{};
        final dates = <String, DateTime>{};
        if (row.episodeNumbersJson != null) {
          final values =
              jsonDecode(row.episodeNumbersJson!) as Map<String, dynamic>;
          for (final e in values.entries) {
            // L'ancien format v11 ne stockait que le numéro.
            switch (e.value) {
              case final int n:
                numbers[e.key] = n;
              case [final int n, final int? micros]:
                numbers[e.key] = n;
                if (micros != null) {
                  dates[e.key] = DateTime.fromMicrosecondsSinceEpoch(
                    micros,
                    isUtc: true,
                  );
                }
            }
          }
        }
        return HomeSection(
          key: row.key,
          title: row.title,
          items: [
            for (final id in _split(row.animeIdsCsv))
              if (byId[id] case final card?) card,
          ],
          episodeNumbers: numbers,
          airedAt: dates,
        );
      }

      return rows.map(decode).toList();
    });
  }

  Stream<AnimeCard?> watchCard(String animeId) {
    return (select(cachedAnimes)..where((t) => t.id.equals(animeId)))
        .watchSingleOrNull()
        .map((row) => row == null ? null : _toCard(row));
  }

  Future<AnimeCard?> getCard(String animeId) async {
    final row = await (select(
      cachedAnimes,
    )..where((t) => t.id.equals(animeId))).getSingleOrNull();
    return row == null ? null : _toCard(row);
  }

  /// La même capture peut être déjà connue sous une autre taille CDN.
  Future<bool> isEpisodeImage(String id, String url) async {
    final file = url.startsWith('https://image.tmdb.org/t/p/original/')
        ? url.split('/').last
        : null;
    final query = selectOnly(cachedEpisodes)
      ..addColumns([cachedEpisodes.id])
      ..where(
        cachedEpisodes.animeId.equals(id) &
            (file == null
                ? cachedEpisodes.stillImageUrl.equals(url) |
                      cachedEpisodes.thumbnailUrl.equals(url)
                : cachedEpisodes.stillImageUrl.like(
                        'https://image.tmdb.org/t/p/%/$file',
                      ) |
                      cachedEpisodes.thumbnailUrl.like(
                        'https://image.tmdb.org/t/p/%/$file',
                      )),
      )
      ..limit(1);
    return await query.getSingleOrNull() != null;
  }

  /// La progression reste celle de l'outbox locale, jamais celle de ce cache.
  Future<Anime?> getAnime(
    String id, {
    String? onlyEpisode,
    bool original = false,
  }) => transaction(() async {
    final a = await (select(
      cachedAnimes,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
    if (a == null || a.episodeCount == null || a.episodeCount == 0) return null;
    final episodes =
        await (select(cachedEpisodes)
              ..where(
                (t) =>
                    t.animeId.equals(id) &
                    (onlyEpisode == null
                        ? const Constant(true)
                        : t.id.equals(onlyEpisode)),
              )
              ..orderBy([
                (t) => OrderingTerm.asc(t.seasonNumber),
                (t) => OrderingTerm.asc(t.episodeNumber),
              ]))
            .get();
    if (episodes.length != (onlyEpisode == null ? a.episodeCount : 1)) {
      return null;
    }
    final seasons =
        await (select(cachedSeasons)
              ..where((t) => t.animeId.equals(id))
              ..orderBy([(t) => OrderingTerm.asc(t.seasonNumber)]))
            .get();
    return Anime(
      id: id,
      canonicalTitle: a.canonicalTitle,
      kind: a.kind,
      status: a.status,
      titleRomaji: a.titleRomaji,
      titleEnglish: a.titleEnglish,
      titleNative: a.titleNative,
      titleFr: a.titleFr,
      synopsis: original ? a.synopsis : _summary(a),
      coverImageUrl: a.coverImageUrl,
      bannerImageUrl: a.bannerImageUrl,
      bannerUhd: a.uhdBannerUrl != null && a.uhdBannerUrl == a.bannerImageUrl,
      logoImageUrl: _logo(a),
      colorHex: a.colorHex,
      seasonYear: a.seasonYear,
      seasonName: a.seasonName,
      averageScore: a.averageScore,
      externalPopularity: a.externalPopularity,
      voteCount: a.voteCount,
      tagline: a.tagline,
      homepage: a.homepage,
      inProduction: a.inProduction,
      originalLanguage: a.originalLanguage,
      originCountry: _split(a.originCountryCsv),
      languages: _split(a.languagesCsv),
      numberOfEpisodes: a.numberOfEpisodes,
      numberOfSeasons: a.numberOfSeasons,
      episodeRunTime: _split(a.episodeRunTimeCsv).map(int.parse).toList(),
      tmdbType: a.tmdbType,
      mediaType: a.mediaType,
      lastAirDate: a.lastAirDate,
      nextAiringAt: a.nextAiringAt,
      networks: _split(a.networksCsv),
      createdBy: _split(a.createdByCsv),
      tmdbId: a.tmdbId,
      genres: _split(a.genresCsv),
      studios: _split(a.studiosCsv ?? ''),
      seasons: [
        for (final s in seasons)
          AnimeSeasonInfo(
            seasonNumber: s.seasonNumber,
            title: s.title,
            episodeCount: s.episodeCount,
          ),
      ],
      episodes: [
        for (final e in episodes)
          Episode(
            id: e.id,
            seasonNumber: e.seasonNumber,
            episodeNumber: e.episodeNumber,
            title: e.title,
            titleFr: e.titleFr,
            thumbnailUrl: e.thumbnailUrl,
            stillImageUrl: e.stillImageUrl,
            synopsis: e.synopsis,
            overview: e.overview,
            overviewFr: e.overviewFr,
            tmdbVoteAverage: e.tmdbVoteAverage,
            tmdbVoteCount: e.tmdbVoteCount,
            durationSeconds: e.durationSeconds,
            sourceCount: e.sourceCount,
            airDate: e.airDate,
          ),
      ],
    );
  });

  /// La fiche peut encore dater de la semaine précédente. Les identifiants
  /// AniList restent déterministes, même avant le chargement de la vignette.
  Stream<List<ContinueWatchingItem>> watchNextEpisodes(HomeSection section) {
    final ids = section.episodeNumbers.keys
        .where((id) => id.startsWith('anilist:'))
        .toList();
    if (ids.isEmpty) return Stream.value(const []);
    final previous = <String, String>{};
    for (final id in ids) {
      final part = seriesPart(id);
      if (part == null || part.index == 0) continue;
      final before = part.ids[part.index - 1];
      if (part.season - seriesPart(before)!.season <= 1) previous[id] = before;
    }
    final trackedIds = {...ids, ...previous.values};
    final states = attachedDatabase.animeStates;
    final changes = customSelect(
      'SELECT 1',
      readsFrom: {episodeProgressTable, cachedEpisodes, cachedAnimes, states},
    );
    return changes.watch().asyncMap((_) async {
      final progress = episodeProgressTable;
      final rows = await (select(
        progress,
      )..where((p) => p.animeId.isIn(trackedIds))).get();
      final completed = <String, int>{};
      final seen = <String, Set<int>>{};
      final firstKnown = <String, int>{};
      final started = <String>{};
      for (final row in rows) {
        final prefix = '${row.animeId}:s1:e';
        if (!row.episodeId.startsWith(prefix)) continue;
        final n = int.tryParse(row.episodeId.substring(prefix.length));
        if (n == null || n <= 0) continue;
        firstKnown.update(
          row.animeId,
          (old) => old < n ? old : n,
          ifAbsent: () => n,
        );
        if (row.isDeleted) continue;
        if (row.isCompleted) {
          (seen[row.animeId] ??= {}).add(n);
        } else if (row.progressSeconds > 0) {
          started.add(row.episodeId);
        }
      }
      // Un historique importé peut commencer en cours de saison. À partir du
      // premier numéro connu, ne jamais franchir un trou ou un vu annulé.
      for (final entry in seen.entries) {
        var next = firstKnown[entry.key]!;
        while (entry.value.contains(next)) {
          next++;
        }
        completed[entry.key] = next - 1;
      }
      final tracked = await (select(
        states,
      )..where((s) => s.animeId.isIn(trackedIds))).get();
      final excluded = <String>{};
      for (final state in tracked) {
        if (state.isDeleted ||
            state.status == 'dropped' ||
            state.status == 'on_hold') {
          completed.remove(state.animeId);
          excluded.add(state.animeId);
        } else if (state.episodesWatched > 0 &&
            !firstKnown.containsKey(state.animeId)) {
          completed.putIfAbsent(state.animeId, () => state.episodesWatched);
        }
      }
      // Une fin vérifiée ouvre uniquement le premier épisode de la suite
      // immédiate. La preuve VOSTFR de cet épisode reste requise en aval.
      if (previous.isNotEmpty) {
        final totals = {
          for (final row
              in await (select(cachedAnimes)..where(
                    (a) =>
                        a.id.isIn(previous.values) &
                        a.status.equals('finished'),
                  ))
                  .get())
            row.id: row.numberOfEpisodes,
        };
        for (final entry in previous.entries) {
          final id = entry.key;
          final before = entry.value;
          final total = totals[before];
          if (total == null ||
              total <= 0 ||
              excluded.contains(id) ||
              completed.containsKey(id) ||
              firstKnown.containsKey(id) ||
              firstKnown[before] != 1 ||
              completed[before] != total) {
            continue;
          }
          completed[id] = 0;
        }
      }
      final next = <String, String>{};
      for (final e in completed.entries) {
        if (e.value >= (section.episodeNumbers[e.key] ?? 0)) continue;
        final id = '${e.key}:s1:e${e.value + 1}';
        if (!started.contains(id)) next[e.key] = id;
      }
      if (next.isEmpty) return <ContinueWatchingItem>[];
      final episodes = {
        for (final row in await (select(
          cachedEpisodes,
        )..where((t) => t.id.isIn(next.values))).get())
          row.id: row,
      };
      final items = <ContinueWatchingItem>[];
      final now = DateTime.now().toUtc();
      for (final card in section.items) {
        final id = next[card.id];
        final at = section.airedAt[card.id];
        if (id == null ||
            card.isMovie ||
            at == null ||
            at.isAfter(now) ||
            now.difference(at) > const Duration(days: 7)) {
          continue;
        }
        final ep = episodes[id];
        if (ep?.airDate?.isAfter(now) == true) continue;
        final number = completed[card.id]! + 1;
        items.add(
          ContinueWatchingItem(
            animeId: card.id,
            episodeId: id,
            animeTitle: card.displayTitle,
            seasonNumber: 1,
            episodeNumber: number,
            progressSeconds: 0,
            updatedAt: at,
            airedAt: number == section.episodeNumbers[card.id]
                ? at
                : ep?.airDate,
            durationSeconds: ep?.durationSeconds,
            episodeTitle: ep?.titleFr ?? ep?.title,
            thumbnailUrl: ep?.stillImageUrl ?? ep?.thumbnailUrl,
            bannerImageUrl: card.bannerImageUrl,
            coverImageUrl: card.coverImageUrl,
            colorHex: card.colorHex,
          ),
        );
      }
      return items;
    });
  }

  /// La rangée « Continuer à regarder ».
  ///
  /// La première position positive fait passer la carte de « À suivre » à
  /// la reprise. Le lecteur signale lui-même le générique ou la fin du fichier.
  Stream<List<ContinueWatchingItem>> watchContinueWatching({int? limit = 20}) {
    final query =
        select(episodeProgressTable).join([
            innerJoin(
              cachedEpisodes,
              cachedEpisodes.id.equalsExp(episodeProgressTable.episodeId),
            ),
            innerJoin(
              cachedAnimes,
              cachedAnimes.id.equalsExp(episodeProgressTable.animeId),
            ),
          ])
          ..where(
            episodeProgressTable.isCompleted.equals(false) &
                episodeProgressTable.isDeleted.equals(false) &
                episodeProgressTable.progressSeconds.isBiggerThanValue(0),
          )
          ..orderBy([OrderingTerm.desc(episodeProgressTable.updatedAt)]);
    if (limit != null) query.limit(limit);

    return query.watch().map((rows) {
      final items = <ContinueWatchingItem>[];
      for (final row in rows) {
        final progress = row.readTable(episodeProgressTable);
        final episode = row.readTable(cachedEpisodes);
        final anime = row.readTable(cachedAnimes);

        final duration = progress.durationSeconds ?? episode.durationSeconds;

        items.add(
          ContinueWatchingItem(
            animeId: anime.id,
            episodeId: episode.id,
            animeTitle: _toCard(anime).displayTitle,
            seasonNumber: episode.seasonNumber,
            episodeNumber: episode.episodeNumber,
            progressSeconds: progress.progressSeconds,
            durationSeconds: duration,
            updatedAt: progress.updatedAt,
            episodeTitle: episode.titleFr ?? episode.title,
            // Privilégier la vignette HD de l'épisode à l'ancien aperçu.
            thumbnailUrl: episode.stillImageUrl ?? episode.thumbnailUrl,
            bannerImageUrl: anime.bannerImageUrl,
            coverImageUrl: anime.coverImageUrl,
            colorHex: anime.colorHex,
          ),
        );
      }
      return items;
    });
  }

  /// Les épisodes dont la date de diffusion tombe dans la fenêtre donnée —
  /// c'est ce qui alimente le calendrier « Simulcast ».
  ///
  /// Ce cache ne contient que les œuvres déjà ouvertes une fois (leur fiche
  /// complète a été chargée) : le calendrier n'est donc jamais menteur, mais
  /// il ne peut être exhaustif que si le serveur expose un jour un
  /// endpoint de planning dédié.
  Stream<List<SimulcastEntry>> watchAiringEpisodes({
    required DateTime from,
    required DateTime to,
  }) {
    final query = select(cachedEpisodes).join([
      innerJoin(
        cachedAnimes,
        cachedAnimes.id.equalsExp(cachedEpisodes.animeId),
      ),
    ])..where(cachedEpisodes.airDate.isBetweenValues(from, to));

    return query.watch().map(
      (rows) => [
        for (final row in rows)
          SimulcastEntry(
            anime: _toCard(row.readTable(cachedAnimes)),
            // Le cache ne retient qu'une date : l'heure vient du serveur,
            // qui la déduit des publications passées. D'où
            // `timeIsEstimated` à faux — cette voie de repli, utilisée
            // hors ligne, ne connaît que le jour.
            airsAt: row.readTable(cachedEpisodes).airDate!,
            episodeNumber: row.readTable(cachedEpisodes).episodeNumber,
          ),
      ],
    );
  }

  /// Index des métadonnées connues, pour parcourir le catalogue local.
  Stream<Map<String, AnimeCard>> watchCardIndex() {
    return customSelect(
          'SELECT * FROM cached_animes',
          readsFrom: {
            cachedAnimes,
            attachedDatabase.vostfrProofs,
            attachedDatabase.sourcePlugins,
          },
        )
        .watch()
        .map((rows) => rows.map((r) => cachedAnimes.map(r.data)))
        .map((rows) => {for (final r in rows) r.id: _toCard(r)});
  }

  Stream<Map<String, AnimeCard>> watchLibraryCards() {
    final states = attachedDatabase.animeStates;
    final activeIds = selectOnly(states)
      ..addColumns([states.animeId])
      ..where(states.isDeleted.equals(false));
    return (select(cachedAnimes)..where((t) => t.id.isInQuery(activeIds)))
        .watch()
        .map((rows) => {for (final row in rows) row.id: _toCard(row)});
  }

  Future<Set<String>> cachedCardIds(List<String> ids) async {
    final query = selectOnly(cachedAnimes)
      ..addColumns([cachedAnimes.id])
      ..where(cachedAnimes.id.isIn(ids));
    return {for (final row in await query.get()) row.read(cachedAnimes.id)!};
  }

  static List<String> _split(String csv) =>
      csv.isEmpty ? const [] : csv.split(_sep);

  AnimeCard _toCard(CachedAnime row) => AnimeCard(
    id: row.id,
    canonicalTitle: row.canonicalTitle,
    titleRomaji: row.titleRomaji,
    titleEnglish: row.titleEnglish,
    titleNative: row.titleNative,
    tmdbId: row.tmdbId,
    mediaType: row.mediaType,
    titleFr: row.titleFr,
    coverImageUrl: row.coverImageUrl,
    bannerImageUrl: row.bannerImageUrl,
    bannerUhd:
        row.uhdBannerUrl != null && row.bannerImageUrl == row.uhdBannerUrl,
    durationMinutes: row.durationMinutes,
    logoImageUrl: _logo(row),
    colorHex: row.colorHex,
    kind: row.kind,
    status: row.status,
    seasonYear: row.seasonYear,
    averageScore: scoreOnTen(row.averageScore),
    synopsis: _summary(row),
    genres: _split(row.genresCsv),
    episodeCount:
        row.numberOfEpisodes ??
        (row.status == 'finished' ? row.episodeCount : null),
  );
}
