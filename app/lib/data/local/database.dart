import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'catalog_edits.dart';
import 'daos/anime_state_dao.dart';
import 'daos/catalog_cache_dao.dart';
import 'daos/episode_progress_dao.dart';
import 'daos/sync_outbox_dao.dart';

part 'database.g.dart';
part 'portable_keys.dart';
part 'reset_artwork.dart';

/// Miroir local de `UserAnimeState` (`AnimeStateOut`/`In` dans
/// `contracts/openapi.json`). `updatedAt` arbitre le LWW.
class AnimeStates extends Table {
  TextColumn get animeId => text()();
  TextColumn get status => text()();
  IntColumn get totalWatchTimeSeconds =>
      integer().withDefault(const Constant(0))();
  IntColumn get episodesWatched => integer().withDefault(const Constant(0))();
  IntColumn get score => integer().nullable()();
  BoolColumn get isFavorite => boolean().withDefault(const Constant(false))();
  TextColumn get notes => text().nullable()();
  DateTimeColumn get startedAt => dateTime().nullable()();
  DateTimeColumn get completedAt => dateTime().nullable()();
  BoolColumn get isDeleted => boolean().withDefault(const Constant(false))();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {animeId};
}

/// Miroir local de `UserEpisodeProgress`. `progressSeconds` n'est PAS
/// monotone (rembobiner est légitime) ; seule la commande « non vu »
/// réinitialise l'achèvement.
class EpisodeProgressTable extends Table {
  TextColumn get episodeId => text()();
  TextColumn get animeId => text()();
  IntColumn get progressSeconds => integer().withDefault(const Constant(0))();
  IntColumn get durationSeconds => integer().nullable()();
  BoolColumn get isCompleted => boolean().withDefault(const Constant(false))();
  DateTimeColumn get completedAt => dateTime().nullable()();
  TextColumn get preferredReleaseId => text().nullable()();
  TextColumn get preferredAudioLang => text().nullable()();
  TextColumn get preferredSubLang => text().nullable()();
  BoolColumn get isDeleted => boolean().withDefault(const Constant(false))();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {episodeId};
}

enum OutboxEntityType { animeState, episodeProgress, watchSession, plugin }

/// Les adresses de serveurs ne font jamais partie des données répliquées.
@DataClassName('SourcePluginData')
class SourcePlugins extends Table {
  TextColumn get id => text()();
  TextColumn get portable => text()();
  TextColumn get localUrl => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// File des mutations locales en attente d'envoi à `POST /api/sync/v2/state`.
/// `clientRequestId` rend le LOT rejouable ; `clientSessionId` protège
/// individuellement chaque `watch_session` même si elle est renvoyée dans un
/// autre lot (`contracts/sync-protocol.md`, "Idempotence").
class SyncOutbox extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get entityType => textEnum<OutboxEntityType>()();
  TextColumn get entityKey => text()();
  TextColumn get payloadJson => text()();
  TextColumn get clientRequestId => text()();
  TextColumn get clientSessionId => text().nullable()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
}

/// Curseur `next_sync_token` — jamais un horodatage, jamais gardé seulement
/// en mémoire (`contracts/sync-protocol.md`, "Le curseur").
class SyncCursor extends Table {
  IntColumn get id => integer()();
  IntColumn get nextSyncToken => integer().nullable()();
  // Dernière mutation du lot en vol, jusqu'à l'acquittement transactionnel.
  IntColumn get pendingBatchEnd => integer().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Cache local des métadonnées d'œuvre.
///
/// Rien ici n'est synchronisé : c'est une copie jetable de ce que le serveur
/// a déjà renvoyé. Elle existe pour une seule raison — la rangée
/// « Continuer à regarder » doit pouvoir se peindre hors-ligne. La
/// progression, elle, vit dans [EpisodeProgressTable] et n'a que des
/// identifiants ; sans ce cache, une reprise hors-ligne afficherait des
/// tuiles sans titre ni image.
class CachedAnimes extends Table {
  TextColumn get id => text()();
  TextColumn get canonicalTitle => text()();
  TextColumn get titleRomaji => text().nullable()();
  TextColumn get titleEnglish => text().nullable()();
  TextColumn get titleNative => text().nullable()();
  TextColumn get titleFr => text().nullable()();
  TextColumn get synopsis => text().nullable()();
  TextColumn get synopsisFr => text().nullable()();
  TextColumn get studiosCsv => text().nullable()();
  DateTimeColumn get artworkAt => dateTime().nullable()();
  IntColumn get bannerPixels => integer().nullable()();
  TextColumn get coverImageUrl => text().nullable()();
  TextColumn get bannerImageUrl => text().nullable()();
  TextColumn get uhdBannerUrl => text().nullable()();
  IntColumn get durationMinutes => integer().nullable()();
  TextColumn get logoImageUrl => text().nullable()();
  TextColumn get colorHex => text().nullable()();
  TextColumn get kind => text().withDefault(const Constant('tv'))();
  TextColumn get status => text().withDefault(const Constant('releasing'))();
  IntColumn get seasonYear => integer().nullable()();
  TextColumn get seasonName => text().nullable()();
  RealColumn get averageScore => real().nullable()();
  IntColumn get externalPopularity => integer().nullable()();
  IntColumn get voteCount => integer().nullable()();
  TextColumn get tagline => text().nullable()();
  TextColumn get homepage => text().nullable()();
  BoolColumn get inProduction => boolean().nullable()();
  TextColumn get originalLanguage => text().nullable()();
  TextColumn get originCountryCsv => text().withDefault(const Constant(''))();
  TextColumn get languagesCsv => text().withDefault(const Constant(''))();
  IntColumn get numberOfEpisodes => integer().nullable()();
  IntColumn get numberOfSeasons => integer().nullable()();
  TextColumn get episodeRunTimeCsv => text().withDefault(const Constant(''))();
  TextColumn get tmdbType => text().nullable()();
  // Compartiment TMDB (/tv ou /movie), distinct du genre éditable et du
  // type de production (« Scripted », « Miniseries »…).
  TextColumn get mediaType => text().nullable()();
  DateTimeColumn get lastAirDate => dateTime().nullable()();
  DateTimeColumn get nextAiringAt => dateTime().nullable()();
  TextColumn get networksCsv => text().withDefault(const Constant(''))();
  TextColumn get createdByCsv => text().withDefault(const Constant(''))();
  IntColumn get tmdbId => integer().nullable()();
  IntColumn get episodeCount => integer().nullable()();

