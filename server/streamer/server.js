// Passerelle BitTorrent → HTTP.
//
// mpv — le moteur derrière `media_kit` côté application — ne sait pas
// résoudre un lien `magnet:`. Il lui faut une URL qu'il puisse lire, et
// surtout dans laquelle il puisse se déplacer. Ce service tient ce rôle :
// il rejoint l'essaim, choisit le fichier vidéo, et l'expose en HTTP avec
// les requêtes `Range`.
//
// Aucun transcodage. mpv lit nativement le MKV, le H.264 et le HEVC ; le
// convertir brûlerait le processeur du NAS pour rien. On sert les octets
// tels quels, et le lecteur fait son travail.
//
// Un seul client WebTorrent porte tous les torrents en cours. Un processus
// par magnet ne tiendrait pas : chacun rouvrirait ses connexions à l'essaim
// et rien ne serait mutualisé.
//
//   POST /streams            {magnet, …} → prépare la vidéo ou liste les choix
//   GET  /streams/:hash[/:index] ?token=… → la vidéo, en 206 si Range
//   GET  /health                       → sonde de conteneur
//
// Le chemin de lecture est signé : ce service est joignable depuis
// l'extérieur (le lecteur y accède en direct), il ne doit pas devenir un
// relais ouvert. La signature est émise par l'API, qui, elle, authentifie.

import crypto from 'node:crypto';
import { mkdtempSync, rmSync } from 'node:fs';
import http from 'node:http';
import os from 'node:os';
import path from 'node:path';
import process from 'node:process';
import WebTorrent from 'webtorrent';
import { pickVideoFile, probeVideo, serveFile, videoChoices } from './video.js';

const DESKTOP = process.argv.includes('--desktop');
const HOST = DESKTOP ? '127.0.0.1' : '0.0.0.0';
const PORT = DESKTOP ? 0 : Number.parseInt(process.env.STREAMER_PORT ?? '8002', 10);
const SECRET = process.env.STREAMER_SECRET ?? '';
// Échappatoire explicite pour le développement local. Sans elle, un secret
// absent faisait passer *toutes* les vérifications : une faute de frappe dans
// le nom de la variable d'environnement ouvrait le service en grand, sans que
// rien ne le signale.
const ALLOW_INSECURE = !DESKTOP && process.env.STREAMER_ALLOW_INSECURE === '1';

if (!SECRET && !ALLOW_INSECURE) {
  // `console.error` et non `log` : ce dernier est défini plus bas, et une
  // `const` n'est pas hissée.
  console.error(
    JSON.stringify({
      event: 'fatal_no_secret',
      message:
        'STREAMER_SECRET est vide. Ce service télécharge et sert des torrents : ' +
        'démarrer sans secret en ferait un relais ouvert. Définissez STREAMER_SECRET, ' +
        'ou STREAMER_ALLOW_INSECURE=1 pour un développement local assumé.',
      at: new Date().toISOString(),
    }),
  );
  process.exit(1);
}
const DOWNLOAD_DIR = DESKTOP
  ? mkdtempSync(path.join(os.tmpdir(), 'nyanim-torrents-'))
  : process.env.STREAMER_DOWNLOAD_DIR ?? path.join(os.tmpdir(), 'anima-torrents');
if (DESKTOP) {
  process.once('exit', () => {
    try { rmSync(DOWNLOAD_DIR, { recursive: true, force: true, maxRetries: 3 }); }
    catch { log('desktop_cache_cleanup_failed'); }
  });
}
// Au-delà, un torrent que plus personne ne lit est abandonné : sans cela le
// NAS finirait par semer l'intégralité du catalogue consulté.
const IDLE_TIMEOUT_MS = Number.parseInt(process.env.STREAMER_IDLE_MS ?? (DESKTOP ? '120000' : '900000'), 10);
// Métadonnées et premier octet partagent le même délai, avant celui du proxy.
const configuredTimeout = Number.parseInt(process.env.STREAMER_METADATA_MS ?? '', 10);
const PREPARE_TIMEOUT_MS = configuredTimeout > 0 ? Math.min(configuredTimeout, 42000) : 42000;
/**
 * Ce qu'on rapatrie d'office à chaque extrémité du fichier, avant même que le
 * lecteur ne demande quoi que ce soit.
 *
 * Un MKV range son index de recherche (Cues) à la **fin** du fichier dans la
 * grande majorité des releases. mpv lit donc l'en-tête, saute à la fin pour
 * l'index, puis revient au début : trois allers-retours, dont deux sur des
 * morceaux que personne n'a encore demandés à l'essaim. C'est là que
 * passaient les quinze à trente secondes d'écran noir — pas dans le décodage.
 *
 * Quatre mégaoctets couvrent l'en-tête et l'index de n'importe quel épisode,
 * et se téléchargent pendant que le lecteur ouvre encore la connexion.
 */
