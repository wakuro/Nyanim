import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';

import '../../core/di/providers.dart';
import '../../core/result.dart';
import '../../data/local/local_torrent_engine.dart';
import '../../data/sources/local_catalog.dart';
import '../../domain/entities/anime.dart';
import '../../domain/entities/episode.dart';
import '../../domain/version_policy.dart';
import '../catalog/catalog_controller.dart';
import 'playback_next.dart';
import 'playback_recovery.dart';
import 'skip_segments.dart';
import 'track_policy.dart';

final autoplayProvider = FutureProvider.autoDispose<bool>((ref) async {
  final prefs = await ref.watch(settingsRepositoryProvider).getPreferences();
  return prefs.valueOrNull?.dataSaver == false;
});

final playableVostfrProvider = StreamProvider.autoDispose
    .family<bool, (String, String)>((ref, key) {
      final catalog = ref.watch(catalogRepositoryProvider);
      if (catalog is! LocalCatalog) return Stream.value(false);
      return catalog.watchPlayableVostfr(key.$1, key.$2);
    });

/// Vérifier uniquement la cible contiguë, sans ouvrir de flux ni démarrer mpv.
final nextEpisodeProvider = Provider.autoDispose
    .family<PlaybackSuggestion?, (Anime, Episode)>((ref, current) {
      var (anime, episode) = current;
      var target = immediateEpisode(anime, episode);
      if (target == null) {
        final part = followingPart(anime, episode);
        if (part == null) return null;
        final next = ref.watch(animeDetailProvider(part.id)).asData?.value;
        if (next == null || next.id != part.id) return null;
        anime = next;
        target = airedEpisode(next, 1, 1);
      }
      if (target == null || target.id == episode.id) return null;
      if (ref.watch(catalogRepositoryProvider) is LocalCatalog) {
        // Le catalogue local écarte les lots sans bornes et les sources
        // désactivées. En économie de données, seul le cache est consulté.
        final cached = ref.watch(
          cachedSourceCountProvider((anime.id, target.id)),
        );
        if (cached.isLoading) return null;
        final count =
            cached.valueOrNull ??
            ref.watch(warmEpisodeProvider((anime, target, 1))).valueOrNull;
        if (count == null || count <= 0) return null;
        if (ref
                .watch(playableVostfrProvider((anime.id, target.id)))
                .asData
                ?.value !=
            true) {
          return null;
        }
      } else {
        final versions = ref
            .watch(episodeSourcesProvider(target.id))
            .asData
            ?.value;
        if (versions == null ||
            versions.episodeId != target.id ||
            versions.defaultSource == null ||
            !versions.candidates.any(
              (v) => hasVostfr(v) && !v.flags.contains('unbounded_batch'),
            )) {
          return null;
        }
      }
      return episodeSuggestion(anime, target);
    });

final similarPremiereProvider = FutureProvider.autoDispose
    .family<Premiere?, String>((ref, id) async {
      final catalog = ref.watch(catalogRepositoryProvider);
      if (catalog is! LocalCatalog) return null;
      final queue = ref.watch(sourceQueueProvider);
      var stopped = false;
      ref.onDispose(() => stopped = true);
      return catalog.similarPremiere(
        id,
        prepare: (card) => queue.run(
          '${card.id}:s1:e1',
          2,
          () => !stopped,
          () => catalog.warmCard(card, 1),
        ),
      );
    });

final localTorrentFactoryProvider = Provider<LocalTorrentEngine? Function()>((
  ref,
) {
  final enabled =
      LocalTorrentEngine.supported && !ref.watch(appConfigProvider).demo;
  return () => enabled ? LocalTorrentEngine() : null;
});