  /// Genres sérialisés — une table de jointure serait du luxe pour un cache
  /// que l'on peut vider sans conséquence.
  TextColumn get genresCsv => text().withDefault(const Constant(''))();
  DateTimeColumn get cachedAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column> get primaryKey => {id};
}

/// Cache local des épisodes — vignette, titre et durée, rien de plus.
class CachedEpisodes extends Table {
  TextColumn get id => text()();
  TextColumn get animeId => text()();
  IntColumn get seasonNumber => integer()();
  IntColumn get episodeNumber => integer()();
  TextColumn get title => text().nullable()();
  TextColumn get titleFr => text().nullable()();
  TextColumn get thumbnailUrl => text().nullable()();
  TextColumn get stillImageUrl => text().nullable()();
  TextColumn get synopsis => text().nullable()();
  TextColumn get overview => text().nullable()();
  TextColumn get overviewFr => text().nullable()();
  RealColumn get tmdbVoteAverage => real().nullable()();
  IntColumn get tmdbVoteCount => integer().nullable()();
  IntColumn get durationSeconds => integer().nullable()();
  IntColumn get sourceCount => integer().withDefault(const Constant(0))();
  //: Date de diffusion — sert au calendrier « Simulcast » (regroupement par
  //: jour de semaine), rien d'autre.
  DateTimeColumn get airDate => dateTime().nullable()();
  DateTimeColumn get cachedAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column> get primaryKey => {id};
}

/// Une saison d'une œuvre, telle que le serveur la nomme déjà (« Saison 2 »,
/// « OAV »…) — un OAV n'est pas une œuvre à part, c'est une saison de
/// l'œuvre à laquelle il se rattache.
class CachedSeasons extends Table {
  TextColumn get animeId => text()();
  IntColumn get seasonNumber => integer()();
  TextColumn get title => text().nullable()();
  IntColumn get episodeCount => integer().nullable()();

  @override
  Set<Column> get primaryKey => {animeId, seasonNumber};
}

/// Sections de `GET /api/home`, persistées pour que l'accueil s'affiche
/// instantanément au démarrage à froid.
class CachedHomeSections extends Table {
  TextColumn get key => text()();
  TextColumn get title => text()();
  IntColumn get position => integer().withDefault(const Constant(0))();

  /// Identifiants d'œuvres, dans l'ordre — les métadonnées sont dans
  /// [CachedAnimes].
  TextColumn get animeIdsCsv => text().withDefault(const Constant(''))();
  TextColumn get episodeNumbersJson => text().nullable()();
  DateTimeColumn get cachedAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column> get primaryKey => {key};
}

/// Cache local uniquement. Une preuve globale ne valide jamais un épisode.
class VostfrProofs extends Table {
  TextColumn get source => text()();
  TextColumn get animeId => text()();
  TextColumn get episodeId => text()();
  DateTimeColumn get checkedAt => dateTime()();
  DateTimeColumn get publishedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {source, animeId, episodeId};
}

/// Versions de lecture du profil. Aucune URL de session ni donnée synchronisée.
class CachedVersions extends Table {
  TextColumn get source => text()();
  TextColumn get animeId => text()();
  TextColumn get episodeId => text()();
  TextColumn get target => text()();
  IntColumn get season => integer().nullable()();
  IntColumn get number => integer().nullable()();
  IntColumn get absolute => integer().nullable()();
  TextColumn get candidates => text()();
  DateTimeColumn get checkedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {animeId, episodeId, source};
}

/// Correspondances de catalogue privées, jamais incluses dans l'outbox.
class SourceAliases extends Table {
  TextColumn get instance => text()();
  TextColumn get portable => text()();
  TextColumn get sourceId => text()();

