import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import { Readable } from 'node:stream';
import { test } from 'node:test';
import { pickVideoFile, probeVideo, serveFile, videoChoices } from './video.js';

const video = (path) => ({ path, name: path.split(/[/\\]/).at(-1), length: 10 });

test('retient uniquement une vidéo non ambiguë', () => {
  const episode = { name: 'episode.mkv', length: 10 };
  const note = { name: 'note.txt', length: 100 };
  assert.equal(pickVideoFile([note, episode]), episode);
  assert.equal(pickVideoFile([note]), undefined);
  assert.equal(pickVideoFile([{ ...episode, name: 'episode.sample.mkv' }]), undefined);
  assert.equal(pickVideoFile([episode, { ...episode, name: 'autre.mkv' }]), undefined);
});

test('repère la saison et le numéro dans le nom ou le dossier, sans dépendre de l’ordre', () => {
  for (const [other, expected] of [
    ['S01E05.mkv', 'Série.S02E05.1080p.mkv'],
    ['1x05.mp4', 'Série - 2x05.mp4'],
    ['S01/E05.mkv', 'S02/E05.mkv'],
    ['Season 1/05.mkv', 'Saison 02/05.mkv'],
    ['Série S01 - 05.mkv', 'Série S02 - 05.mkv'],
    ['E06.mkv', 'E05.mkv'],
    ['[Team] Série - 06 (1080p).mkv', '[Team] Série - 05v2 [1080p] [1234ABCD].mkv'],
    ['[Team] Série 06.mkv', '[Team] Série 05.mkv'],
    ['06 - Titre.mkv', '05 - Titre.mkv'],
    ['Série - 06 - Autre.mkv', 'Série - 05 - Titre.mkv'],
    ['Série - 06 1080p.mkv', 'Série - 05 1080p.mkv'],
    ['[Team] Série [06].mkv', '[Team] Série [05].mkv'],
    ['Série S02E06.mkv', 'Série S02E05 [BD 1080p AAC 2.0].mkv'],
    ['Série S02E06.mkv', 'Série S02E05.DDP5.1.x265.mkv'],
    ['Série S02E06.mkv', 'Série S02E05 [720x480].mkv'],
    ['Série + Bonus/S01/05.mkv', 'Série + Bonus/S02/05.mkv'],
    ['Série S01-S02/S01/05.mkv', 'Série S01-S02/S02/05.mkv'],
    ['Season 1\\05.mkv', 'Season 2\\[Team] Série - 05.mkv'],
  ]) {
    const file = video(expected);
    assert.equal(pickVideoFile([video(other), file], { season: 2, episode: 5 }), file, expected);
  }
});

test('accepte la numérotation absolue sans confondre saison précédente et numéro local', () => {
  const file = video('[Team] Série - 017 [1080p].mkv');
  const request = { season: 2, episode: 5, absolute: 17 };
  assert.equal(pickVideoFile([video('018.mkv'), file], request), file);
  const ep = video('Série EP1211.mp4');
  assert.equal(pickVideoFile([video('EP1210.mp4'), ep], { absolute: 1211 }), ep);
  assert.equal(pickVideoFile([video('S01E05.mkv'), file], request), file);
  assert.equal(pickVideoFile([video('05.mkv'), file], request), file);
  const inSeason = video('Saison 2/017.mkv');
  assert.equal(pickVideoFile([video('Saison 2/018.mkv'), inSeason], request), inSeason);
  assert.equal(pickVideoFile([video('S02E17.mkv')], request), undefined);
  assert.equal(pickVideoFile([video('S02E17.mkv'), file], { absolute: 17 }), file);
});

test('intégrale en numérotation absolue, sans collision avec le numéro local', () => {
  const files = Array.from({ length: 366 }, (_, i) => video(`Bleach - ${String(i + 1).padStart(3, '0')} VOSTFR [1080p] -EDC [ABCD1234].mkv`));
  const target = { season: 3, episode: 11, absolute: 52 };
  assert.equal(pickVideoFile(files, target), files[51]);
  assert.equal(pickVideoFile(files.slice(0, 40), target), undefined);
  assert.equal(pickVideoFile([...files, video('Bleach 052.mkv')], target), undefined);
});

test('un lot saisonnier peut numéroter les fichiers en absolu ou en local', () => {
  const target = { season: 2, episode: 21, absolute: 41, seasonStart: 1 };
  const files = (start) => Array.from({ length: 21 }, (_, i) => video(`Bleach - ${String(start + i).padStart(3, '0')}.mkv`));
  const absolute = files(21);
  const local = files(1);
  assert.equal(pickVideoFile(absolute, target), absolute[20]);
  assert.equal(pickVideoFile(local, target), local[20]);
  assert.equal(pickVideoFile([...absolute, ...local], target), undefined);
  const part = files(14);
  assert.equal(pickVideoFile(part, { season: 17, episode: 26, absolute: 392, seasonStart: 14 }), part[12]);
});

