#!/usr/bin/env bash
set -euo pipefail

bundle=$1
runtime=$2
entitlements="$(cd "$(dirname "$0")" && pwd)/Runner/Node.entitlements"

helper="$bundle/Contents/Helpers/nyanim-node-arm64"
resources="$bundle/Contents/Resources/nyanim-streamer/arm64"
mkdir -p "$(dirname "$helper")" "$resources"
cp "$runtime/node" "$helper"
chmod 755 "$helper"
cp "$runtime/NODE-LICENSE" "$runtime/package.json" "$runtime/server.js" "$runtime/video.js" "$resources/"
ditto "$runtime/node_modules" "$resources/node_modules"
codesign --force --sign - --entitlements "$entitlements" "$helper"

while IFS= read -r -d '' binary; do
  codesign --force --sign - "$binary"
done < <(find "$resources" -type f \( -name '*.node' -o -name '*.dylib' \) -print0)
