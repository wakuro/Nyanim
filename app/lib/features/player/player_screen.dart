import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../core/di/providers.dart';
import '../../core/platform/viewport.dart';
import '../../core/platform/window_mode.dart';
import '../../core/result.dart';
import '../../core/theme/app_theme.dart';
import '../../data/local/local_torrent_engine.dart';
import '../../domain/entities/continue_watching.dart';
import '../../domain/entities/episode.dart';
import '../../domain/entities/user_anime_state.dart';
import '../../domain/repositories/sync_repository.dart';
import '../../domain/version_policy.dart';
import '../../shared/widgets/clay/clay_button.dart';
import '../../shared/widgets/clay/clay_progress.dart';
import '../../shared/widgets/clay/clay_surface.dart';
import '../catalog/catalog_controller.dart';
import '../home/home_controller.dart';
import 'playback_next.dart';
import 'player_controller.dart';
import 'playback_recovery.dart';
import 'skip_segments.dart';
import 'widgets/player_loader.dart';
import 'widgets/player_controls.dart';
import 'widgets/premiere_card.dart';
import 'widgets/source_panel.dart';
import 'widgets/torrent_file_dialog.dart';

bool get _mobile =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS);

class _MobileWindowMode implements WindowMode {
  bool _fullScreen = false;

  @override
  Future<bool> isFullScreen() async => _fullScreen;

  @override
  Future<void> setFullScreen(bool value) async {
    _fullScreen = value;
    // L'application laisse le système choisir l'orientation hors lecture.
    // Envoyer les deux ordres ensemble, même si la route se ferme aussitôt.
    try {
      await Future.wait([
        SystemChrome.setPreferredOrientations(
          value
              ? [
                  DeviceOrientation.landscapeLeft,
                  DeviceOrientation.landscapeRight,
                ]
              : [],
        ),
        SystemChrome.setEnabledSystemUIMode(
          value ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
        ),
      ]);
    } on PlatformException {
      // En multifenêtre, le système peut refuser le changement.
    } on MissingPluginException {
      // Hôte sans contrôle du mode immersif.
    }
  }
}

// La fenêtre appartient au lecteur, pas à l'épisode. Riverpod garde cette
// référence lors du remplacement de l'écran dans la même frame.
final _windowProvider = Provider.autoDispose<PlayerFullScreen>((ref) {
  final window = PlayerFullScreen(
    _mobile ? _MobileWindowMode() : const MethodChannelWindowMode(),
  );
  unawaited(window.remember());
  ref.onDispose(() => unawaited(window.restore()));
  return window;
});

/// Le lecteur.
///
/// Trois exigences propres au pair-à-pair guident cet écran :
///
/// * la santé du swarm reste consultable dans le panneau des sources ;
/// * changer de langue doit distinguer la bascule instantanée du
///   téléchargement d'une autre release (cf. [SourcePanel]) ;
/// * la position doit être poussée régulièrement, pas seulement à la
///   fermeture : une application tuée par le système ne rejoue pas son
///   `dispose`.
class PlayerScreen extends ConsumerStatefulWidget {
  const PlayerScreen({
    required this.episodeId,
    this.animeId,
    this.openSources = false,
    this.restart = false,
    super.key,
  });

  final String episodeId;

  /// Absent seulement pour un lien profond direct sur l'épisode : dans ce
  /// cas la progression n'est pas synchronisée, faute d'endpoint
  /// `episode -> anime` dans `openapi.json`.
  final String? animeId;

  /// Ouvre directement le panneau de sources — c'est ce que fait le bouton
  /// « Choisir la source » de la fiche.
  final bool openSources;
  final bool restart;

