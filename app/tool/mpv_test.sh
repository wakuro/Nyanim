#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
fixture=$(mktemp -d)
trap 'rm -rf "$fixture"' EXIT
export NYANIM_TEST_MPV_FILM="$fixture/film.mkv"
# Mire, deux tonalités et une piste de sous-titres pour exercer le vrai lecteur.
printf '1\n00:00:00,100 --> 00:00:05,900\nLecture en français\n' > "$fixture/fr.srt"
ffmpeg -loglevel error -f lavfi -i testsrc2=size=320x180:rate=24 \
  -f lavfi -i sine=frequency=880 -f lavfi -i sine=frequency=440 \
  -i "$fixture/fr.srt" -map 0:v -map 1:a -map 2:a -map 3:s \
  -t 6 -c:v libx264 -g 24 -c:a aac -c:s srt \
  -metadata:s:a:0 language=jpn -metadata:s:a:1 language=fra \
  -metadata:s:s:0 language=fra "$NYANIM_TEST_MPV_FILM"
flutter test --no-pub -r expanded test/data/local_torrent_engine_test.dart --plain-name libmpv
