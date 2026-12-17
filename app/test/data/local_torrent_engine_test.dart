import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:anima/data/local/local_torrent_engine.dart';
import 'package:anima/features/player/player_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';

final _runtime = Platform.environment['NYANIM_TEST_RUNTIME'];
final _mobile = Platform.environment['NYANIM_TEST_MOBILE'];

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
  test('moteur mobile natif, lot et accès aléatoire signé', () async {
    final engine = LocalTorrentEngine(nativeLibrary: _mobile);
    addTearDown(engine.dispose);
    final magnet = await _seed(
      "[video('S02E01.mkv', 11),video('S02E02.mkv', 22)]",
    );
    final result = await engine.prepare(magnet, season: 2, episode: 2);
    expect(result.errorOrNull, isNull);
    final url = Uri.parse(result.valueOrNull!.url);
    expect(url.host, '127.0.0.1');
    await _expectRange(url, 22);
    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    final denied = await client.getUrl(url.replace(query: 'token=invalid'));
    expect((await denied.close()).statusCode, HttpStatus.forbidden);
    final ambiguous = await engine.prepare(magnet, season: 2);
    expect(ambiguous.errorOrNull, isA<TorrentFileSelectionRequired>());
    final selected = await engine.prepare(magnet, fileIndex: 0);
    await _expectRange(Uri.parse(selected.valueOrNull!.url), 11);
    engine.dispose();
    expect((await engine.prepare(magnet)).isErr, isTrue);
  }, skip: _runtime == null || _mobile == null);

  final film = Platform.environment['NYANIM_TEST_FILM'];
  final mpvFilm = Platform.environment['NYANIM_TEST_MPV_FILM'];
  test('libmpv décode la vidéo en VOSTFR puis bascule en VF', () async {
    MediaKit.ensureInitialized();
    var media = mpvFilm!;
    if (_runtime case final runtime?) {
      final engine = _mobile == null
          ? LocalTorrentEngine(runtimeDirectory: Directory(runtime))
          : LocalTorrentEngine(nativeLibrary: _mobile);
      addTearDown(engine.dispose);
      final magnet = await _seed(jsonEncode(media));
      final result = await engine.prepare(
        magnet,
        season: 1,
        episode: 1,
        position: 1 / 6,
      );
      expect(result.errorOrNull, isNull);
      media = result.valueOrNull!.url;
    }
    final session = PlayerSession('film');
    final player = session.player;
    addTearDown(player.dispose);
    final mpv = player.platform as NativePlayer;
    expect(await mpv.getProperty('mpv-version'), contains('mpv'));
    await mpv.setProperty('ao', 'null');
    // En test sans écran, reproduire l'activation vidéo du VideoController.
    await mpv.setProperty('vid', 'auto');
    await session.open(
      media,
      startAt: 1,
      language: 'ja',
      advertised: const ['ja', 'fr'],
    );
    await player.stream.position
        .firstWhere((p) => p.inMilliseconds > 1300)
        .timeout(const Duration(seconds: 10));
    expect(await mpv.getProperty('video-format'), 'h264');
    expect(await mpv.getProperty('video-params/w'), '320');
    expect(await mpv.getProperty('track-list/count'), '4');
    expect(await mpv.getProperty('sid'), '1');
    expect(await mpv.getProperty('aid'), '1');
    expect(await session.switchInlineAudioTrack('fr'), isTrue);
    expect(await mpv.getProperty('aid'), '2');
    expect(await mpv.getProperty('sid'), 'no');
    await player.seek(const Duration(seconds: 3));
    await player.stream.position
        .firstWhere((p) => p.inMilliseconds > 3200)
        .timeout(const Duration(seconds: 10));
  }, skip: mpvFilm == null);

  test('le moteur mobile sert une vidéo décodable avec reprise', () async {
    final engine = LocalTorrentEngine(nativeLibrary: _mobile);
    addTearDown(engine.dispose);
    final magnet = await _seed(jsonEncode(film));
    final result = await engine.prepare(
      magnet,
      season: 1,
      episode: 1,
      position: .5,
    );
    expect(result.errorOrNull, isNull);
    final decoded = await Process.run('ffmpeg', [
      '-loglevel',
      'error',
      '-ss',
      '3',
      '-i',
      result.valueOrNull!.url,
      '-frames:v',
      '1',
      '-f',
      'md5',
      '-',
    ]);
    expect(decoded.exitCode, 0, reason: decoded.stderr.toString());
    final reference = await Process.run('ffmpeg', [
      '-loglevel',
      'error',
      '-ss',
      '3',
      '-i',
      film!,
      '-frames:v',
      '1',
      '-f',
      'md5',
      '-',
    ]);
    expect(reference.exitCode, 0);
    expect(decoded.stdout, reference.stdout);
  }, skip: _runtime == null || _mobile == null || film == null);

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
