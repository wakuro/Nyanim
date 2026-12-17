import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;

import '../../core/result.dart';
import '../../domain/entities/episode.dart';

typedef TorrentFile = ({int index, String name, int length});

class TorrentFileSelectionRequired extends AppFailure {
  const TorrentFileSelectionRequired(this.files)
    : super(
        code: 'torrent_file_selection_required',
        message: 'Choisissez le fichier de cet épisode.',
        statusCode: HttpStatus.conflict,
      );

  final List<TorrentFile> files;
}

/// Moteur de la session de lecture. Seul mpv lit la vidéo ;
/// Flutter utilise l'interface HTTP locale pour préparer les sources.
class LocalTorrentEngine {
  LocalTorrentEngine({this.runtimeDirectory, this.nativeLibrary});

  static bool get _mobile => Platform.isAndroid || Platform.isIOS;
  static bool get supported =>
      Platform.isMacOS || Platform.isWindows || (_mobile && _nativeAvailable);
  static final bool _nativeAvailable = _hasBindings();
  static bool _hasBindings() {
    try {
      final library = _library(null);
      return library.providesSymbol('NyanimStart') &&
          library.providesSymbol('NyanimStop');
    } on ArgumentError {
      return false;
    }
  }

  static DynamicLibrary _library(String? path) => path != null
      ? DynamicLibrary.open(path)
      : Platform.isIOS
      ? DynamicLibrary.process()
      : DynamicLibrary.open('libnyanim.so');

  // L'initialisation des sockets du client P2P ne doit pas bloquer une animation.
  static Future<int> _launch(String? path, String secret, String temp) =>
      Isolate.run(() {
        final start = _library(path)
            .lookupFunction<
              Int32 Function(Pointer<Utf8>, Pointer<Utf8>),
              int Function(Pointer<Utf8>, Pointer<Utf8>)
            >('NyanimStart');
        return using(
          (arena) => start(
            secret.toNativeUtf8(allocator: arena),
            temp.toNativeUtf8(allocator: arena),
          ),
        );
      });

  static final _hash = RegExp(r'^[0-9a-f]{40}$');
  static const _unavailable = AppFailure(
    code: 'local_torrent_engine_unavailable',
    message: 'Le moteur de lecture local est indisponible. Réessayez.',
  );
  static const _sourceUnavailable = AppFailure(
    code: 'stream_source_unavailable',
    message: 'Cette source ne permet pas de démarrer la lecture.',
  );

  final Directory? runtimeDirectory;
  final String? nativeLibrary;
  int? _port;
  bool get _native => nativeLibrary != null || _mobile;

  void _closeNative() {
    final port = _port;
    if (port == null) return;
    _port = null;
    _library(nativeLibrary)
        .lookupFunction<Void Function(Int32), void Function(int)>('NyanimStop')(
      port,
    );
  }

  final Dio _http =
      Dio(
          BaseOptions(
            connectTimeout: const Duration(seconds: 3),
            receiveTimeout: const Duration(seconds: 47),
            followRedirects: false,
          ),
        )
        ..httpClientAdapter = IOHttpClientAdapter(
          createHttpClient: () => HttpClient()..findProxy = (_) => 'DIRECT',
        );
  Future<({int port, Hmac signer})>? _starting;
  Process? _process;
  bool _disposed = false;

  Future<Result<EpisodeStream, AppFailure>> prepare(
    String magnet, {
    double? position,
    int? season,
    int? episode,
    int? absolute,
    int? seasonStart,
    int? fileIndex,
  }) async {
    if (!magnet.startsWith('magnet:?') || magnet.length > 8192) {
      return const Result.err(_sourceUnavailable);
    }
    final target = {
      if (season != null) 'season': season,
      if (episode != null) 'episode': episode,
      if (absolute != null) 'absolute': absolute,
      if (fileIndex != null) 'fileIndex': fileIndex,
      if (seasonStart != null) 'seasonStart': seasonStart,
    };
    final request = jsonEncode({
      'magnet': magnet,
      if (position != null && position.isFinite) 'position': position,
      ...target,
    });
    if (utf8.encode(request).length > 8192) {
      return const Result.err(_sourceUnavailable);
    }
    if (_disposed) return const Result.err(_unavailable);
    try {
      final runtime = await (_starting ??= _start());
      if (_disposed) return const Result.err(_unavailable);
      final baseUrl = 'http://127.0.0.1:${runtime.port}/streams';
      final issuedAt = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      // L'ordre et les emplacements vides font partie du contrat HMAC.
      final signedTarget = target.isEmpty
          ? magnet
          : '$magnet|${season ?? ''}|${episode ?? ''}|${absolute ?? ''}|${fileIndex ?? ''}'
                '${seasonStart == null ? '' : '|$seasonStart'}';
      final response = await _http.post<Map<String, dynamic>>(
        baseUrl,
        data: request,
        options: Options(
          contentType: Headers.jsonContentType,
          headers: {
            'X-Anima-Signature': _sign(
              runtime.signer,
              _native ? request : signedTarget,
              issuedAt + 60,
            ),
          },
        ),
      );
      final data = response.data;
      final hash = data?['infoHash'];
      final name = data?['name'];
      final length = data?['length'];
      final index = data?['fileIndex'];
      if (hash is! String ||
          !_hash.hasMatch(hash) ||
          name is! String ||
          length is! int ||
          length <= 0 ||
          (target.isNotEmpty && (index is! int || index < 0)) ||
          (fileIndex != null && index != fileIndex)) {
        return const Result.err(_unavailable);
      }
      // L'URL reste valable pendant les pauses et les déplacements de mpv.
      // En quittant le lecteur on ferme le port et on détruit sa clé.
      final path = target.isEmpty ? hash : '$hash/$index';
      final token = _sign(runtime.signer, path, issuedAt + 24 * 60 * 60);
      return Result.ok(
        EpisodeStream(
          url: '$baseUrl/$path?token=$token',
          infoHash: hash,
          fileName: name,
          sizeBytes: length,
        ),
      );
    } on DioException catch (error) {
      return Result.err(switch (error.response?.statusCode) {
        HttpStatus.conflict => selectionRequired(error.response?.data),
        400 || 422 => _sourceUnavailable,
        _ => _unavailable,
      });
    } on Exception {
      return const Result.err(_unavailable);
    }
  }