test('les sommes de contrôle et la mention REPACK ne masquent pas le numéro', () => {
  for (const [name, target] of [
    ['Bleach - 031 VOSTFR [1080p] -EDC [FF39E776].mkv', { season: 2, episode: 11, absolute: 31 }],
    ['[Erai-raws] Black Clover (TV) - 007 [1080p][Multiple Subtitle][74700E91].mkv', { absolute: 7 }],
    ['Bleach - Thousand-Year Blood War (2024) - 27 REPACK MULTi BDrip 1080p FLAC x265-GundamGuy.mkv', { season: 17, episode: 27 }],
  ]) {
    const file = video(name);
    assert.equal(pickVideoFile([video('24.mkv'), file], target), file);
  }
});

test('ne devine ni une version, ni une saison, ni un épisode contradictoire ou groupé', () => {
  const request = { season: 2, episode: 5 };
  for (const names of [
    ['S02E05.mkv', 'S02E05.mp4'], ['S01E05.mkv'], ['S02E06.mkv'], ['E06.mkv'],
    ['Season 1/S02E05.mkv'], ['S02E05-06.mkv'], ['S02E05E06.mkv'], ['05-06.mkv'],
    ['Série - 06 - Titre.mkv'], ['Série E05.5.mkv'], ['Série - 04.5.mkv'],
    ['Série - 06 VOSTFR.mkv'], ['Série - 06 WEB-DL 1080p.mkv'],
    ['Série - 01.mkv', 'Série - 02.mkv'], ['Série (2025) [1080p].mkv', 'Série [05AB4321].mkv'],
  ]) assert.equal(pickVideoFile(names.map(video), request), undefined, names.join(', '));
  const single = video('Série.mkv');
  assert.equal(pickVideoFile([single], request), single);
  const seasons = ['S01E05.mkv', 'S02E05.mkv'].map(video);
  assert.equal(pickVideoFile(seasons, { episode: 5 }), undefined);
  assert.equal(pickVideoFile(seasons, { season: 2 }), undefined);
  assert.equal(pickVideoFile(['Season 2.mkv', 'Season 3.mkv'].map(video), { episode: 2 }), undefined);
  assert.equal(pickVideoFile(['Série H.264.mkv', 'Série H.265.mkv'].map(video), { episode: 264 }), undefined);
});

test('index réel du torrent : écarte les annexes même lors du choix manuel', () => {
  const files = [
    'S02E05.mkv', 'note.txt', 'Samples/S02E05.mkv', 'S02E05.sample.mp4', 'Bonus/05.mkv',
    'Extras/05.mkv', 'NCOP01.mkv', 'NCED 2.mkv', '[Team] Série - OP1.mkv', 'ED.mkv',
    'Opening.mkv', 'Ending 3.mp4', 'Trailer.mkv', 'PV01.mkv', 'NCOPs/01.mkv',
    'Creditless/01.mkv', 'Série - NCED1a.mkv', 'S02E06.mkv',
  ].map(video);
  assert.equal(pickVideoFile(files.slice(0, -1)), files[0]);
  assert.equal(pickVideoFile(files, { fileIndex: 0 }), files[0]);
  assert.equal(pickVideoFile(files, { fileIndex: files.length - 1 }), files.at(-1));
  for (let fileIndex = 1; fileIndex < files.length - 1; fileIndex++) {
    assert.equal(pickVideoFile(files, { fileIndex }), undefined, files[fileIndex].name);
  }
  assert.equal(pickVideoFile([files[0]], { fileIndex: 1 }), undefined);
});

test('les choix ont un chemin relatif lisible et borné, sans perdre le nom de l’épisode', () => {
  const files = [video('note.txt'), video('/../Série\\Saison 2/E05\n.mkv'), video(`${'a'.repeat(500)}/E06.mkv`)];
  const choices = videoChoices(files);
  assert.deepEqual(choices[0], { index: 1, name: 'Série/Saison 2/E05.mkv', length: 10 });
  assert.ok(choices[1].name.length <= 256);
  assert.ok(choices[1].name.endsWith('/E06.mkv'));
});

test('la préparation exige des octets et libère la lecture de sondage', async () => {
  for (const [stream, expected] of [
    [Readable.from([Buffer.from([1])]), true],
    [Readable.from([]), false],
    [new Readable({ read() {} }), false],
  ]) {
    assert.equal(await probeVideo({ createReadStream: () => stream }, 20), expected);
    assert.equal(stream.destroyed, true);
  }
});

test('sert les derniers octets et protège une lecture active', async (t) => {
  const bytes = Buffer.from('0123456789');
  const entry = {
    readers: 0,
    file: {
      name: 'video.mp4',
      length: bytes.length,
      createReadStream({ start, end }) {
        assert.equal(entry.readers, 1);
        return Readable.from(bytes.subarray(start, end + 1));
      },
    },
  };
  const server = createServer((req, res) => serveFile(entry, req, res));
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  t.after(() => server.close());
  const url = `http://127.0.0.1:${server.address().port}/`;

  for (const [range, expected] of [['bytes=-3', '789'], ['bytes=8-999', '89'], ['bytes=0-0', '0']]) {
    const response = await fetch(url, { headers: { Range: range } });
    assert.equal(response.status, 206);
    assert.equal(await response.text(), expected);
    assert.equal(entry.readers, 0);
  }
  const response = await fetch(url, { headers: { Range: 'bytes=10-' } });
  assert.equal(response.status, 416);
  assert.equal(response.headers.get('Content-Range'), 'bytes */10');
});