const WARMUP_BYTES = Number.parseInt(process.env.STREAMER_WARMUP_BYTES ?? '4194304', 10);

const log = (event, extra = {}) =>
  console.log(JSON.stringify({ event, ...extra, at: new Date().toISOString() }));

// Découverte locale et traversée de NAT coupées : dans un conteneur, aucune
// des trois ne sert. LSD cherche des pairs sur un réseau local qui n'existe
// pas, uPnP et NAT-PMP réclament une passerelle qui ne répondra jamais — et
// c'est LSD qui accumulait les écouteurs `Ssdp` (`MaxListenersExceededWarning`,
// onze écouteurs cumulés) jusqu'à faire tomber le processus sur un
// `Reached heap limit — JavaScript heap out of memory` à 503 Mo.
const client = new WebTorrent({ lsd: false, natUpnp: false, natPmp: false });
client.on('error', (err) => log('client_error', { message: err?.message ?? String(err) }));

// Métadonnées communes à tout le pack ; sonde et lecteurs propres à chaque fichier.
const packs = new Map();
const preparations = new Map();
const TARGET_FIELDS = ['season', 'episode', 'absolute', 'fileIndex'];
// mpv peut rester en pause ou lire son tampon sans ouvrir de requête HTTP.
let desktopStream;

class SourceError extends Error {}

function sign(value, expiresAt) {
  return crypto
    .createHmac('sha256', SECRET)
    .update(`${value}.${expiresAt}`)
    .digest('hex');
}

/**
 * Vérifie un jeton `<expiration>.<signature>`.
 *
 * Comparaison à temps constant : un `===` sur une signature laisse fuir sa
 * valeur par le temps de réponse.
 */
function verify(value, token) {
  if (ALLOW_INSECURE && !SECRET) return true; // développement local assumé
  if (typeof token !== 'string') return false;

  const [expiresAt, signature] = token.split('.');
  if (!expiresAt || !signature) return false;
  if (Number.parseInt(expiresAt, 10) * 1000 < Date.now()) return false;

  const expected = sign(value, expiresAt);
  const a = Buffer.from(signature, 'utf8');
  const b = Buffer.from(expected, 'utf8');
  return a.length === b.length && crypto.timingSafeEqual(a, b);
}

/**
 * Ajoute le torrent s'il est inconnu, et attend ses métadonnées.
 *
 * `client.get` est **asynchrone** depuis WebTorrent 3 : l'appeler sans
 * `await` rend une promesse, qui est toujours vraie — le torrent n'était
 * donc jamais ajouté, et la promesse se voyait traitée comme un torrent.
 */