  static AppFailure selectionRequired(Object? body) {
    if (body case {'files': final List files}) {
      final choices = <TorrentFile>[];
      final indices = <int>{};
      for (final file in files) {
        if (file
            case {
              'index': final int index,
              'name': final String name,
              'length': final int length,
            }
            when index >= 0 &&
                name.trim().isNotEmpty &&
                length > 0 &&
                indices.add(index)) {
          choices.add((index: index, name: name, length: length));
        } else {
          return _unavailable;
        }
      }
      if (choices.isNotEmpty) return TorrentFileSelectionRequired(choices);
    }
    return _unavailable;
  }

  static String _sign(Hmac signer, String value, int expiresAt) =>
      '$expiresAt.${signer.convert(utf8.encode('$value.$expiresAt'))}';

  Future<({int port, Hmac signer})> _start() async {
    Process? launched;
    try {
      final paths = _bundlePaths();
      final random = Random.secure();
      final secret = base64UrlEncode(
        List.generate(32, (_) => random.nextInt(256)),
      );
      final temp = Directory.systemTemp.path;
      if (_native) {
        final int port;
        try {
          port = await _launch(nativeLibrary, secret, temp);
        } on ArgumentError {
          throw const SocketException('Moteur mobile absent');
        }
        if (port <= 0) throw const SocketException('Démarrage impossible');
        _port = port;
        if (_disposed) _closeNative();
        return (port: port, signer: Hmac(sha256, utf8.encode(secret)));
      }
      final process = launched = await Process.start(
        paths.executable,
        [paths.script, '--desktop'],
        environment: {
          'STREAMER_SECRET': secret,
          'TMPDIR': temp,
          'TEMP': temp,
          'TMP': temp,
          if (Platform.environment['SystemRoot'] case final String systemRoot)
            'SystemRoot': systemRoot,
        },
        includeParentEnvironment: false,
      );
      _process = process;
      if (_disposed) unawaited(_stop(process));

      final ready = Completer<int>();
      process.stdout
          .transform(const Utf8Decoder(allowMalformed: true))
          .transform(const LineSplitter())
          .listen(
            (line) {
              if (ready.isCompleted) return;
              try {
                final message = jsonDecode(line);
                if (message is Map &&
                    message['event'] == 'desktop_ready' &&
                    message['host'] == '127.0.0.1') {
                  final port = message['port'];
                  if (port is int && port > 0 && port <= 65535) {
                    ready.complete(port);
                  }
                }
              } on FormatException {
                // Les dépendances Node peuvent écrire leurs propres diagnostics.
              }
            },
            onError: (Object error) {
              if (!ready.isCompleted) ready.completeError(error);
            },
          );
      unawaited(process.stderr.drain<void>());
      unawaited(
        process.exitCode.then((_) {
          if (identical(_process, process)) {
            _process = null;
            _starting = null;
          }
          if (!ready.isCompleted) {
            ready.completeError(const SocketException('WebTorrent arrêté'));
          }
        }),
      );
      final port = await ready.future.timeout(const Duration(seconds: 8));
      return (port: port, signer: Hmac(sha256, utf8.encode(secret)));
    } on Exception {
      if (launched == null || identical(_process, launched)) _starting = null;
      if (launched != null) unawaited(_stop(launched));
      rethrow;
    }
  }

  ({String executable, String script}) _bundlePaths() {
    const developmentRuntime = String.fromEnvironment('NYANIM_STREAMER_DIR');
    final override =
        runtimeDirectory ??
        (developmentRuntime.isEmpty ? null : Directory(developmentRuntime));
    final binary = Platform.isWindows ? 'node.exe' : 'node';
    if (override != null) {
      return (
        executable: p.join(override.path, binary),
        script: p.join(override.path, 'server.js'),
      );
    }
    final bin = p.dirname(Platform.resolvedExecutable);
    if (Platform.isMacOS) {
      final contents = p.dirname(bin);
      return (
        executable: p.join(contents, 'Helpers', 'nyanim-node-arm64'),
        script: p.join(
          contents,
          'Resources',
          'nyanim-streamer',
          'arm64',
          'server.js',
        ),
      );
    }
    final root = p.join(bin, 'data', 'nyanim-streamer');
    return (
      executable: p.join(root, binary),
      script: p.join(root, 'server.js'),
    );
  }

  static Future<void> _stop(Process process) async {
    try {
      await process.stdin.close();
    } on IOException {
      // Le processus s'est déjà arrêté.
    }
    try {
      await process.exitCode.timeout(const Duration(seconds: 7));
    } on TimeoutException {
      process.kill(ProcessSignal.sigkill);
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _http.close(force: true);
    _closeNative();
    final process = _process;
    if (process != null) unawaited(_stop(process));
  }
}