final episodeSourcesProvider = FutureProvider.autoDispose
    .family<EpisodeSources, String>((ref, episodeId) async {
      final catalog = ref.watch(catalogRepositoryProvider);
      final cancelled = Completer<void>();
      final timeout = Completer<EpisodeSources>();
      Timer? retry;
      AppFailure? pending;
      const requestTimeout = AppFailure(
        code: 'episode_source_search_timeout',
        message: 'Le serveur a mis trop de temps à répondre. Réessayez.',
      );
      final deadline = Timer(const Duration(minutes: 1), () {
        timeout.completeError(pending ?? requestTimeout);
      });

      void stop() {
        if (cancelled.isCompleted) return;
        cancelled.complete();
        deadline.cancel();
        retry?.cancel();
      }

      var active = true;
      ref.onDispose(() {
        active = false;
        stop();
      });

      Future<EpisodeSources> search() async {
        while (!cancelled.isCompleted) {
          final result = catalog is LocalCatalog
              ? await catalog.getEpisodeSources(
                  episodeId,
                  untilCancelled: cancelled.future,
                  onUpdated: (all) {
                    if (active && ref.state.hasValue) {
                      ref.state = AsyncData(all);
                    }
                  },
                )
              : await catalog.getEpisodeSources(
                  episodeId,
                  untilCancelled: cancelled.future,
                );
          switch (result) {
            case Ok(:final value):
              return value;
            case Err(:final error):
              if (error.code != 'episode_source_search_pending') throw error;
              if (cancelled.isCompleted) break;
              pending = error;
              final wait = Completer<void>();
              retry = Timer(const Duration(seconds: 4), wait.complete);
              await Future.any([wait.future, cancelled.future]);
          }
        }
        throw const AppFailure(
          code: 'episode_source_search_cancelled',
          message: 'Recherche annulée.',
        );
      }

      try {
        return await Future.any([search(), timeout.future]);
      } finally {
        stop();
      }
    });

/// Progression locale (drift) de l'épisode — lue en premier, jamais en
/// attente réseau.
final episodeProgressProvider = StreamProvider.autoDispose.family((
  ref,
  String episodeId,
) {
  return ref.watch(syncRepositoryProvider).watchEpisodeProgress(episodeId);
});

class PlayerSession {
  /// `libass: true` n'est pas un réglage de confort, c'est la condition pour
  /// que les sous-titres ressemblent à ce que le fansub a composé.
  ///
  /// Par défaut `media_kit` coupe le rendu de mpv (`sub-ass: no`,
  /// `sub-visibility: no`) et redessine le texte brut côté Flutter : une
  /// ligne blanche de 32 px sur un bandeau noir, identique pour tous les
  /// fichiers. Tout ce qui fait la mise en forme d'un ASS — polices
  /// embarquées, couleurs, positions, karaoké, panneaux traduits à leur
  /// place à l'écran — passe alors à la trappe. Rendre la main à libass
  /// restitue le fichier tel qu'il a été écrit ; en contrepartie il faut
  /// masquer la vue Flutter, sans quoi les deux se superposent.
  PlayerSession(this.episodeId, {Player? backend})
    : player =
          backend ??
          Player(
            // Toutes les sources, y compris les API personnelles, passent
            // explicitement par libmpv sur chaque plateforme native.
            platformPlayer: NativePlayer(
              configuration: const PlayerConfiguration(
                libass: true,
                libassAndroidFont: 'assets/fonts/Inter.ttf',
                libassAndroidFontName: 'Inter',
              ),
            ),
          ) {
    _clientSessionId = 'session-${DateTime.now().microsecondsSinceEpoch}';
    unawaited(_configureMpv());
  }

  /// Deux réglages que `media_kit` fixe autrement, et qui comptent ici.
  ///
  /// `subs-with-matching-audio` vaut « yes » par défaut : mpv affiche alors
  /// les sous-titres français par-dessus une piste française. « forced » lui
  /// fait ne garder, dans ce cas, que les sous-titres forcés — panneaux et
  /// chansons — et aucun s'il n'y en a pas. C'est exactement la règle qu'on
  /// applique par ailleurs sur la liste de pistes ; la poser aussi ici évite
  /// qu'une réplique s'affiche une seconde avant d'être retirée.
  ///
  /// `cache-on-disk` fait écrire le tampon réseau sur le disque avant de
  /// décoder. Sur un flux qui arrive déjà d'un cache local, c'est une copie
  /// de plus entre l'octet reçu et l'image affichée.
  Future<void> _configureMpv() async {
    final natif = player.platform;
    if (natif is! NativePlayer) return;
    try {
      await natif.setProperty('subs-with-matching-audio', 'forced');
      await natif.setProperty('cache-on-disk', 'no');
    } catch (_) {
      // Un réglage refusé par une version de mpv ne doit pas empêcher de
      // lire : la politique de pistes rattrape le cas nominal.
    }
  }

  final String episodeId;
  final Player player;
  late final String _clientSessionId;
  String get clientSessionId => _clientSessionId;
  String? currentReleaseId;