  @override
  ConsumerState<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends ConsumerState<PlayerScreen> {
  VideoController? _videoController;
  Timer? _progressTimer;
  Timer? _idleTimer;
  bool _opened = false;
  bool _controlsVisible = true;
  int _jumpSeconds = 0;
  bool _doubleTapRight = false;
  Timer? _jumpTimer;
  bool _sourcesOpen = false;
  bool _menuOpen = false;
  bool _buffering = false;

  /// La préparation de l'essaim peut prendre plusieurs secondes.
  bool _preparing = false;
  bool _waitingForFrame = false;

  /// Ce qui a empêché la lecture, le cas échéant. Un lecteur qui échoue en
  /// silence est indiscernable d'un lecteur qui charge.
  String? _playbackError;
  VoidCallback? _retryPlayback;
  VoidCallback? _restartPlayback;
  bool _leaving = false;
  final _cancelled = Completer<void>();
  bool get _active => mounted && !_leaving;
  PlaybackErrorMonitor? _errorMonitor;
  StreamSubscription<Duration>? _checkpointSub;
  StreamSubscription<bool>? _completionSub;
  StreamSubscription<bool>? _playingSub;
  final _watchTime = Stopwatch();
  DateTime? _startedAt;
  DateTime? _completedAt;
  bool get _completed => _completedAt != null;
  Future<void>? _completionWrite;
  bool _dismissed = false;
  bool _declined = false;
  List<ContinueWatchingItem>? _initialRail;
  bool get _canSuggest =>
      _active && _completed && !_dismissed && _session.player.state.playing;
  int _sourceGeneration = 0;
  int _requestedStartAt = 0;
  double? _requestedPosition;
  int _lastPersistedPosition = 0;
  EpisodeSource? _currentSource;
  String? _currentAudioLang;
  bool _manual = false;
  final _verified = <String, List<String>>{};

  /// Les génériques qu'on sait sauter, et celui où l'on se trouve.
  List<SkipSegment> _skips = const [];
  SkipSegment? _skipNow;

  /// Surveillance du tampon.
  ///
  /// mpv peut ouvrir un flux, en lire l'en-tête — d'où une durée affichée —
  /// puis ne plus recevoir un octet : la passerelle a bien préparé le torrent,
  /// mais aucun pair ne sert les morceaux. Rien ne le disait. L'écran restait
  /// noir, commandes visibles, position figée à 0:00, et il était impossible
  /// de distinguer un essaim lent d'une source morte.
  StreamSubscription<bool>? _bufferingSub;
  Timer? _stallTimer;
  bool _stalled = false;

  /// Au-delà, ce n'est plus une mise en mémoire tampon. Assez long pour
  /// laisser passer un remplissage ordinaire sur un essaim clairsemé, assez
  /// court pour ne pas abandonner quelqu'un devant un écran noir muet.
  static const _delaiBlocage = Duration(seconds: 25);

  /// Dépendances capturées au montage.
  ///
  /// `dispose()` enregistre la position — c'est là que se joue la reprise
  /// quand on ferme le lecteur — mais `ref` est inutilisable une fois le
  /// widget démonté : l'appel levait, et **la position n'était jamais
  /// sauvegardée en quittant**. On garde donc les références sous la main
  /// plutôt que de les résoudre trop tard.
  late final SyncRepository _sync;
  late final PlayerSession _session;
  LocalTorrentEngine? _localTorrent;

  /// Dernière position lue pendant que la lecture était vivante. `dispose()`
  /// s'en sert au lieu d'interroger un lecteur peut-être déjà libéré.
  var _checkpoint = PlaybackCheckpoint(0);
  int _lastKnownDuration = 0;

  PlayerFullScreen get _fullScreen => ref.read(_windowProvider);

  @override
  void initState() {
    super.initState();
    _sourcesOpen = widget.openSources;
    _sync = ref.read(syncRepositoryProvider);
    _session = ref.read(playerSessionProvider(widget.episodeId));
    _restartIdleTimer();
  }

  @override
  void dispose() {
    _endPlayback();
    super.dispose();
  }

  void _endPlayback({bool persist = true}) {
    if (_leaving) return;
    if (persist) _persistProgress(completed: false);
    _leaving = true;
    _watchTime.stop();
    unawaited(_completionSub?.cancel());
    unawaited(_playingSub?.cancel());
    _cancelled.complete();
    _errorMonitor?.dispose();
    unawaited(_checkpointSub?.cancel());
    _progressTimer?.cancel();
    _idleTimer?.cancel();
    _jumpTimer?.cancel();
    _stallTimer?.cancel();
    unawaited(_bufferingSub?.cancel());
    _localTorrent?.dispose();
    unawaited(_stopPlayer());
  }

  Future<void> _stopPlayer() async {
    _session.cancelOpening();
    try {
      await _session.player.stop().timeout(const Duration(seconds: 2));
    } catch (_) {
      // L'auto-dispose de la session libère aussi le lecteur natif.
    }
  }

  Future<void> _toggleFullScreen() async {
    if (!_active) return;
    _restartIdleTimer();
    await _fullScreen.toggle();
    if (mounted) setState(() {});
  }

  // ── Synchronisation ───────────────────────────────────────────────────

  void _persistProgress({required bool completed, bool ending = false}) {
    final animeId = widget.animeId;
    if (_leaving ||
        animeId == null ||
        _currentSource == null ||
        _preparing ||
        _playbackError != null) {
      return;
    }

    final session = _session;
    // Le lecteur peut déjà être libéré quand on arrive ici depuis `dispose`.
    // On rafraîchit ce qu'on peut, on retombe sur la dernière valeur connue
    // sinon — une position légèrement datée vaut infiniment mieux qu'aucune.
    try {
      final state = session.player.state;
      _checkpoint.observe(state.position);
      if (state.duration > Duration.zero) {
        _lastKnownDuration = state.duration.inSeconds;
      }
    } catch (_) {
      // On garde le dernier repère confirmé.
    }
    final finishedNow =
        !_completed &&
        (ending || _checkpoint.finished(completed, _lastKnownDuration));
    if (finishedNow) {
      final similar = similarPremiereProvider(animeId);
      if (ref.exists(similar)) ref.invalidate(similar);
      setState(() => _completedAt = DateTime.now().toUtc());
    }
    final position = _checkpoint.seconds;
    final duration = _lastKnownDuration;

    final write = _sync.upsertEpisodeProgress(
      UserEpisodeProgress(
        episodeId: widget.episodeId,
        animeId: animeId,
        progressSeconds: position,
        durationSeconds: duration == 0 ? null : duration,
        isCompleted: _completed,
        completedAt: _completedAt,
        // Les anciennes versions enregistraient aussi le choix automatique.
        preferredReleaseId: _manual ? 'manual:${_currentSource!.id}' : null,
        preferredAudioLang: _manual ? _currentAudioLang : null,
        updatedAt: DateTime.now().toUtc(),
      ),
    );

    if (_completed) _completionWrite = write;
    // Même cumul à chaque sauvegarde, sans les pauses ni les changements de source.
    _sync.pushWatchSession(
      clientSessionId: session.clientSessionId,
      animeId: animeId,
      episodeId: widget.episodeId,
      startedAt: _startedAt!,
      watchedSeconds: _watchTime.elapsed.inSeconds.clamp(0, 43200),
      fromPositionSeconds: _lastPersistedPosition,
      toPositionSeconds: position,
      releaseId: session.currentReleaseId,
    );

    _lastPersistedPosition = position;
  }

  // ── Lecture ───────────────────────────────────────────────────────────

  Future<Result<EpisodeStream, AppFailure>> _prepareSource(
    LocalTorrentEngine? engine,
    EpisodeSource candidate,
    double? position,
  ) async {
    final sources = ref
        .read(episodeSourcesProvider(widget.episodeId))
        .valueOrNull;
    final animeId = widget.animeId;
    Episode? cached;
    if (animeId != null &&
        (sources?.seasonNumber == null || sources?.episodeNumber == null)) {
      // Une ancienne API peut omettre les numéros. Ne pas attendre la fiche.
      final stored = storedDetailProvider(animeId);
      final detail =
          ref.read(animeDetailProvider(animeId)).valueOrNull ??
          ref.read(recentDetailsProvider)[animeId] ??
          (ref.exists(stored) ? ref.read(stored).valueOrNull : null);
      cached = detail?.episodes
          .where((e) => e.id == widget.episodeId)
          .firstOrNull;
    }
    final season = sources?.seasonNumber ?? cached?.seasonNumber;
    final episode = sources?.episodeNumber ?? cached?.episodeNumber;
    Future<Result<EpisodeStream, AppFailure>> prepare([int? fileIndex]) =>
        engine == null || candidate.id.startsWith('api:')
        ? ref
              .read(catalogRepositoryProvider)
              .prepareStream(
                widget.episodeId,
                releaseId: candidate.id,
                position: position,
                fileIndex: fileIndex,
              )
        : engine.prepare(
            candidate.magnetUri,
            position: position,
            season: season,
            episode: episode,
            absolute: sources?.absoluteNumber,
            seasonStart: candidate.seasonBatchStart,
            fileIndex: fileIndex,
          );

    final result = await prepare();
    final error = result.errorOrNull;
    if (!mounted || _leaving || error is! TorrentFileSelectionRequired) {
      return result;
    }
    final index = await showTorrentFileDialog(
      context,
      error.files,
      season: season,
      episode: episode,
    );
    if (!_active) return result;
    if (index == null) {
      _leave();
      return result;
    }
    return prepare(index);
  }

  /// Prépare la source, puis ouvre l'URL HTTP obtenue.
  ///
  /// La préparation n'est pas instantanée : rejoindre l'essaim et récupérer
  /// les métadonnées d'un magnet prend de quelques secondes à une minute sur
  /// une œuvre peu suivie. D'où l'état d'attente explicite — et surtout le
  /// message d'erreur : l'ancienne version passait le magnet directement à
  /// mpv, qui échouait sans rien dire, laissant un écran noir muet.
  Future<void> _openSource(
    EpisodeSource source, {
    int startAt = 0,
    double? position,
    bool manual = false,
    String? manualAudio,
  }) async {
    if (!_active || _preparing) return;
    _sourceGeneration++;
    _skips = const [];
    _skipNow = null;
    if (_completed) _dismissed = true;
    _watchTime.stop();
    unawaited(_completionSub?.cancel());
    unawaited(_playingSub?.cancel());
    _requestedStartAt = startAt;
    _requestedPosition = position;
    _retryPlayback = () => unawaited(
      _openSource(
        source,
        startAt: startAt,
        position: position,
        manual: manual,
        manualAudio: manualAudio,
      ),
    );
    _restartPlayback = startAt > 0
        ? () => unawaited(
            _openSource(source, manual: manual, manualAudio: manualAudio),
          )
        : null;
    _errorMonitor?.dispose();
    unawaited(_checkpointSub?.cancel());
    _stallTimer?.cancel();
    setState(() {
      _preparing = true;
      _waitingForFrame = false;
      _stalled = false;
      _playbackError = null;
    });

    final local = _localTorrent ??= ref.read(localTorrentFactoryProvider)();
    final session = _session;
    final versions = ref
        .read(episodeSourcesProvider(widget.episodeId))
        .requireValue;
    EpisodeSource? playing;
    String? playingAudio;
    var awaitingResume = false;
    final playback = Stopwatch()..start();
    final failure = await tryPlaybackSources(
      versions.candidates,
      verified: _verified,
      manual: manual ? source : null,
      manualAudio: manualAudio,
      wantedAudio: versions.preferDub ? 'fr' : 'ja',
      open: (candidate, language) async {
        if (!_active) return const AppFailure(code: 'cancelled', message: '');
        if (_waitingForFrame) setState(() => _waitingForFrame = false);
        final attempt = Stopwatch()..start();
        final result = await _prepareSource(local, candidate, position);
        if (!_active) return const AppFailure(code: 'cancelled', message: '');
        final stream = result.valueOrNull;
        if (stream != null) setState(() => _waitingForFrame = true);
        final preparationMs = attempt.elapsedMilliseconds;
        if (stream != null &&
            _videoController == null &&
            session.player.platform != null) {
          setState(() => _videoController = VideoController(session.player));
          // Monter la texture avant de demander la première image à mpv.
          await WidgetsBinding.instance.endOfFrame;
          if (!_active) return const AppFailure(code: 'cancelled', message: '');
        }
        final error = stream == null
            ? result.errorOrNull ?? sourceUnavailable
            : await _waitForPlayback(stream.url, startAt, candidate, language);
        if (local != null) {
          debugPrint(
            'Lecture : préparation ${preparationMs}ms, '
            '${error == null ? 'première image' : 'échec'} à ${playback.elapsedMilliseconds}ms',
          );
        }
        if (error != null) {
          if (stream != null && error == sourceUnavailable) {
            awaitingResume = startAt > 0;
          }
          return error;
        }
        playing = candidate;
        playingAudio = language;
        return null;
      },
    );

    if (!_active) return;
    final selected = playing;
    if (selected == null) {
      local?.dispose();
      _localTorrent = null;
      setState(() {
        _preparing = false;
        _playbackError =
            awaitingResume && failure?.code == sourceUnavailable.code
            ? 'Aucune image confirmée à la position demandée. Votre position enregistrée est conservée.'
            : failure?.message ?? sourceUnavailable.message;
      });
      return;
    }

    session.markPlaying(selected.id);
    _startedAt ??= DateTime.now().toUtc();
    _playingSub = session.player.stream.playing.listen((_) {
      _updateClock();
      if (_active && _mobile) _restartIdleTimer();
      if (_active && _completed && !_dismissed) setState(() {});
    });
    _completionSub = session.player.stream.completed.listen((finished) {
      if (finished && _active && !_preparing) {
        _watchTime.stop();
        _persistProgress(completed: true);
        if (_checkpoint.finished(true, _lastKnownDuration)) {
          unawaited(_finishAndGo('/home', persisted: true));
        }
      }
    });
    _checkpoint = PlaybackCheckpoint(startAt)
      ..observe(session.player.state.position);
    _lastKnownDuration = session.player.state.duration.inSeconds;
    _checkpointSub = session.player.stream.position.listen((position) {
      if (position > Duration.zero && _active && _playbackError == null) {
        _checkpoint.observe(position);
        final duration = session.player.state.duration.inSeconds;
        if (duration > 0) _lastKnownDuration = duration;
        _updateSegment(position);
      }
    });
    _errorMonitor = PlaybackErrorMonitor(
      session.player,
      onInterrupted: () {
        if (!_active || _preparing || _playbackError != null) return;
        _requestedStartAt = _checkpoint.seconds;
        _requestedPosition = _lastKnownDuration > 0
            ? (_requestedStartAt / _lastKnownDuration).clamp(0, 1)
            : null;
        _retryPlayback = () => unawaited(
          _openSource(
            selected,
            startAt: _requestedStartAt,
            position: _requestedPosition,
            manual: _manual,
            manualAudio: _manual ? _currentAudioLang : null,
          ),
        );
        _restartPlayback = null;
        _watchTime.stop();
        _stallTimer?.cancel();
        _persistProgress(completed: false);
        setState(() {
          _playbackError = 'La source ne fournit plus de vidéo.';
          _currentSource = null;
          _stalled = false;
        });
        unawaited(_stopPlayer());
      },
    );
    setState(() {
      _preparing = false;
      _currentSource = selected;
      _currentAudioLang = playingAudio;
      _manual =
          manual &&
          selected.id == source.id &&
          (manualAudio == null || manualAudio == playingAudio);
      _buffering = false;
    });
    _updateClock();
    _restartIdleTimer();
    _progressTimer ??= Timer.periodic(
      const Duration(seconds: 15),
      (_) => _persistProgress(completed: false),
    );

    // Un flux qui s'ouvre sans jamais rien livrer reste « en tampon »
    // indéfiniment : c'est le seul signal qui distingue une source morte d'une
    // lecture qui démarre. On arme un délai à chaque entrée en tampon, on le
    // désarme à chaque sortie — un remplissage normal ne déclenche donc rien.
    _bufferingSub ??= session.player.stream.buffering.listen((enTampon) {
      _stallTimer?.cancel();
      if (!_active || _preparing || _playbackError != null) return;
      if (_buffering != enTampon) setState(() => _buffering = enTampon);
      _updateClock();
      if (!enTampon) {
        if (_stalled && mounted) setState(() => _stalled = false);
        return;
      }
      _stallTimer = Timer(_delaiBlocage, () {
        if (mounted) setState(() => _stalled = true);
      });
    });

    unawaited(_loadSkips(session, _sourceGeneration));
  }

  void _updateClock() {
    if (_active &&
        !_preparing &&
        !_buffering &&
        _currentSource != null &&
        _session.player.state.playing &&
        !_session.player.state.completed) {
      _watchTime.start();
    } else {
      _watchTime.stop();
    }
  }

  Future<AppFailure?> _waitForPlayback(
    String url,
    int startAt,
    EpisodeSource candidate,
    String? language,
  ) async {
    var playing = false;
    AppFailure? failure;
    final player = _session.player;
    try {
      await player.stop().timeout(const Duration(seconds: 2));
      if (!_active) return const AppFailure(code: 'cancelled', message: '');
      playing = await waitForPlaybackStart(
        player,
        startAt: startAt,
        cancelled: _cancelled.future,
        open: () async {
          try {
            // À figer avant la première image, jamais à partir des écritures
            // de progression de cette séance, même si la source change.
            if (widget.animeId != null) {
              _initialRail ??= List.unmodifiable(
                ref.read(nextEpisodesProvider).asData?.value ?? const [],
              );
            }
            await _session.open(
              url,
              startAt: startAt,
              language: language,
              advertised: candidate.audioLangs,
            );
          } on AppFailure catch (error) {
            failure = error;
            rethrow;
          }
        },
      );
      if (_active &&
          language != null &&
          (playing || failure == incompatibleTracks)) {
        _verified[candidate.id] = _session.availableAudio;
      }
      return playing ? null : failure ?? sourceUnavailable;
    } catch (_) {
      return sourceUnavailable;
    } finally {
      if (_active && !playing) await _stopPlayer();
    }
  }

  /// Les bornes des génériques : le fichier d'abord, le serveur ensuite.
  ///
  /// Les chapitres du fichier décrivent **ce montage** ; les bornes d'AniSkip
  /// décrivent l'épisode en général. Quand les deux existent, les premières
  /// sont plus justes — d'où l'ordre, et non l'inverse.
  Future<void> _loadSkips(PlayerSession session, int generation) async {
    final duree = session.player.state.duration;
    final segments = segmentsFromChapters(await session.chapters(), duree);

    if (!_active || generation != _sourceGeneration) return;
    _skips = segments;
    _updateSegment(session.player.state.position);
    if (!segments.any((s) => s.kind == 'ed')) {
      final result = await ref
          .read(catalogRepositoryProvider)
          .getEpisodeSkips(widget.episodeId, releaseId: _currentSource?.id);
      if (!_active || generation != _sourceGeneration) return;
      _skips = [
        ...segments,
        ...?result.valueOrNull?.where(
          (s) => !segments.any((local) => local.kind == s.kind),
        ),
      ];
      _updateSegment(session.player.state.position);
    }
  }

  void _updateSegment(Duration position) {
    // Revoir une scène coupe l'enchaînement, sans effacer le statut vu.
    if (_completed && !_dismissed) {
      final ending = _skips.where((s) => s.kind == 'ed').firstOrNull;
      final boundary =
          ending?.start ?? Duration(seconds: _lastKnownDuration - 2);
      if (position < boundary) setState(() => _dismissed = true);
    }
    final segment = segmentAt(_skips, position);
    if (segment == _skipNow) return;
    setState(() => _skipNow = segment);
    if (!_completed && segment?.kind == 'ed') {
      _persistProgress(completed: false, ending: true);
    }
  }

  /// Saute le générique en cours, s'il y en a un. Lié à la touche « S ».
  void _skipCurrentSegment() {
    final segment = _skipNow;
    if (segment == null) return;
    final player = ref.read(playerSessionProvider(widget.episodeId)).player;
    player.seek(segment.targetIn(player.state.duration));
    setState(() => _skipNow = null);
  }

  void _onSourcesLoaded(
    EpisodeSources sources,
    int startAt,
    int? durationSeconds,
    String? lang,
    String? releaseId,
  ) {
    if (_opened) return;
    final recommended = sources.defaultSource;
    if (recommended == null) return;
    final manual = sources.candidates
        .where(
          (candidate) =>
              'manual:${candidate.id}' == releaseId &&
              (lang == null || candidate.audioLangs.contains(lang)),
        )
        .firstOrNull;
    _opened = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(
        _openSource(
          manual ?? recommended,
          startAt: startAt,
          position:
              (durationSeconds != null && durationSeconds > 0 && startAt > 0)
              ? (startAt / durationSeconds).clamp(0.0, 1.0)
              : null,
          manual: manual != null,
          manualAudio: manual == null ? null : lang,
        ),
      );
    });
  }

  Future<void> _switchToSource(EpisodeSource target, {String? language}) async {
    if (!_active || _preparing) return;
    final wasPlaying = _currentSource != null;
    _persistProgress(completed: false);
    final position = wasPlaying ? _checkpoint.seconds : _requestedStartAt;
    final duree = _lastKnownDuration;
    final fraction = !wasPlaying
        ? _requestedPosition
        : (duree > 0 && position > 0
              ? (position / duree).clamp(0.0, 1.0)
              : null);
    setState(() {
      _sourcesOpen = false;
      _currentSource = null;
    });
    // Arrêter l'ancienne version avant la préparation, qui peut échouer
    // sans jamais atteindre l'ouverture du média suivant.
    if (wasPlaying) unawaited(_stopPlayer());
    await _openSource(
      target,
      startAt: position,
      position: fraction,
      manual: true,
      manualAudio:
          language ??
          (_manual && target.audioLangs.contains(_currentAudioLang)
              ? _currentAudioLang
              : null),
    );
  }

  /// Changement de langue exigeant une **autre** release : on prévient avant
  /// de lancer plusieurs centaines de mégaoctets, et on annonce que la
  /// reprise se fera à la même seconde.
  Future<void> _confirmLanguageSwitch(
    EpisodeSources sources,
    String lang,
  ) async {
    final target = playbackVersions(
      sources.candidates,
      preferDub: lang == 'fr',
      verified: _verified,
    ).where((row) => row.$2 == lang).firstOrNull?.$1;
    if (target == null) return;
    final p = context.palette;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        backgroundColor: p.surfaceHigh,
        shape: const RoundedRectangleBorder(borderRadius: Radii.rLg),
        title: Text(
          'Passer en ${versionLabel(lang)} ?',
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Text(
            'Cette langue n\'existe pas dans le fichier en cours. '
            'Nyanim doit télécharger une autre version '
            '(${(target.sizeBytes / 1e9).toStringAsFixed(1)} Go, '
            '${target.seeders} pairs). '
            'La lecture reprendra exactement à la même seconde.',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        ),
        actionsPadding: const EdgeInsets.all(Space.md),
        actions: [
          ClayButton(
            label: 'Annuler',
            variant: ClayVariant.ghost,
            onPressed: () => Navigator.pop(context, false),
          ),
          ClayButton(
            label: 'Changer de version',
            wrapLabel: true,
            icon: Icons.download_rounded,
            variant: ClayVariant.primary,
            onPressed: () => Navigator.pop(context, true),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted || _preparing) return;
    await _switchToSource(target, language: lang);
  }

  Future<void> _switchInlineAudio(String lang) async {
    final source = _currentSource;
    if (source == null || _preparing) return;
    try {
      if (await _session.switchInlineAudioTrack(lang)) {
        if (_active && _currentSource == source) {
          setState(() {
            _manual = true;
            _currentAudioLang = lang;
          });
        }
        return;
      }
    } on Exception {
      // Reprendre le classement si la piste n'est plus accessible.
    }
    if (_active && _currentSource == source) {
      await _switchToSource(source, language: lang);
    }
  }

  // ── Commandes ─────────────────────────────────────────────────────────

  /// Les commandes s'effacent après trois secondes d'inactivité, mais jamais
  /// tant que le panneau de sources est ouvert : masquer une liste qu'on est
  /// en train de lire serait absurde.
  void _restartIdleTimer() {
    _idleTimer?.cancel();
    if (!_controlsVisible) setState(() => _controlsVisible = true);
    _idleTimer = Timer(const Duration(seconds: 3), () {
      if (!_active ||
          _sourcesOpen ||
          _menuOpen ||
          (_mobile &&
              _currentSource != null &&
              !_session.player.state.playing) ||
          MediaQuery.accessibleNavigationOf(context)) {
        return;
      }
      setState(() => _controlsVisible = false);
    });
  }

  /// Montre l'habillage s'il est masqué, le masque s'il est visible.
  void _toggleControls() {
    _idleTimer?.cancel();
    setState(() => _controlsVisible = !_controlsVisible);
    if (_controlsVisible) _restartIdleTimer();
  }

  void _jump(int seconds) {
    if (!_active || _currentSource == null || _preparing) return;
    final player = _session.player;
    final state = player.state;
    final target = state.position + Duration(seconds: seconds);
    unawaited(
      _checkpoint.seek(
        player,
        state.duration > Duration.zero && target > state.duration
            ? state.duration
            : target,
      ),
    );
    setState(() => _jumpSeconds = seconds);
    _jumpTimer?.cancel();
    _jumpTimer = Timer(const Duration(milliseconds: 650), () {
      if (_active) setState(() => _jumpSeconds = 0);
    });
  }

  void _closeSources() {
    setState(() => _sourcesOpen = false);
    _restartIdleTimer();
  }

  void _leave() {
    if (_leaving) return;
    if (_completed) {
      unawaited(_finishAndGo('/home'));
      return;
    }
    _endPlayback();
    final animeId = widget.animeId;
    if (context.canPop()) {
      context.pop();
    } else {
      context.go(animeId == null ? '/home' : '/catalog/$animeId');
    }
  }

  Future<void> _finishAndGo(String route, {bool persisted = false}) async {
    if (!_active) return;
    _endPlayback(persist: !persisted);
    try {
      await _completionWrite;
    } finally {
      if (mounted) {
        if (route == '/home' && ref.exists(homeRefreshProvider)) {
          ref.invalidate(homeRefreshProvider);
        }
        context.go(route);
      }
    }
  }

  void _playPremiere(PlaybackSuggestion next) {
    if (!_active ||
        !_canSuggest ||
        (_declined && next.kind != SuggestionKind.similar) ||
        _sourcesOpen ||
        _menuOpen ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    unawaited(
      _finishAndGo('/player/${next.episodeId}?animeId=${next.card.id}'),
    );
  }

  void _changeEpisode(Episode target) {
    if (!_active) return;
    _endPlayback();
    // Remplacer seulement la page du lecteur pour conserver la fiche (ou
    // l'écran d'origine) sous le geste de retour, même après plusieurs sauts.
    context.replace('/player/${target.id}?animeId=${widget.animeId}');
  }

  Future<void> _showEpisodes(List<Episode> episodes, int current) async {
    setState(() => _menuOpen = true);
    final episode = await showModalBottomSheet<Episode>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: context.palette.surfaceHigh,
      builder: (context) => FractionallySizedBox(
        heightFactor: .85,
        child: SafeArea(
          child: Column(
            children: [
              Row(
                children: [
                  const SizedBox(width: Space.md),
                  Expanded(
                    child: Text(
                      'Épisodes',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Fermer',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              Expanded(
                child: ListView.builder(
                  itemCount: episodes.length,
                  itemBuilder: (context, i) {
                    final episode = episodes[i];
                    final title = episode.titleFr ?? episode.title;
                    return ListTile(
                      selected: i == current,
                      title: Text(
                        'S${episode.seasonNumber} · Épisode ${episode.episodeNumber}',
                      ),
                      subtitle: title == null
                          ? null
                          : Text(
                              title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                      trailing: i == current
                          ? const Icon(Icons.equalizer_rounded)
                          : null,
                      onTap: () => Navigator.pop(context, episode),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (!_active) return;
    setState(() => _menuOpen = false);
    if (episode != null && episode.id != widget.episodeId) {
      _changeEpisode(episode);
    } else {
      _restartIdleTimer();
    }
  }

  /// Les touches du lecteur.
  ///
  /// `KeyRepeatEvent` compte autant que `KeyDownEvent` : sans lui, maintenir
  /// une flèche enfoncée ne fait qu'un seul saut de dix secondes, et il faut
  /// marteler la touche pour traverser un générique.
  ///
  /// Le jeu suit ce que font les lecteurs vidéo depuis vingt ans — espace,
  /// flèches, F, M — plutôt qu'un jeu inventé : une touche qu'il faut
  /// apprendre est une touche qu'on n'utilise pas.
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (_leaving) return KeyEventResult.handled;
    if (_currentSource == null || _preparing || _playbackError != null) {
      if (event.logicalKey != LogicalKeyboardKey.escape) {
        return KeyEventResult.ignored;
      }
      if (event is KeyDownEvent) {
        if (_sourcesOpen && _playbackError != null) {
          setState(() => _sourcesOpen = false);
        } else {
          _leave();
        }
      }
      return KeyEventResult.handled;
    }
    final player = ref.read(playerSessionProvider(widget.episodeId)).player;
    _restartIdleTimer();

    final ampleur = HardwareKeyboard.instance.isShiftPressed
        ? const Duration(minutes: 1)
        : const Duration(seconds: 10);

    void deplacer(Duration delta) {
      final cible = player.state.position + delta;
      final duree = player.state.duration;
      _checkpoint.seek(
        player,
        cible < Duration.zero
            ? Duration.zero
            : (duree > Duration.zero && cible > duree ? duree : cible),
      );
    }

    void volume(double delta) {
      player.setVolume((player.state.volume + delta).clamp(0.0, 100.0));
    }

    switch (event.logicalKey) {
      case LogicalKeyboardKey.space:
      case LogicalKeyboardKey.keyK:
        player.playOrPause();
      case LogicalKeyboardKey.arrowLeft:
      case LogicalKeyboardKey.keyJ:
        deplacer(-ampleur);
      case LogicalKeyboardKey.arrowRight:
      case LogicalKeyboardKey.keyL:
        deplacer(ampleur);
      case LogicalKeyboardKey.arrowUp:
        volume(10);
      case LogicalKeyboardKey.arrowDown:
        volume(-10);
      case LogicalKeyboardKey.keyM:
        player.setVolume(player.state.volume > 0 ? 0 : 100);
      case LogicalKeyboardKey.keyF:
        unawaited(_toggleFullScreen());
      case LogicalKeyboardKey.keyS:
        _skipCurrentSegment();
      case LogicalKeyboardKey.escape:
        // Échap sort d'abord du plein écran : c'est le geste attendu, et
        // quitter la lecture au premier appui surprendrait.
        if (_sourcesOpen) {
          setState(() => _sourcesOpen = false);
        } else if (!_completed && _fullScreen.isFullScreen) {
          unawaited(_toggleFullScreen());
        } else {
          _leave();
        }
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  // ── Rendu ─────────────────────────────────────────────────────────────

  PlaybackSuggestion? _suggestion(
    String id,
    PlaybackSuggestion? next,
    List<ContinueWatchingItem> rail,
  ) {
    if (!_declined) {
      if (next != null) return next;
      final title = followingTitle(
        _initialRail ?? const [],
        rail,
        id,
        widget.episodeId,
      );
      if (title != null) {
        return (
          card: title.toCard(),
          episodeId: title.episodeId,
          label: title.label,
          kind: SuggestionKind.rail,
        );
      }
    }
    final similar = ref.watch(similarPremiereProvider(id)).asData?.value;
    if (similar == null) return null;
    return (
      card: similar.card,
      episodeId: similar.episodeId,
      label: similar.card.isMovie ? 'Film' : 'Épisode 1',
      kind: SuggestionKind.similar,
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_completed && !(_sourcesOpen && _opened) && context.canPop(),
    onPopInvokedWithResult: (didPop, _) {
      if (didPop) {
        _endPlayback();
      } else if (_sourcesOpen && _opened) {
        _closeSources();
      } else {
        _leave();
      }
    },
    child: _buildPlayer(context),
  );

  Widget _buildPlayer(BuildContext context) {
    final p = context.palette;
    final window = ref.watch(_windowProvider);
    final phone = _mobile && isPhoneSize(MediaQuery.sizeOf(context));
    final sourcesAsync = ref.watch(episodeSourcesProvider(widget.episodeId));
    final progressAsync = ref.watch(episodeProgressProvider(widget.episodeId));
    final session = ref.watch(playerSessionProvider(widget.episodeId));

    final animeId = widget.animeId;
    final rail = animeId == null
        ? const <ContinueWatchingItem>[]
        : ref.watch(nextEpisodesProvider).asData?.value ??
              const <ContinueWatchingItem>[];
    final detail = animeId == null
        ? null
        : ref.watch(animeDetailProvider(animeId)).valueOrNull;
    final episodes = [...?detail?.episodes]
      ..sort((a, b) {
        final season = a.seasonNumber.compareTo(b.seasonNumber);
        return season == 0
            ? a.episodeNumber.compareTo(b.episodeNumber)
            : season;
      });
    final index = episodes.indexWhere((e) => e.id == widget.episodeId);
    final episode = index < 0 ? null : episodes[index];
    final suggest = _currentSource != null && !_dismissed && _active;
    final next = suggest && !_declined && detail != null && episode != null
        ? ref.watch(nextEpisodeProvider((detail, episode)))
        : null;
    final premiere = suggest && animeId != null
        ? _suggestion(animeId, next, rail)
        : null;
    final autoplay =
        premiere != null &&
        premiere.kind != SuggestionKind.similar &&
        ref.watch(autoplayProvider).asData?.value == true;
    final episodeTitle = episode?.titleFr ?? episode?.title;
    final cachedTitle = animeId != null && publicWork(animeId)
        ? ref.watch(cachedCardProvider(animeId)).valueOrNull?.titleFr
        : null;

    return Scaffold(
      backgroundColor: p.voidBg,
      body: Focus(
        autofocus: true,
        onKeyEvent: _onKey,
        child: MouseRegion(
          onHover: (_) => _restartIdleTimer(),
          cursor: _controlsVisible || _currentSource == null || _preparing
              ? SystemMouseCursors.basic
              : SystemMouseCursors.none,
          child: sourcesAsync.when(
            skipLoadingOnRefresh: false,
            loading: () => PlayerLoader(
              onCancel: _leave,
              title: 'Recherche des sources…',
              message: 'Sélection de la meilleure version disponible.',
            ),
            error: (error, _) {
              final failure = error is AppFailure ? error : null;
              final missing =
                  failure?.code == 'no_episode_sources' ||
                  (failure?.statusCode == 404 &&
                      failure?.message ==
                          'Aucune source disponible pour cet épisode.');
              final pending = failure?.code == 'episode_source_search_pending';
              return _PlayerMessage(
                icon: missing
                    ? Icons.cloud_off_rounded
                    : pending
                    ? Icons.hourglass_top_rounded
                    : Icons.error_outline_rounded,
                title: pending
                    ? 'La recherche continue'
                    : missing
                    ? 'Aucune source trouvée pour le moment'
                    : 'Recherche de sources impossible',
                message: pending
                    ? 'Le serveur poursuit la recherche. Réessayez dans un instant.'
                    : failure?.message ??
                          'Le catalogue n’a pas pu être chargé.',
                onRetry: () =>
                    ref.invalidate(episodeSourcesProvider(widget.episodeId)),
                onBack: _leave,
              );
            },
            data: (sources) {
              if (sources.defaultSource == null) {
                return _PlayerMessage(
                  icon: Icons.cloud_off_rounded,
                  title: 'Aucune version française disponible',
                  message: 'Les sources actives ne proposent ni VOSTFR ni VF pour cet épisode.',
                  onRetry: () =>
                      ref.invalidate(episodeSourcesProvider(widget.episodeId)),
                  onBack: _leave,
                );
              }

              if (!_opened &&
                  progressAsync.isLoading &&
                  !progressAsync.hasValue) {
                return PlayerLoader(
                  onCancel: _leave,
                  title: 'Reprise de la lecture…',
                  message: 'Nyanim retrouve la dernière position enregistrée.',
                );
              }
              final progression = progressAsync.valueOrNull;
              final storedPosition =
                  progression == null ||
                      progression.isCompleted ||
                      progression.isDeleted
                  ? 0
                  : progression.progressSeconds;
              final duration = progression?.durationSeconds;
              if (!_opened && progressAsync.hasError && !widget.restart) {
                return _PlayerMessage(
                  icon: Icons.history_rounded,
                  title: 'Position de reprise indisponible',
                  message: 'La dernière position n’a pas pu être lue sur cet appareil.',
                  onRetry: () =>
                      ref.invalidate(episodeProgressProvider(widget.episodeId)),
                  onBack: _leave,
                );
              }
              final startAt = playbackStartSeconds(
                storedPosition,
                duration,
                restart: widget.restart,
              );
              if (!_opened && widget.openSources) {
                return SafeArea(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: SourcePanel(
                      sources: sources,
                      currentSourceId: null,
                      onClose: _leave,
                      onSelectSource: (source, {language}) {
                        if (_opened || !_active) return;
                        _opened = true;
                        _sourcesOpen = false;
                        unawaited(
                          _openSource(
                            source,
                            manual: true,
                            manualAudio: language,
                            startAt: startAt,
                            position:
                                duration != null && duration > 0 && startAt > 0
                                ? (startAt / duration).clamp(0, 1)
                                : null,
                          ),
                        );
                      },
                    ),
                  ),
                );
              }
              _onSourcesLoaded(
                sources,
                startAt,
                progression?.durationSeconds,
                progression?.preferredAudioLang,
                progression?.preferredReleaseId,
              );
              final controller = _videoController;

              // Un échec de lecture doit se dire. Tant que le magnet partait
              // vers mpv, qui ne sait pas le lire, l'écran restait sur
              // « Connexion au swarm… » indéfiniment : impossible de
              // distinguer un essaim lent d'une lecture qui ne viendra jamais.
              return Stack(
                fit: StackFit.expand,
                children: [
                  if (controller != null || _currentSource != null)
                    Semantics(
                      button: phone,
                      label: !phone
                          ? null
                          : _controlsVisible
                          ? 'Masquer les commandes'
                          : 'Afficher les commandes',
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        // Un clic sur l'image **montre ou masque** l'habillage.
                        // Il mettait la lecture en pause : sur un écran où l'on
                        // clique pour révéler la barre de progression, c'est le
                        // geste le plus fréquent qui interrompait le film.
                        onTap: _toggleControls,
                        // Le double-clic bureau reste associé au plein écran.
                        onDoubleTapDown: phone
                            ? (d) {
                                _doubleTapRight =
                                    d.localPosition.dx >=
                                    MediaQuery.sizeOf(context).width / 2;
                              }
                            : null,
                        onDoubleTap: phone
                            ? () => _jump(_doubleTapRight ? 10 : -10)
                            : () => unawaited(_toggleFullScreen()),
                        child: controller == null
                            ? null
                            : Video(
                                controller: controller,
                                controls: NoVideoControls,
                                fill: p.voidBg,
                                // Les sous-titres sont dessinés par libass à
                                // l'intérieur de l'image (voir [PlayerSession]).
                                // Laisser en plus la vue Flutter active afficherait
                                // la même réplique deux fois, l'une par-dessus
                                // l'autre.
                                subtitleViewConfiguration:
                                    const SubtitleViewConfiguration(
                                      visible: false,
                                    ),
                              ),
                      ),
                    ),
                  if (_buffering &&
                      !_preparing &&
                      _currentSource != null &&
                      !_stalled)
                    IgnorePointer(
                      child: Center(
                        child: Semantics(
                          label: 'Mise en mémoire tampon',
                          child: const WaitingCat(width: 64),
                        ),
                      ),
                    ),
                  if (_currentSource != null && !_preparing)
                    PlayerControls(
                      mobile: phone,
                      skipLabel: _skipNow?.label,
                      onSkip: _skipCurrentSegment,
                      language: _currentAudioLang == null
                          ? null
                          : versionLabel(_currentAudioLang!),
                      onJump: _jump,
                      onEpisodes: episodes.length < 2
                          ? null
                          : () => _showEpisodes(episodes, index),
                      onInteraction: _restartIdleTimer,
                      player: session.player,
                      onSeek: (target) =>
                          _checkpoint.seek(session.player, target),
                      title:
                          cachedTitle ??
                          detail?.titleFr ??
                          detail?.titleRomaji ??
                          detail?.canonicalTitle ??
                          'Lecture',
                      subtitle: episode == null
                          ? 'Épisode'
                          : 'S${episode.seasonNumber.toString().padLeft(2, '0')}'
                                ' É${episode.episodeNumber.toString().padLeft(2, '0')}'
                                '${episodeTitle == null ? '' : ' · $episodeTitle'}',
                      visible: _controlsVisible && !_sourcesOpen,
                      onMenuChanged: (open) {
                        if (_active) setState(() => _menuOpen = open);
                        if (!open && _active) _restartIdleTimer();
                      },
                      onPrevious: index > 0
                          ? () => _changeEpisode(episodes[index - 1])
                          : null,
                      onNext: index >= 0 && index + 1 < episodes.length
                          ? () => _changeEpisode(episodes[index + 1])
                          : null,
                      onBack: _leave,
                      onToggleSources: () {
                        setState(() => _sourcesOpen = !_sourcesOpen);
                        _restartIdleTimer();
                      },
                      fullScreen: window.isFullScreen,
                      onToggleFullScreen: _toggleFullScreen,
                    ),
                  if (phone && _jumpSeconds != 0)
                    IgnorePointer(
                      child: Align(
                        alignment: Alignment(
                          _jumpSeconds > 0 ? .65 : -.65,
                          -.36,
                        ),
                        child: Semantics(
                          liveRegion: true,
                          child: Chip(
                            label: Text(_jumpSeconds > 0 ? '+10 s' : '−10 s'),
                          ),
                        ),
                      ),
                    ),
                  if (_currentSource != null &&
                      !_sourcesOpen &&
                      !_menuOpen &&
                      !_preparing &&
                      (_skipNow != null && !(phone && _controlsVisible) ||
                          _canSuggest && premiere != null))
                    Positioned.fill(
                      child: SafeArea(
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(
                            12,
                            _controlsVisible ? 58 : 12,
                            12,
                            _controlsVisible
                                ? (phone &&
                                          MediaQuery.orientationOf(context) ==
                                              Orientation.portrait
                                      ? 146
                                      : 110)
                                : 16,
                          ),
                          child: Align(
                            alignment: Alignment.bottomRight,
                            child: SingleChildScrollView(
                              reverse: true,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (_skipNow != null &&
                                      !(phone && _controlsVisible))
                                    _SkipButton(
                                      mobile: phone,
                                      label: _skipNow!.label,
                                      onPressed: _skipCurrentSegment,
                                    ),
                                  if (_canSuggest && premiere != null)
                                    Padding(
                                      padding: const EdgeInsets.only(
                                        top: Space.sm,
                                      ),
                                      child: PremiereCard(
                                        key: ValueKey((
                                          premiere.episodeId,
                                          premiere.kind,
                                          autoplay,
                                        )),
                                        suggestion: premiere,
                                        autoplay: autoplay,
                                        onPlay: () => _playPremiere(premiere),
                                        onCancel: () => setState(() {
                                          if (premiere.kind ==
                                              SuggestionKind.similar) {
                                            _dismissed = true;
                                          } else {
                                            _declined = true;
                                          }
                                        }),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (_playbackError case final error?)
                    _PlayerMessage(
                      icon: Icons.error_outline_rounded,
                      title: 'Lecture impossible',
                      message: error,
                      retryLabel: _requestedStartAt > 0
                          ? 'Réessayer à ${formatDuration(Duration(seconds: _requestedStartAt))}'
                          : 'Réessayer',
                      onRetry: _retryPlayback,
                      onRestart: _restartPlayback,
                      onChooseSource: sources.totalSources > 1
                          ? () => setState(() => _sourcesOpen = true)
                          : null,
                      onBack: _leave,
                    ),
                  if (!_preparing && _sourcesOpen && phone)
                    ModalBarrier(
                      color: Colors.black54,
                      onDismiss: _closeSources,
                      semanticsLabel: 'Fermer les sources',
                    ),
                  if (!_preparing &&
                      (_currentSource != null || _playbackError != null))
                    AnimatedPositioned(
                      duration: MediaQuery.disableAnimationsOf(context)
                          ? Duration.zero
                          : Motion.base,
                      curve: Motion.emphasized,
                      top: 0,
                      bottom: 0,
                      right: _sourcesOpen ? 0 : -440,
                      width: MediaQuery.sizeOf(context).width.clamp(0, 420),
                      child: ExcludeFocus(
                        excluding: !_sourcesOpen,
                        child: SourcePanel(
                          sources: sources,
                          currentSourceId: _currentSource?.id,
                          currentAudioLang: _currentAudioLang,
                          verified: _verified,
                          onClose: _closeSources,
                          onSelectSource: _switchToSource,
                          onInlineAudioSwitch: _currentSource != null
                              ? _switchInlineAudio
                              : null,
                          onLanguageRequiringSwitch: (lang) =>
                              _confirmLanguageSwitch(sources, lang),
                        ),
                      ),
                    ),
                  if (_playbackError == null &&
                      (_preparing || _currentSource == null))
                    PlayerLoader(
                      title: _waitingForFrame
                          ? 'Démarrage de la vidéo…'
                          : 'Préparation de la vidéo…',
                      message: !_waitingForFrame
                          ? 'Connexion à la source.'
                          : _requestedStartAt > 0
                          ? 'Reprise à ${formatDuration(Duration(seconds: _requestedStartAt))}.'
                          : 'En attente de la première image.',
                      onCancel: _leave,
                    ),
                  // En dernier dans la pile, donc au-dessus de tout : placée
                  // plus haut, elle se serait cachée derrière la vidéo qu'elle
                  // est précisément là pour expliquer.
                  if (_stalled && !_sourcesOpen)
                    Positioned(
                      top: Space.xxl + MediaQuery.paddingOf(context).top,
                      left: Space.xl,
                      right: Space.xl,
                      child: Center(
                        child: ClaySurface(
                          depth: Depth.floating,
                          borderRadius: Radii.rMd,
                          padding: const EdgeInsets.symmetric(
                            horizontal: Space.md,
                            vertical: Space.sm,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.cloud_off_rounded,
                                size: 18,
                                color: p.textMid,
                              ),
                              const SizedBox(width: Space.sm),
                              Flexible(
                                child: Text(
                                  'Aucune donnée ne descend depuis 25 s. '
                                  'L\'essaim ne répond peut-être plus — '
                                  'essayez une autre source.',
                                  style: Theme.of(context)
                                      .textTheme
                                      .labelMedium,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// Écran d'échec du lecteur.
///
/// L'attente, elle, a désormais son propre écran ([PlayerLoader]) : ce sont
/// deux situations différentes, et les traiter avec le même widget faisait
/// ressembler une panne à un chargement.
class _PlayerMessage extends StatelessWidget {
  const _PlayerMessage({
    required this.icon,
    required this.title,
    required this.message,
    this.onRetry,
    this.retryLabel = 'Réessayer',
    this.onRestart,
    this.onChooseSource,
    this.onBack,
  });

  final IconData icon;
  final String title;
  final String message;
  final VoidCallback? onRetry;
  final String retryLabel;
  final VoidCallback? onRestart;
  final VoidCallback? onChooseSource;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;

    return SafeArea(
      child: Center(
        child: SingleChildScrollView(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: ClaySurface(
              depth: Depth.floating,
              color: p.surface,
              borderRadius: Radii.rLg,
              padding: const EdgeInsets.all(Space.xl),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 34, color: p.textLow),
                  const SizedBox(height: Space.lg),
                  Text(
                    title,
                    style: Theme.of(context).textTheme.headlineSmall,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: Space.xs),
                  Text(
                    message,
                    style: Theme.of(context).textTheme.bodyMedium,
                    textAlign: TextAlign.center,
                  ),
                  if (onRetry != null) ...[
                    const SizedBox(height: Space.lg),
                    ClayButton(
                      label: retryLabel,
                      wrapLabel: true,
                      variant: ClayVariant.primary,
                      icon: Icons.refresh_rounded,
                      onPressed: onRetry,
                    ),
                  ],
                  if (onRestart != null) ...[
                    const SizedBox(height: Space.sm),
                    ClayButton(
                      label: 'Lire depuis le début',
                      wrapLabel: true,
                      onPressed: onRestart,
                    ),
                  ],
                  if (onChooseSource != null) ...[
                    const SizedBox(height: Space.lg),
                    ClayButton(
                      label: 'Choisir une autre source',
                      wrapLabel: true,
                      onPressed: onChooseSource,
                    ),
                  ],
                  if (onBack != null) ...[
                    const SizedBox(height: Space.lg),
                    ClayButton(
                      label: 'Retour',
                      icon: Icons.arrow_back_rounded,
                      onPressed: onBack,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Le bouton qui saute un générique.
///
/// Il apparaît **à droite et en bas**, là où l'œil ne suit pas l'action, et
/// se décale au-dessus des commandes quand elles sont visibles : recouvrir la
/// barre de progression au moment précis où l'on cherche à se déplacer serait
/// le pire endroit possible.
///
/// Il propose, il n'agit pas de lui-même. Les bornes d'AniSkip sont parfois
/// décalées de quelques secondes, et un lecteur qui saute tout seul au mauvais
/// moment coûte plus de confiance qu'il n'en fait gagner.
class _SkipButton extends StatelessWidget {
  const _SkipButton({
    required this.label,
    required this.onPressed,
    required this.mobile,
  });

  final String label;
  final bool mobile;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;

    if (mobile) {
      return ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: ClayButton(
          label: label,
          icon: Icons.fast_forward_rounded,
          onPressed: onPressed,
          wrapLabel: true,
        ),
      );
    }
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Motion.base,
      curve: Motion.emphasized,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(
          offset: Offset(0, (1 - t) * 12),
          child: child,
        ),
      ),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: onPressed,
          child: ClaySurface(
            depth: Depth.floating,
            color: p.surfaceHigh.withValues(alpha: 0.92),
            borderRadius: Radii.rPill,
            padding: const EdgeInsets.symmetric(
              horizontal: Space.lg,
              vertical: Space.sm,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.fast_forward_rounded, size: 18, color: p.accentGlow),
                const SizedBox(width: Space.xs),
                Flexible(
                  child: Text(
                    label,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                const SizedBox(width: Space.xs),
                // Le raccourci est écrit sur le bouton : c'est le seul
                // endroit où l'on peut l'apprendre au moment où il sert.
                _Key(letter: 'S', palette: p),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Key extends StatelessWidget {
  const _Key({required this.letter, required this.palette});

  final String letter;
  final AppPalette palette;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
    decoration: BoxDecoration(
      borderRadius: Radii.rSm,
      border: Border.all(color: palette.hairline),
    ),
    child: Text(
      letter,
      style: Theme.of(context).textTheme.labelSmall
          ?.copyWith(color: palette.textLow),
    ),
  );
}