async function prepare(magnet, target, position) {
  const deadline = performance.now() + PREPARE_TIMEOUT_MS;
  const hash = /^magnet:\?/i.test(magnet)
    ? new URLSearchParams(magnet.slice(8)).getAll('xt').find((xt) => /^urn:btih:/i.test(xt))
    : null;
  const key = hash?.toLowerCase() ?? magnet;
  let pending = preparations.get(key);
  if (!pending) {
    pending = preparePack(magnet, deadline).finally(() => preparations.delete(key));
    preparations.set(key, pending);
  }
  const pack = await pending;
  pack.lastAccess = Date.now();
  const { torrent, entries, probes } = pack;
  const file = pickVideoFile(torrent.files, target);
  if (!file) {
    if (target?.fileIndex !== undefined) return { status: 400, body: { error: 'Index vidéo invalide.' } };
    const files = videoChoices(torrent.files);
    if (!files.length) {
      if (!torrent.destroyed) torrent.destroy({ destroyStore: true });
      throw new SourceError("Aucune vidéo n'a été identifiée dans cette source.");
    }
    return { status: 409, body: { files } };
  }

  const index = torrent.files.indexOf(file);
  let entry = entries.get(index);
  if (!entry) {
    let probe = probes.get(index);
    if (!probe) {
      probe = probeVideo(file, deadline - performance.now()).then((ok) => {
        if (!ok || torrent.destroyed) {
          throw new SourceError("Aucun pair n'a fourni le début de la vidéo à temps.");
        }
        const ready = { file, readers: 0 };
        entries.set(index, ready);
        return ready;
      }).finally(() => {
        probes.delete(index);
        if (!torrent.destroyed && !entries.size && !probes.size) torrent.destroy({ destroyStore: true });
      });
      probes.set(index, probe);
    }
    entry = await probe;
  }
  entry.lastAccess = Date.now();
  if (DESKTOP) desktopStream = entry;
  const body = { infoHash: torrent.infoHash, name: file.name, length: file.length };
  if (target) {
    entry.indexed = true;
    body.fileIndex = index;
  } else {
    pack.legacy = entry;
  }
  warmUp(file, position);
  return { status: 200, body };
}

function addPack(magnet) {
  // Sur le bureau, le répertoire éphémère démarre vide. Déclarer zéro pièce
  // acquise évite à WebTorrent de lire tout le pack sur disque avant « ready ».
  // La taille du bitfield (ArrayLike) n'est connue qu'après les métadonnées.
  // Les pièces reçues restent vérifiées, contrairement à skipVerify.
  let torrent;
  const empty = {
    get length() { return Math.ceil((torrent?.pieces?.length ?? 0) / 8); },
  };
  torrent = client.add(magnet, {
    path: DOWNLOAD_DIR,
    deselect: true,
    ...(DESKTOP ? { addUID: true, bitfield: empty } : {}),
  });
  return torrent;
}

async function preparePack(magnet, deadline) {
  const torrent = (await client.get(magnet)) ?? addPack(magnet);
  try {
    if (!torrent.ready) {
      await new Promise((resolve, reject) => {
        const cleanup = () => {
          clearTimeout(timer);
          torrent.off('ready', ready);
          torrent.off('error', failed);
          torrent.off('close', closed);
        };
        const ready = () => { cleanup(); resolve(); };
        const failed = (error) => { cleanup(); reject(error); };
        const closed = () => failed(new SourceError('La source est devenue indisponible.'));
        const timer = setTimeout(() => failed(new SourceError(
          "Aucun pair n'a fourni les métadonnées à temps.",
        )), Math.max(1, deadline - performance.now()));
        torrent.once('ready', ready);
        torrent.once('error', failed);
        torrent.once('close', closed);
      });
    }
    const cached = packs.get(torrent.infoHash);
    if (cached?.torrent === torrent) return cached;
    const pack = { torrent, entries: new Map(), probes: new Map(), lastAccess: Date.now() };
    packs.set(torrent.infoHash, pack);
    torrent.once('close', () => {
      if (packs.get(torrent.infoHash) === pack) packs.delete(torrent.infoHash);
      for (const entry of pack.entries.values()) {
        if (desktopStream === entry) desktopStream = undefined;
      }
    });
    return pack;
  } catch (error) {
    if (!torrent.destroyed) torrent.destroy({ destroyStore: true });
    throw error;
  }
}

/**
 * Amorce le fichier là où la lecture va commencer, sans attendre le lecteur.
 *
 * Les flux sont lus puis jetés : ce qui compte n'est pas leur contenu mais
 * le fait que WebTorrent donne la priorité aux morceaux d'un intervalle
 * qu'on lit. Le temps que mpv ouvre sa connexion, l'en-tête et l'index sont
 * déjà là — ou en route.
 *
 * `position` est une **fraction** du fichier, entre 0 et 1, et non des
 * secondes : on ne connaît ici que `file.length`, en octets, jamais la durée
 * de la vidéo — l'apprendre supposerait de démultiplexer. Sans elle, seules
 * les deux extrémités étaient réchauffées, et reprendre un épisode à sa
 * douzième minute tombait entre les deux : l'essaim ne commençait à chercher
 * ces morceaux qu'au moment où mpv ouvrait sa connexion, d'où une reprise
 * bien plus lente qu'un démarrage.
 *
 * Les erreurs sont ignorées à dessein : un préchauffage qui échoue ne doit
 * jamais empêcher la lecture, il la rend seulement moins prompte.
 */
