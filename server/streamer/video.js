import path from 'node:path';
import { pipeline, Transform } from 'node:stream';

const MIME_TYPES = new Map([
  ['.mkv', 'video/x-matroska'], ['.mp4', 'video/mp4'], ['.m4v', 'video/mp4'],
  ['.webm', 'video/webm'], ['.avi', 'video/x-msvideo'], ['.mov', 'video/quicktime'],
  ['.ts', 'video/mp2t'],
]);

const mimeType = (file) => MIME_TYPES.get(path.extname(file.name).toLowerCase());

const EXTRA = /(?:^|[^\p{L}\d])(?:samples?|bonus|extras?|trailers?|teasers?|previews?|creditless|openings?|endings?|(?:nc)?(?:op|ed)s?|pv|cm)(?:\d+[a-z]?)?(?:v\d+)?(?![\p{L}\d])/iu;
const SEASON = /\bs(?:eason|aison)?[ .-]*(\d{1,3})(?=\b|e\d)/gi;
const EPISODE = /\b(?:(?:s(\d{1,3})[ .-]*)?e(?:p(?:isode)?)?[ .-]*|(\d{1,2})x)(\d{1,5})(?:v\d+)?\b/gi;

function isVideo(file) {
  if (!file || file.length <= 0 || !mimeType(file) || EXTRA.test(file.name)) return false;
  const dirs = (file.path || file.name).split(/[/\\]/).slice(0, -1);
  // « Série + Bonus » peut désigner le pack complet, « Bonus/ » ses annexes.
  return !dirs.some((dir) => EXTRA.test(dir.replace(/\+\s*(?:bonus|extras?)\b/gi, '')));
}

export function videoChoices(files) {
  const choices = [];
  files.forEach((file, index) => {
    if (!isVideo(file)) return;
    const relative = (file.path || file.name).replace(/[\p{Cc}\p{Cf}]/gu, '')
      .split(/[/\\]/).filter((part) => part && part !== '.' && part !== '..' && !/^[a-z]:$/i.test(part)).join('/');
    const name = relative.length > 256 ? `…${relative.slice(-255)}`.toWellFormed() : relative;
    choices.push({ index, name, length: file.length });
  });
  return choices;
}

// Les marqueurs de saison peuvent être dans un dossier. Les numéros
// d'épisode, en revanche, ne sont lus que dans le nom du fichier.
function matchesEpisode(file, { season, episode, absolute }, single, collectNumber) {
  const parts = (file.path || file.name).replaceAll('_', ' ').split(/[/\\]/);
  // Un CRC comme [FF39E776] ressemble à un double épisode « 39E776 ».
  const stem = path.parse(parts.pop()).name.replace(/\[[a-f\d]{8}\]/gi, ' ');
  const seasons = new Set();
  for (const dir of parts) {
    const markers = [...dir.matchAll(SEASON)];
    // Un dossier commun « S01-S02 » ne précise pas la saison du fichier.
    if (markers.length === 1) seasons.add(Number(markers[0][1]));
  }
  for (const match of stem.matchAll(SEASON)) seasons.add(Number(match[1]));
  const numbers = new Set();
  let local = false;
  for (const match of stem.matchAll(EPISODE)) {
    if (match[1] || match[2]) {
      local = true;
      seasons.add(Number(match[1] || match[2]));
    }
    numbers.add(Number(match[3]));
  }
  if (seasons.size > 1 || (season != null && seasons.size && !seasons.has(season))) return false;
  if (episode == null && absolute == null) return single;

  // Un double épisode ou une plage n'identifie pas une vidéo unitaire.
  const withoutSeason = stem.replace(SEASON, ' ');
  if (/\d(?:e|\s*[-+&~]\s*e?)\d{1,5}(?:v\d+)?\b/i.test(withoutSeason)) return false;
  if (/\b(?:ep?|\d{1,3}x)?\d+\.\d+\b/i.test(withoutSeason.replace(/\[[^\]]*\]|\([^)]*\)/g, ' '))) return false;
  if (!numbers.size) {
    // Releases anime : « [Groupe] Titre - 05v2 [1080p] [CRC] ».
    const title = withoutSeason.replace(/\[(\d{1,4}(?:v\d+)?)\]/gi, ' $1 ')
      .replace(/\[[^\]]*\]|\([^)]*\)|\b[hx]\.?26[45]\b/gi, ' ').trim();
    for (const match of title.matchAll(/(?:^|[ .-])(\d{1,4})(?:v\d+)?(?=$|\s*-|[ .]+(?:\d{3,4}p|vostfr|multi|repack|web|bluray|bd|vf)\b)/gi)) {
      if (!/^(?:19\d\d|20\d\d|480|720|1080|2160)$/.test(match[1])) numbers.add(Number(match[1]));
    }
  }
  if (!numbers.size) return single;
  if (numbers.size !== 1) return false;
  // S02E17 n'est pas l'épisode 5 de la saison 2, même si son absolu est 17.
  if (local) return numbers.has(episode);
  if (collectNumber) {
    collectNumber(file, numbers.values().next().value);
    return false;
  }
  if (!seasons.size && absolute != null && !single) return numbers.has(absolute);
  return numbers.has(episode) || numbers.has(absolute);
}