  @override
  Set<Column> get primaryKey => {instance, portable};
}

/// Dernier cumul réellement comptabilisé par session de lecture.
class WatchedSessions extends Table {
  TextColumn get sessionId => text()();
  TextColumn get animeId => text()();
  TextColumn get episodeId => text().nullable()();
  DateTimeColumn get startedAt => dateTime()();
  IntColumn get seconds => integer()();

  @override
  Set<Column> get primaryKey => {sessionId};
}

@DriftDatabase(
  tables: [
    AnimeStates,
    EpisodeProgressTable,
    SyncOutbox,
    SyncCursor,
    SourcePlugins,
    SourceAliases,
    WatchedSessions,
    CachedAnimes,
    CachedEpisodes,
    CachedSeasons,
    CachedHomeSections,
    VostfrProofs,
    CachedVersions,
  ],
  daos: [AnimeStateDao, EpisodeProgressDao, SyncOutboxDao, CatalogCacheDao],
)
class AppDatabase extends _$AppDatabase {
  /// La connexion choisit le fichier du compte ou le fichier de démonstration.
  AppDatabase({required String fileName})
    : profileKey = fileName,
      super(_openConnection(fileName));
  AppDatabase.inMemory({this.profileKey}) : super(NativeDatabase.memory());
  AppDatabase.forTesting(super.executor, {this.profileKey});

  final String? profileKey;

  // Les recherches réseau du profil peuvent survivre à sa fermeture.
  Future<void>? _closing;
  bool get isClosing => _closing != null;

  @override
  Future<void> close() => _closing ??= super.close();

  @override
  int get schemaVersion => 14;

  /// Les anciennes migrations du cache étaient additives. Lire le schéma
  /// réel permet aussi de reprendre une migration interrompue.
  Future<void> _addMissingColumns(Migrator migrator, TableInfo table) async {
    final rows = await customSelect(
      'PRAGMA table_info(${table.actualTableName})',
    ).get();
    final existing = rows.map((row) => row.read<String>('name')).toSet();
    for (final column in table.$columns) {
      if (!existing.contains(column.$name)) {
        await migrator.addColumn(table, column);
      }
    }
  }

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) => m.createAll(),
    beforeOpen: (_) => customStatement(
      'CREATE INDEX IF NOT EXISTS cached_episode_order ON cached_episodes (anime_id, season_number, episode_number)',
    ),
    onUpgrade: (m, from, to) => transaction(() async {
      if (from < 12) await m.createTable(vostfrProofs);
      if (from < 6) {
        await m.createTable(cachedAnimes);
        await m.createTable(cachedEpisodes);
        await m.createTable(cachedHomeSections);
        await m.createTable(cachedSeasons);
        await _addMissingColumns(m, cachedEpisodes);
      }
      if (from < 11) {
        await _addMissingColumns(m, cachedAnimes);
        await _addMissingColumns(m, cachedHomeSections);
      }
      if (from < 7) await _addMissingColumns(m, syncCursor);
      if (from < 10) {
        await m.createTable(sourcePlugins);
        await m.createTable(sourceAliases);
        await m.createTable(watchedSessions);
        await _migratePortableKeys();
        // Les révisions portables ne partagent pas le compteur historique.
        await customStatement('UPDATE sync_cursor SET next_sync_token = NULL');
      }
      if (from < 13) {
        await m.createTable(cachedVersions);
        // En v12, faute de total AniList, la fiche recopiait le nombre
        // diffusé. Garder episode_count pour l'intégrité de la fiche locale.
        final rows = await customSelect('''SELECT id FROM cached_animes
          WHERE id LIKE 'anilist:%' AND status IN ('releasing','hiatus')
          AND number_of_episodes = episode_count''').get();
        final ids = rows.map((r) => r.read<String>('id'));
        final edits = await catalogEdits(profileKey, ids);
        for (final id in ids) {
          if (edits[id]?['number_of_episodes'] is int) continue;
          await customStatement(
            'UPDATE cached_seasons SET episode_count = NULL WHERE anime_id = ? AND episode_count = (SELECT episode_count FROM cached_animes WHERE id = ?)',
            [id, id],
          );
          await customStatement(
            'UPDATE cached_animes SET number_of_episodes = NULL WHERE id = ?',
            [id],
          );
        }
        await customStatement(
          "UPDATE cached_animes SET artwork_at = NULL WHERE id LIKE 'anilist:%' OR id LIKE 'tmdb:%'",
        );
      }
      if (from < 14) await _resetArtwork();
    }),
  );
}

QueryExecutor _openConnection(String fileName) {
  return LazyDatabase(() async {
    final dir = await getApplicationSupportDirectory();
    final file = File(p.join(dir.path, fileName));
    return NativeDatabase.createInBackground(
      file,
      setup: (database) {
        // Une reconnexion peut ouvrir le fichier pendant la fin d'une écriture
        // locale de la session précédente.
        database.execute('PRAGMA busy_timeout = 5000');
      },
    );
  });
}