function warmUp(file, position = null) {
  const taille = Math.min(WARMUP_BYTES, Math.floor(file.length / 2));
  if (taille <= 0) return;

  const plages = [
    [0, taille - 1],
    [file.length - taille, file.length - 1],
  ];

  // Borné des deux côtés : une fraction de 0 ou de 1 retomberait sur une
  // extrémité déjà couverte, et un dépassement demanderait des octets qui
  // n'existent pas.
  if (typeof position === 'number' && position > 0 && position < 1) {
    const debut = Math.min(
      Math.max(Math.floor(file.length * position), 0),
      Math.max(file.length - taille, 0),
    );
    plages.push([debut, Math.min(debut + taille - 1, file.length - 1)]);
  }

  for (const [start, end] of plages) {
    try {
      const flux = file.createReadStream({ start, end });
      flux.on('error', () => flux.destroy());
      const timer = setTimeout(() => flux.destroy(), 10000);
      flux.once('close', () => clearTimeout(timer));
      flux.resume();
    } catch {
      // Rien à faire : voir plus haut.
    }
  }
  log('warmup_started', { name: file.name, bytes: taille, plages: plages.length });
}

function readJsonBody(req) {
  return new Promise((resolve, reject) => {
    let length = 0;
    const chunks = [];
    req.on('data', (chunk) => {
      // Un corps de requête n'a aucune raison de dépasser quelques kilo-octets.
      if (length > 8192) return;
      length += chunk.length;
      if (length > 8192) reject(new Error('Corps de requête trop volumineux.'));
      else chunks.push(chunk);
    });
    req.on('end', () => {
      try {
        const raw = Buffer.concat(chunks).toString('utf8');
        resolve(JSON.parse(raw || '{}'));
      } catch {
        reject(new Error('Corps de requête illisible.'));
      }
    });
    req.on('error', reject);
  });
}

function sendJson(res, status, payload) {
  const body = JSON.stringify(payload);
  res.writeHead(status, {
    'Content-Type': 'application/json; charset=utf-8',
    'Content-Length': Buffer.byteLength(body),
  });
  res.end(body);
}

