import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:web_socket_channel/io.dart';

import '../../core/config/app_config.dart';

sealed class SyncWsMessage {
  const SyncWsMessage();
}

class SyncReadyMessage extends SyncWsMessage {
  const SyncReadyMessage({required this.revision, required this.changes});
  final int revision;
  final Map<String, dynamic> changes;
}

class SyncDeltaMessage extends SyncWsMessage {
  const SyncDeltaMessage({
    required this.originDeviceId,
    required this.revision,
    required this.changes,
  });
  final String originDeviceId;
  final int revision;
  final Map<String, dynamic> changes;
}

class SyncPingMessage extends SyncWsMessage {
  const SyncPingMessage(this.at);
  final String at;
}

/// Client `/ws/sync` — accélère la synchro, ne s'y substitue jamais
/// (`contracts/sync-protocol.md`). Reconnexion à backoff exponentiel
/// plafonné, jamais d'application aveugle de l'écho de sa propre écriture
/// (le serveur filtre déjà `origin_device_id`, mais on reste défensif).
class SyncWsClient {
  SyncWsClient({required this.config});

  final AppConfig config;

  IOWebSocketChannel? _channel;
  HttpClient? _transport;
  StreamSubscription<dynamic>? _subscription;
  final _messagesController = StreamController<SyncWsMessage>.broadcast();
  Timer? _reconnectTimer;
  int _attempt = 0;
  int _generation = 0;

  /// D'où vient le jeton, à **chaque** tentative.
  ///
  /// Surtout pas une chaîne mémorisée une fois pour toutes : le jeton
  /// d'accès vit quinze minutes, alors que cette connexion est censée durer
  /// toute la session. Passé ce délai, chaque reconnexion représentait le
  /// même jeton mort, le serveur fermait en 403, et le client réessayait
  /// sans fin — la synchro temps réel s'éteignait au bout d'un quart d'heure
  /// et ne revenait qu'au redémarrage de l'application.
  Future<String?> Function()? _tokenProvider;
  int? _since;

  Stream<SyncWsMessage> get messages => _messagesController.stream;

  void connect({
    required Future<String?> Function() tokenProvider,
    int? since,
  }) {
    if (_messagesController.isClosed) return;
    disconnect();
    _tokenProvider = tokenProvider;
    _since = since;
    _attempt = 0;
    unawaited(_open());
  }

  Future<void> _open() async {
    final generation = ++_generation;
    try {
      final token = await _tokenProvider?.call();
      if (generation != _generation) return;
      if (token == null || token.isEmpty) {
        _scheduleReconnect(generation);
        return;
      }
      // Tant que le serveur n'a pas répondu à l'upgrade, fermer le canal
      // seul ne peut pas interrompre la requête HTTP en cours.
      const timeout = Duration(seconds: 15);
      final transport = HttpClient()..connectionTimeout = timeout;
      _transport = transport;
      final channel = IOWebSocketChannel.connect(
        _uri(token),
        customClient: transport,
        pingInterval: const Duration(seconds: 30),
      );
      _channel = channel;
      _subscription = channel.stream.listen(
        (raw) {
          if (generation == _generation) _onData(raw);
        },
        onError: (_) => _scheduleReconnect(generation),
        onDone: () => _scheduleReconnect(generation),
        cancelOnError: true,
      );
      // L'échec de négociation arrive sur le flux ET la future ready.
      await channel.ready.timeout(timeout);
    } on Exception {
      _scheduleReconnect(generation);
    }
  }

  Uri _uri(String token) {
    final query = {
      'token': token,
      if (_since != null) 'since': _since.toString(),
    };
    final base = Uri.parse('${config.wsBaseUrl}/ws/sync');
    // `Uri` ne connaît de port implicite que pour http/https : sans port
    // explicite dans l'URL, `base.port` vaut 0 pour ws/wss, et la connexion
    // échoue silencieusement contre le mauvais port.
    return base.replace(
      port: base.hasPort ? base.port : (base.scheme == 'wss' ? 443 : 80),
      queryParameters: query,
    );
  }

  void _onData(dynamic raw) {
    if (raw is! String) return;
    final Object? frame;
    try {
      frame = jsonDecode(raw);
    } on FormatException {
      return;
    }
    if (frame is! Map<String, dynamic>) return;
    final type = frame['type'];
    if (type == 'ping') {
      final at = frame['at'] ?? '';
      if (at is! String) return;
      _channel?.sink.add(jsonEncode({'type': 'pong', 'at': at}));
      _messagesController.add(SyncPingMessage(at));
    } else {
      if (type != 'sync.ready' && type != 'sync.delta') return;
      final revision = frame['revision'];
      final changes = frame['changes'] ?? const <String, dynamic>{};
      final origin = frame['origin_device_id'] ?? '';
      if (revision is! int ||
          revision < 0 ||
          changes is! Map<String, dynamic> ||
          origin is! String) {
        return;
      }
      _messagesController.add(
        type == 'sync.ready'
            ? SyncReadyMessage(revision: revision, changes: changes)
            : SyncDeltaMessage(
                originDeviceId: origin,
                revision: revision,
                changes: changes,
              ),
      );
    }
    _attempt = 0;
  }

  void _scheduleReconnect(int generation) {
    if (generation != _generation) return;
    _closeChannel();
    final seconds = min(30, 1 << min(_attempt++, 5));
    _reconnectTimer = Timer(
      Duration(seconds: seconds),
      () => unawaited(_open()),
    );
  }

  void disconnect() {
    _tokenProvider = null;
    _reconnectTimer?.cancel();
    _closeChannel();
  }

  void _closeChannel() {
    _generation++;
    _subscription?.cancel();
    _subscription = null;
    _channel?.sink.close().ignore();
    _channel = null;
    _transport?.close(force: true);
    _transport = null;
  }

  void dispose() {
    disconnect();
    _messagesController.close();
  }
}
