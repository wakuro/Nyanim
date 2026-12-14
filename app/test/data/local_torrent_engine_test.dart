import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:anima/data/local/local_torrent_engine.dart';
import 'package:flutter_test/flutter_test.dart';

final _runtime = Platform.environment['NYANIM_TEST_RUNTIME'];

Future<String> _seed(String input) async {
  final node = Platform.isWindows ? 'node.exe' : 'node';
  final seeder = await Process.start(
    '$_runtime${Platform.pathSeparator}$node',
    [
      '--input-type=module',
      '-e',
      '''
import WebTorrent from 'webtorrent';
const client = new WebTorrent({ dht: false, tracker: false, lsd: false, natUpnp: false, natPmp: false });
const video = (name, byte) => Object.assign(Buffer.alloc(96 * 1024, byte), { name });
const input = $input;
client.seed(input, { name: Array.isArray(input) ? 'Saison 2' : input.name }, (torrent) => {
  console.log(torrent.magnetURI + '&x.pe=127.0.0.1:' + client.torrentPort);
});
''',
    ],
    workingDirectory: _runtime,
  );
  addTearDown(() async {
    seeder.kill();
    await seeder.exitCode;
  });
  unawaited(seeder.stderr.drain<void>());
  return seeder.stdout
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .first
      .timeout(const Duration(seconds: 8));
}

Future<void> _expectRange(Uri url, int byte) async {
  final client = HttpClient();
  addTearDown(() => client.close(force: true));
  final request = await client.getUrl(url);
  request.headers.set(HttpHeaders.rangeHeader, 'bytes=-32');
  final response = await request.close();
  expect(response.statusCode, HttpStatus.partialContent);
  expect(
    await response.expand((bytes) => bytes).toList(),
    List.filled(32, byte),
  );
}

void main() {
  test(
    'un moteur absent donne une erreur sans repli vers le serveur',
    () async {
      final directory = await Directory.systemTemp.createTemp('nyanim-test-');
      addTearDown(() => directory.delete(recursive: true));
      final engine = LocalTorrentEngine(runtimeDirectory: directory);
      addTearDown(engine.dispose);

      final result = await engine.prepare('magnet:?xt=urn:btih:${'1' * 40}');
      expect(result.errorOrNull?.code, 'local_torrent_engine_unavailable');
    },
  );

  test('une source invalide ne nécessite pas le binaire', () async {
    final engine = LocalTorrentEngine();
    addTearDown(engine.dispose);

    final result = await engine.prepare('https://example.invalid/video.mp4');
    expect(result.errorOrNull?.code, 'stream_source_unavailable');
  });

  test('Dart prépare et lit une plage via le moteur embarqué', () async {
    final engine = LocalTorrentEngine(runtimeDirectory: Directory(_runtime!));
    addTearDown(engine.dispose);
    final magnet = await _seed("video('test.mkv', 17)");
    final result = await engine.prepare(magnet, position: 0.8);
    expect(result.errorOrNull, isNull);
    final media = result.valueOrNull!;
    final url = Uri.parse(media.url);
    expect(url.host, '127.0.0.1');
    expect(media.sizeBytes, 96 * 1024);
    expect(url.path, '/streams/${media.infoHash}');
    await _expectRange(url, 17);
  }, skip: _runtime == null);

  test('un pack conserve deux flux signés distincts après un choix', () async {
    final engine = LocalTorrentEngine(runtimeDirectory: Directory(_runtime!));
    addTearDown(engine.dispose);
    final magnet = await _seed(
      "[video('S02E03.mkv', 17), video('S02E04.mkv', 18)]",
    );
    final result = await engine.prepare(
      magnet,
      season: 2,
      episode: 3,
      absolute: 15,
    );
    expect(result.errorOrNull, isNull);
    final first = result.valueOrNull!;
    final url = Uri.parse(first.url);
    expect(url.path, '/streams/${first.infoHash}/0');

    final ambiguous = await engine.prepare(magnet, season: 2);
    expect(ambiguous.errorOrNull, isA<TorrentFileSelectionRequired>());
    final files = (ambiguous.errorOrNull as TorrentFileSelectionRequired).files;
    final choice = files.singleWhere(
      (file) => file.name.endsWith('S02E04.mkv'),
    );
    expect(choice.index, 1);
    expect(choice.length, 96 * 1024);
    final selected = await engine.prepare(
      magnet,
      fileIndex: choice.index,
      position: .5,
    );
    expect(selected.errorOrNull, isNull);
    final secondUrl = Uri.parse(selected.valueOrNull!.url);
    expect(secondUrl.path, '/streams/${first.infoHash}/1');
    await _expectRange(secondUrl, 18);
    await _expectRange(url, 17);
  }, skip: _runtime == null);
}