const server = http.createServer(async (req, res) => {
  if (DESKTOP && req.headers.host !== `${HOST}:${server.address().port}`) {
    return sendJson(res, 403, { error: 'Adresse de lecture non autorisée.' });
  }
  let url;
  try {
    url = new URL(req.url, 'http://localhost');
  } catch {
    return sendJson(res, 400, { error: 'Adresse de lecture invalide.' });
  }

  // `/streams/health` : la sonde passe par le proxy, qui n'expose que le
  // préfixe `/streams`. Sans cet alias, vérifier la passerelle depuis
  // l'extérieur demandait une seconde règle de routage pour un chemin.
  if (url.pathname === '/health' || url.pathname === '/streams/health') {
    let streams = 0;
    for (const pack of packs.values()) streams += pack.entries.size;
    return sendJson(res, 200, { status: 'ok', streams, peers: client.torrents.length });
  }

  if (req.method === 'POST' && url.pathname === '/streams') {
    try {
      const request = await readJsonBody(req);
      const { magnet, position } = request ?? {};
      if (typeof magnet !== 'string' || !magnet.startsWith('magnet:')) {
        return sendJson(res, 400, { error: 'Lien magnet absent ou invalide.' });
      }
      const coordinates = Object.hasOwn(request, 'seasonStart') ? [...TARGET_FIELDS, 'seasonStart'] : TARGET_FIELDS;
      const fields = coordinates.filter((field) => Object.hasOwn(request, field));
      if (fields.some((field) => !Number.isSafeInteger(request[field]) || request[field] < 0)) {
        return sendJson(res, 400, { error: 'Coordonnées de lecture invalides.' });
      }
      // L’autorisation précède le contact avec l’essaim. Les champs absents
      // gardent leur place dans la signature ; zéro est un index valide.
      const signed = fields.length ? [magnet, ...coordinates.map((field) => request[field])].join('|') : magnet;
      if (!verify(signed, req.headers['x-anima-signature'])) {
        return sendJson(res, 403, { error: 'Préparation non autorisée.' });
      }
      if (DESKTOP && !hasBitTorrentHash(magnet)) {
        return sendJson(res, 400, { error: 'Empreinte BitTorrent absente ou invalide.' });
      }
      const { status, body } = await prepare(
        magnet,
        fields.length ? request : undefined,
        typeof position === 'number' && Number.isFinite(position) ? position : null,
      );
      return sendJson(res, status, body);
    } catch (err) {
      const sourceError = err instanceof SourceError;
      log('prepare_failed', { reason: sourceError ? 'source_unavailable' : 'gateway_error' });
      return sendJson(res, sourceError ? 422 : 502, {
        error: sourceError ? err.message : 'La passerelle ne peut pas préparer la lecture.',
      });
    }
  }

  const streamMatch = /^\/streams\/([0-9a-f]{40})(?:\/(0|[1-9]\d*))?$/.exec(url.pathname);
  if (streamMatch && (req.method === 'GET' || req.method === 'HEAD')) {
    const [, infoHash, index] = streamMatch;
    if (!verify(url.pathname.slice('/streams/'.length), url.searchParams.get('token'))) {
      return sendJson(res, 403, { error: 'Jeton de lecture invalide ou expiré.' });
    }
    const pack = packs.get(infoHash);
    const entry = index === undefined ? pack?.legacy : pack?.entries.get(Number(index));
    if (!entry || (index !== undefined && !entry.indexed)) {
      return sendJson(res, 404, { error: 'Ce flux n\'est pas préparé.' });
    }
    return serveFile(entry, req, res);
  }

  sendJson(res, 404, { error: 'Route inconnue.' });
});

function hasBitTorrentHash(magnet) {
  if (!magnet.startsWith('magnet:?')) return false;
  return new URLSearchParams(magnet.slice(8)).getAll('xt').some(
    (value) => /^urn:btih:(?:[0-9a-f]{40}|[a-z2-7]{32})$/i.test(value),
  );
}

// Ne retirer l'essaim qu'après son dernier fichier et sa dernière sonde.
// Une demande de choix garde les métadonnées le temps de répondre.
setInterval(() => {
  const now = Date.now();
  for (const [infoHash, pack] of packs) {
    for (const [index, entry] of pack.entries) {
      if (entry === desktopStream || entry.readers > 0 || now - entry.lastAccess < IDLE_TIMEOUT_MS) continue;
      log('stream_evicted', { infoHash, index });
      if (pack.legacy === entry) pack.legacy = undefined;
      pack.entries.delete(index);
      entry.file.deselect();
    }
    if (!pack.entries.size && !pack.probes.size && now - pack.lastAccess >= IDLE_TIMEOUT_MS) {
      pack.torrent.destroy({ destroyStore: true });
    }
  }
}, Math.min(60000, Math.max(1000, IDLE_TIMEOUT_MS))).unref();

server.listen(PORT, HOST, () => {
  if (DESKTOP) log('desktop_ready', { host: HOST, port: server.address().port });
  else log('listening', { port: PORT, downloadDir: DOWNLOAD_DIR });
});

let shuttingDown = false;
const shutdown = () => {
  if (shuttingDown) return;
  shuttingDown = true;
  server.close();
  if (DESKTOP) server.closeAllConnections();
  setTimeout(() => process.exit(0), 5000).unref();
  client.destroy(() => process.exit(0));
};
process.on('SIGTERM', shutdown);
process.on('SIGINT', shutdown);
if (DESKTOP) {
  // Le tube est fermé aussi lorsque Flutter est arrêté brutalement.
  process.stdin.on('end', shutdown);
  process.stdin.on('error', shutdown);
  process.stdin.resume();
}
