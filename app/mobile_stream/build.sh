#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
export CGO_ENABLED=1 GOARCH=arm64
flags=(-mod=readonly -trimpath -tags nosqlite,purego_utp -ldflags='-s -w')
case "${1:-}" in
  android)
    ndk=${ANDROID_NDK_HOME:-${ANDROID_HOME:?}/ndk/28.2.13676358}
    host=linux-x86_64
    if [[ $(uname -s) == Darwin ]]; then host=darwin-x86_64; fi
    export GOOS=android CC="$ndk/toolchains/llvm/prebuilt/$host/bin/aarch64-linux-android24-clang"
    export CGO_LDFLAGS='-Wl,-z,max-page-size=16384'
    out=../android/app/src/main/jniLibs/arm64-v8a
    mkdir -p "$out"
    # anet (dépendance de Pion) requiert cette option sur Android depuis Go 1.23.
    go build "${flags[@]}" -ldflags='-s -w -checklinkname=0' -buildmode=c-shared -o "$out/libnyanim.so" .
    rm -f "$out/libnyanim.h"
    ;;
  ios)
    export GOOS=ios CC="$(xcrun --sdk iphoneos --find clang)"
    export CGO_CFLAGS="-isysroot $(xcrun --sdk iphoneos --show-sdk-path) -arch arm64 -miphoneos-version-min=15.0"
    export CGO_LDFLAGS="$CGO_CFLAGS"
    go build "${flags[@]}" -buildmode=c-archive -o ../ios/Flutter/libnyanim.a .
    ;;
  *) echo 'Usage: bash mobile_stream/build.sh android|ios' >&2; exit 2 ;;
esac
