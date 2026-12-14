import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:anima/core/config/app_config.dart';
import 'package:anima/data/remote/ws_client.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late HttpServer server;
  late SyncWsClient client;
  late List<String> tokens;
  late Completer<WebSocket> connected;
  final sockets = <WebSocket>[];
  setUp(() async {
    tokens = [];
    connected = Completer();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    client = SyncWsClient(
      config: AppConfig(
        apiBaseUrl: 'http://127.0.0.1:${server.port}',
        environment: AppEnvironment.dev,
      ),
    );
    server.listen((request) async {
      tokens.add(request.uri.queryParameters['token']!);
      final socket = await WebSocketTransformer.upgrade(request);
      sockets.add(socket);
      if (!connected.isCompleted) connected.complete(socket);
    });
  });
  tearDown(() async {
    client.dispose();
    for (final socket in sockets) {
      unawaited(socket.close());
    }
    sockets.clear();
    await server.close(force: true);
  });

  test('un jeton tardif ne peut plus ouvrir une deuxième session', () async {
    final old = Completer<String>();
    client.connect(tokenProvider: () => old.future);
    client.connect(tokenProvider: () async => 'actuel');
    old.complete('ancien');
    final socket = await connected.future;
    final ready = client.messages.first;
    socket.add('{"type":"sync.ready","revision":1}');
    await ready.timeout(const Duration(seconds: 2));
    expect(tokens, ['actuel']);
  });

  test(
    'la déconnexion interrompt aussi une négociation sans réponse',
    () async {
      final listener = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(listener.close);
      final stalled = SyncWsClient(
        config: AppConfig(
          apiBaseUrl: 'http://127.0.0.1:${listener.port}',
          environment: AppEnvironment.dev,
        ),
      );
      addTearDown(stalled.dispose);
      final accepted = listener.first;
      stalled.connect(tokenProvider: () async => 'test');
      final socket = await accepted.timeout(const Duration(seconds: 2));
      addTearDown(socket.destroy);
      final request = Completer<void>();
      final closed = Completer<void>();
      socket.listen((data) {
        if (!request.isCompleted) request.complete();
      }, onDone: closed.complete);
      await request.future.timeout(const Duration(seconds: 2));
      stalled.disconnect();
      await closed.future.timeout(const Duration(seconds: 2));
    },
  );

  test(
    'les trames invalides sont ignorées et le ping reçoit un pong',
    () async {
      client.connect(tokenProvider: () async => 'ok');
      final socket = await connected.future;
      final pong = socket.first;
      final messages = client.messages.take(2).toList();
      for (final frame in [
        '{',
        '[]',
        '{"type":"sync.delta","revision":"x"}',
        [1, 2],
        '{"type":"ping","at":"now"}',
        '{"type":"sync.delta","revision":4}',
      ]) {
        socket.add(frame);
      }
      expect(await messages, [isA<SyncPingMessage>(), isA<SyncDeltaMessage>()]);
      expect(
        jsonDecode(
          await pong.timeout(const Duration(seconds: 2)) as String,
        )['type'],
        'pong',
      );
    },
  );

  test('retente après une panne temporaire du fournisseur de jeton', () async {
    var attempts = 0;
    client.connect(
      tokenProvider: () async {
        if (++attempts == 1) throw const SocketException('réseau');
        return 'repris';
      },
    );
    await connected.future.timeout(const Duration(seconds: 4));
    expect(tokens, ['repris']);
  });
}
