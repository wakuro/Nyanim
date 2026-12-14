# Passerelle BitTorrent → HTTP.
#
# Debian et non Alpine, et ce n'est pas un détail : `webtorrent` tire
# `utp-native`, qui ne publie de binaire précompilé que pour la glibc. Sous
# musl, ce binaire se charge quand même — puis le processus meurt en
# *segmentation fault* dès qu'un torrent est ajouté, sans la moindre trace
# dans les journaux. La passerelle répondait donc à `/health` tout en étant
# incapable de préparer la moindre lecture.
FROM node:22-slim

WORKDIR /app

# Les dépendances d'abord : une modification du code n'invalide alors pas le
# cache d'installation.
COPY package.json package-lock.json* ./
RUN npm ci --omit=dev 2>/dev/null || npm install --omit=dev

COPY server.js video.js ./

# Les morceaux téléchargés vivent sur un volume : ils ne doivent ni gonfler
# l'image, ni survivre à une reconstruction.
ENV STREAMER_DOWNLOAD_DIR=/data/torrents
RUN mkdir -p /data/torrents && chown -R node:node /data

USER node
EXPOSE 8002

HEALTHCHECK --interval=15s --timeout=5s --retries=5 --start-period=15s \
  CMD node -e "fetch('http://127.0.0.1:8002/health').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))"

CMD ["node", "server.js"]