export function pickVideoFile(files, target = {}) {
  if (target.fileIndex !== undefined) {
    const file = files[target.fileIndex];
    return Number.isSafeInteger(target.fileIndex) && isVideo(file) ? file : undefined;
  }
  const videos = files.filter(isVideo);
  if (target.season == null && target.episode == null && target.absolute == null) {
    return videos.length === 1 ? videos[0] : undefined;
  }
  // Un lot S02E01-21 peut contenir 01…21 ou 21…41. Le premier numéro
  // annoncé sert de repère pour les fichiers sans marqueur SxxExx.
  const { seasonStart, episode, absolute } = target;
  const plain = new Map();
  const collect = seasonStart > 0 && absolute > episode && videos.length > 1
    ? (file, number) => plain.set(file, number) : null;
  const matches = videos.filter((file) => matchesEpisode(file, target, videos.length === 1, collect));
  if (plain.size) {
    let first = Infinity;
    for (const n of plain.values()) first = Math.min(n, first);
    const wanted = first === seasonStart ? episode
      : first === seasonStart + absolute - episode ? absolute : null;
    for (const [file, n] of plain) if (n === wanted) matches.push(file);
  }
  return matches.length === 1 ? matches[0] : undefined;
}

export async function probeVideo(file, timeoutMs) {
  if (timeoutMs <= 0) return false;
  // WebTorrent 3 traite end=0 comme l'absence de borne.
  const stream = file.createReadStream({ start: 0, end: 1 });
  return new Promise((resolve) => {
    const finish = (ok) => {
      clearTimeout(timer);
      stream.destroy();
      resolve(ok);
    };
    const timer = setTimeout(() => finish(false), timeoutMs);
    stream.once('data', (data) => finish(data.length > 0));
    stream.once('error', () => finish(false));
    stream.once('close', () => finish(false));
  });
}

function parseRange(header, length) {
  const match = /^bytes=(\d*)-(\d*)$/.exec(header);
  if (!match || (!match[1] && !match[2])) return null;
  if (!match[1]) {
    const suffix = Number(match[2]);
    return suffix > 0 ? [Math.max(0, length - suffix), length - 1] : null;
  }
  const start = Number(match[1]);
  const end = match[2] ? Math.min(Number(match[2]), length - 1) : length - 1;
  return start <= end ? [start, end] : null;
}

export function serveFile(entry, req, res) {
  const { file } = entry;
  entry.lastAccess = Date.now();
  const headers = {
    'Content-Length': file.length,
    'Content-Type': mimeType(file),
    'Accept-Ranges': 'bytes',
  };
  if (req.method === 'HEAD') {
    res.writeHead(200, headers);
    return res.end();
  }

  const range = req.headers.range;
  const bounds = range ? parseRange(range, file.length) : [0, file.length - 1];
  if (!bounds) {
    res.writeHead(416, { 'Content-Range': `bytes */${file.length}` });
    return res.end();
  }
  const [start, end] = bounds;
  if (range) {
    headers['Content-Range'] = `bytes ${start}-${end}/${file.length}`;
    headers['Content-Length'] = end - start + 1;
  }

  entry.readers += 1;
  let stream;
  try {
    stream = file.createReadStream({ start, end: end || Math.min(1, file.length - 1) });
  } catch {
    entry.readers -= 1;
    res.writeHead(503);
    return res.end();
  }
  res.writeHead(range ? 206 : 200, headers);
  const finished = () => {
    entry.readers -= 1;
    entry.lastAccess = Date.now();
  };
  if (end === 0 && file.length > 1) {
    let remaining = 1;
    const firstByte = new Transform({
      transform(chunk, _encoding, done) {
        const output = chunk.subarray(0, remaining);
        remaining -= output.length;
        done(null, output);
      },
    });
    pipeline(stream, firstByte, res, finished);
  } else {
    pipeline(stream, res, finished);
  }
}
