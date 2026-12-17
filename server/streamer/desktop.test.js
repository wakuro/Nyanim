import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { createHmac } from 'node:crypto';
import { once } from 'node:events';
import { mkdtemp, readdir, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { createInterface } from 'node:readline';
import { fileURLToPath } from 'node:url';
import { test } from 'node:test';
import WebTorrent from 'webtorrent';

const signature = (key, value) => {
  const expiry = Math.floor(Date.now() / 1000) + 60;
  const mac = createHmac('sha256', key).update(`${value}.${expiry}`).digest('hex');
  return `${expiry}.${mac}`;
};

const key = 'cle-aleatoire-de-test';

async function startDesktop(t, options = {}) {
  const executable = process.env.NYANIM_TEST_HELPER ?? process.execPath;
  const script = process.env.NYANIM_TEST_STREAMER ?? fileURLToPath(new URL('./server.js', import.meta.url));
  const helper = spawn(executable, [script, '--desktop'], {
    env: { ...process.env, STREAMER_SECRET: key, STREAMER_METADATA_MS: '5000', STREAMER_PORT: '0', ...options },
    stdio: ['pipe', 'pipe', 'inherit'],
  });
  const exited = once(helper, 'exit');
  t.after(() => helper.kill());
  const lines = createInterface({ input: helper.stdout });
  t.after(() => lines.close());
  const [line] = await Promise.race([
    once(lines, 'line'),
    exited.then(([code]) => assert.fail(`Moteur arrêté au démarrage : ${code}`)),
  ]);
  const ready = JSON.parse(line);
  assert.equal(ready.event, 'desktop_ready');
  assert.equal(ready.host, '127.0.0.1');
  assert.ok(ready.port > 0);
  const endpoint = `http://127.0.0.1:${ready.port}/streams`;
  const seeder = new WebTorrent({ dht: false, tracker: false, lsd: false, natUpnp: false, natPmp: false });
  t.after(() => new Promise((resolve) => seeder.destroy(resolve)));
  return { helper, exited, endpoint, seeder, lines };
}

test('prépare et sert des plages locales, puis quitte à la fermeture du parent', { timeout: 20000 }, async (t) => {
  const { helper, exited, endpoint, seeder } = await startDesktop(t);
  const invalidMagnet = 'magnet:?xt=invalid';
  const invalid = await fetch(endpoint, {
    method: 'POST',
    headers: { 'x-anima-signature': signature(key, invalidMagnet) },
    body: JSON.stringify({ magnet: invalidMagnet }),
  });
  assert.equal(invalid.status, 400);

  const payload = Buffer.alloc(96 * 1024, 17);
  payload.write('fin de la vidéo', payload.length - 32);
  const torrent = await new Promise((resolve) => seeder.seed(payload, { name: 'test.mkv' }, resolve));
  const magnet = `${torrent.magnetURI}&x.pe=127.0.0.1:${seeder.torrentPort}`;
  const prepare = (headers = {}) => fetch(endpoint, {
    method: 'POST', headers, body: JSON.stringify({ magnet, position: 0.8 }),
  });
  assert.equal((await prepare()).status, 403);
  const headers = { 'x-anima-signature': signature(key, magnet) };
  const response = await prepare(headers);
  assert.equal(response.status, 200);
  const infoHash = torrent.infoHash;
  assert.deepEqual(await response.json(), { infoHash, name: 'test.mkv', length: payload.length });
  const stream = `${endpoint}/${infoHash}`;
  assert.equal((await fetch(stream)).status, 403);
  const url = `${stream}?token=${signature(key, infoHash)}`;
  const head = await fetch(url, { method: 'HEAD' });
  assert.equal(head.headers.get('accept-ranges'), 'bytes');
  assert.equal(Number(head.headers.get('content-length')), payload.length);
  const seek = await fetch(url, { headers: { range: 'bytes=-32' } });
  assert.equal(seek.status, 206);
  assert.deepEqual(Buffer.from(await seek.arrayBuffer()), payload.subarray(-32));
  const full = await fetch(url);
  assert.ok(Buffer.from(await full.arrayBuffer()).equals(payload));

  const repeated = await prepare(headers);
  assert.equal(repeated.status, 200);
  assert.equal((await repeated.json()).infoHash, infoHash);

  const indexed = await fetch(endpoint, {
    method: 'POST', headers: { 'x-anima-signature': signature(key, `${magnet}||||0`) },
    body: JSON.stringify({ magnet, fileIndex: 0 }),
  });
  assert.equal(indexed.status, 200);
  assert.equal((await indexed.json()).fileIndex, 0);
  assert.equal((await fetch(url, { method: 'HEAD' })).status, 200);

  helper.stdin.end();
  assert.deepEqual(await exited, [0, null]);
});

test('un pack reste désélectionné au choix, puis sert des épisodes simultanés et signés', { timeout: 20000 }, async (t) => {
  const temp = await mkdtemp(join(tmpdir(), 'nyanim-empty-'));
  t.after(() => rm(temp, { recursive: true, force: true }));
  const { helper, exited, endpoint, seeder, lines } = await startDesktop(t, {
    STREAMER_IDLE_MS: '1500', TMPDIR: temp, TEMP: temp, TMP: temp,
  });
  const length = 64 * 1024;
  const files = ['note.txt', 'Season 2/E05.mkv', 'Season 2/E06.mkv', 'Season 2/OP.mkv', 'Season 1/E05.mkv']
    .map((name, i) => Object.assign(Buffer.alloc(length, i + 1), { name }));
  const torrent = await new Promise((resolve) => seeder.seed(files, {
    name: 'Pack', pieceLength: 16 * 1024, announce: [],
  }, resolve));
  const { infoHash } = torrent;
  const magnet = `${torrent.magnetURI}&x.pe=127.0.0.1:${seeder.torrentPort}`;
  const prepare = (fields, suffix) => fetch(endpoint, {
    method: 'POST', headers: { 'x-anima-signature': signature(key, magnet + suffix) },
    body: JSON.stringify({ magnet, position: 0.5, ...fields }),
  });
  const choices = { files: [
    { index: 1, name: 'Pack/Season 2/E05.mkv', length },
    { index: 2, name: 'Pack/Season 2/E06.mkv', length },
    { index: 4, name: 'Pack/Season 1/E05.mkv', length },
  ] };
  const requested = new Set();
  torrent.on('wire', (wire) => wire.on('request', (piece) => requested.add(Math.floor(piece * torrent.pieceLength / length))));
  for (const [fields, suffix] of [
    [{}, ''], [{ season: 1 }, '|1|||'], [{ episode: 5 }, '||5||'], [{ season: 2, episode: 9 }, '|2|9||'],
  ]) {
    const response = await prepare(fields, suffix);
    assert.equal(response.status, 409);
    assert.deepEqual(await response.json(), choices);
  }
  assert.equal((await prepare({ fileIndex: 1 }, '')).status, 403);
  assert.equal((await prepare({ fileIndex: 2 }, '||||1')).status, 403);
  for (const invalid of [-1, 0, 3, 5, 1.5, '1', null]) {
    assert.equal((await prepare({ fileIndex: invalid }, `||||${invalid}`)).status, 400);
  }
  // Le compteur « uploaded » inclut aussi les métadonnées du torrent.
  assert.equal(requested.size, 0);
  // Sur un stockage neuf, même un gros pack ne doit pas ouvrir chacun
  // de ses fichiers pour vérifier les pièces avant de proposer les choix.
  const session = (await readdir(temp)).find((dir) => dir.startsWith('nyanim-torrents-'));
  assert.deepEqual(await readdir(join(temp, session)), []);
  const results = await Promise.all([
    prepare({ season: 2, episode: 5, absolute: 17, seasonStart: 5 }, '|2|5|17||5'),
    prepare({ fileIndex: 2 }, '||||2'),
  ]);
  for (const [i, response] of results.entries()) {
    assert.equal(response.status, 200);
    assert.deepEqual(await response.json(), { infoHash, name: `E0${i + 5}.mkv`, length, fileIndex: i + 1 });
  }
  const stream = (index, signed = index) => `${endpoint}/${infoHash}/${index}?token=${signature(key, `${infoHash}/${signed}`)}`;
  assert.equal((await fetch(stream(2, 1))).status, 403);
  assert.equal((await fetch(stream(4))).status, 404);
  assert.equal((await fetch(`${endpoint}/${infoHash}?token=${signature(key, infoHash)}`)).status, 404);
  assert.equal((await prepare({}, '')).status, 409);
  const reads = await Promise.all([1, 2].map((index) => fetch(stream(index), { headers: { range: 'bytes=100-199' } })));
  for (const [i, response] of reads.entries()) {
    assert.equal(response.status, 206);
    assert.deepEqual(Buffer.from(await response.arrayBuffer()), Buffer.alloc(100, i + 2));
  }
  assert.deepEqual(requested, new Set([1, 2]));

  // L'épisode en pause reste utilisable après l'éviction de l'autre fichier.
  assert.equal((await prepare({ fileIndex: 2 }, '||||2')).status, 200);
  for await (const line of lines) {
    const event = JSON.parse(line);
    if (event.event === 'stream_evicted' && event.index === 1) break;
  }
  assert.equal((await fetch(stream(1), { method: 'HEAD' })).status, 404);
  assert.equal((await fetch(stream(2), { method: 'HEAD' })).status, 200);
  helper.stdin.end();
  assert.deepEqual(await exited, [0, null]);
});

test('libère aussitôt une source sans vidéo exploitable', { timeout: 15000 }, async (t) => {
  const { helper, exited, endpoint, seeder } = await startDesktop(t);
  const torrent = await new Promise((resolve) => seeder.seed(Buffer.alloc(1024), { name: 'sample.mp4' }, resolve));
  const magnet = `${torrent.magnetURI}&x.pe=127.0.0.1:${seeder.torrentPort}`;
  const response = await fetch(endpoint, {
    method: 'POST', headers: { 'x-anima-signature': signature(key, magnet) }, body: JSON.stringify({ magnet }),
  });
  assert.equal(response.status, 422);
  assert.deepEqual(await (await fetch(`${endpoint}/health`)).json(), { status: 'ok', streams: 0, peers: 0 });
  helper.stdin.end();
  assert.deepEqual(await exited, [0, null]);
});
