#!/usr/bin/env bash
# Makes libatto-app.a, an app's Atto process as a library, for the iOS Simulator.
# Usage: build-atto-app.sh APP.ll ATTO_LLVM_CHECKOUT OUTPUT_FOLDER
set -euo pipefail
[ "$#" = 3 ] || { echo "usage: $0 APP.ll ATTO_LLVM_CHECKOUT OUTPUT_FOLDER" >&2; exit 2; }
mkdir -p "$3"
out="$(cd "$3" && pwd -P)"
sdk="$(xcrun --sdk iphonesimulator --show-sdk-path)"
for name in clang clang++; do
  tool="$(xcrun --sdk iphonesimulator --find "$name")"
  printf '#!/bin/sh\nexec "%s" -target %s -isysroot "%s" "$@"\n' "$tool" "$(uname -m)-apple-ios16.0-simulator" "$sdk" > "$out/$name"
  chmod +x "$out/$name"
done
# The IR names the computer it was made on; clang uses the Simulator's target instead.
grep -v '^target ' "$1" > "$out/app.ll"
"$out/clang" -Wno-override-module -O2 -fPIC -c "$out/app.ll" -o "$out/app.o"
ATTO_APP_HOST=1 CLANG="$out/clang" CXX="$out/clang++" bash "$2/scripts/build-native-source-cli.sh" "$out/app.o" "$out"