  int _generation = 0;
  Map<String, TrackChoice> _choices = const {};
  List<String> get availableAudio => _choices.keys.toList();

  void cancelOpening() => _generation++;

  void markPlaying(String releaseId) {
    currentReleaseId = releaseId;
  }

  /// Précharger en pause : aucune voix ni image de la mauvaise version
  /// avant confirmation des pistes. Une ouverture annulée ne peut pas
  /// relancer la lecture lorsque les pistes arrivent en retard.
  Future<void> open(
    String streamUrl, {
    int startAt = 0,
    String? language,
    List<String> advertised = const [],
  }) async {
    final generation = ++_generation;
    _choices = const {};
    await player.open(
      Media(streamUrl, start: Duration(seconds: startAt)),
      play: false,
    );
    if (generation != _generation) return;
    if (language != null) {
      final tracks = await _tracksReady();
      if (generation != _generation) return;
      _choices = playableTracks(tracks, advertised);
      if (!await switchInlineAudioTrack(language)) throw incompatibleTracks;
    }
    if (generation == _generation) await player.play();
  }

  /// Bascule instantanée : la piste est déjà dans le fichier en cours
  /// (`inline_audio_tracks`), donc PAS de nouveau `Media` ouvert.
  ///
  /// Les sous-titres suivent l'audio. C'est tout l'objet de la règle : passer
  /// en français doit retirer les sous-titres français, pas seulement changer
  /// la voix.
  Future<bool> switchInlineAudioTrack(String lang) async {
    final choice = _choices[lang];
    if (choice == null) return false;
    final generation = _generation;
    await player.setAudioTrack(choice.audio!);
    if (generation != _generation) return false;
    await player.setSubtitleTrack(choice.subtitle);
    return generation == _generation &&
        player.state.track.audio.id == choice.audio!.id &&
        player.state.track.subtitle.id == choice.subtitle.id;
  }

  /// La liste des pistes, dès qu'elle contient autre chose que « auto » et
  /// « aucune ».
  ///
  /// Le délai de garde n'est pas de la prudence décorative : un fichier sans
  /// piste sélectionnable existe (audio seul, vidéo muette), et attendre
  /// indéfiniment y bloquerait la lecture pour de bon.
  Future<Tracks> _tracksReady() async {
    bool pret(Tracks t) =>
        t.audio.where((a) => a.id != 'auto' && a.id != 'no').isNotEmpty;

    if (pret(player.state.tracks)) return player.state.tracks;
    try {
      return await player.stream.tracks
          .where(pret)
          .timeout(const Duration(seconds: 18))
          .first;
    } on TimeoutException {
      throw sourceUnavailable;
    }
  }

  /// Les chapitres du fichier en cours, tels que mpv les décrit.
  ///
  /// Lus par chemin de propriété (`chapter-list/N/title`) plutôt qu'en bloc :
  /// `getProperty` rend une chaîne, et le nœud complet n'en est pas une. Les
  /// chemins numérotés, eux, sont documentés et rendent exactement ce qu'on
  /// veut.
  ///
  /// Rend une liste vide sur tout ce qui tourne mal — un fichier sans
  /// chapitre est le cas ordinaire, pas une anomalie.
  Future<List<Chapter>> chapters() async {
    final natif = player.platform;
    if (natif is! NativePlayer) return const [];
    try {
      final nombre = int.tryParse(
        await natif.getProperty('chapter-list/count'),
      );
      if (nombre == null || nombre <= 0) return const [];

      final sortie = <Chapter>[];
      for (var i = 0; i < nombre; i++) {
        final titre = await natif.getProperty('chapter-list/$i/title');
        final debut = double.tryParse(
          await natif.getProperty('chapter-list/$i/time'),
        );
        if (debut == null) continue;
        sortie.add(
          Chapter(
            title: titre,
            start: Duration(microseconds: (debut * 1e6).round()),
          ),
        );
      }
      return sortie;
    } catch (_) {
      return const [];
    }
  }

  void dispose() {
    cancelOpening();
    player.dispose();
  }
}

final playerSessionProvider = Provider.autoDispose
    .family<PlayerSession, String>((ref, episodeId) {
      final session = PlayerSession(episodeId);
      ref.onDispose(session.dispose);
      return session;
    });
