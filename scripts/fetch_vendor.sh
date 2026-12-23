#!/bin/bash
# Загружает движок синтеза и голоса. Запускается на сборочной машине macOS.
set -euo pipefail
cd "$(dirname "$0")/.."
BASE=https://github.com/k2-fsa/sherpa-onnx/releases/download
FW=sherpa-onnx-v1.13.8-ios-shared-onnxruntime-static.xcframework.zip
SHA=e259a7d3b38ad7dec49bb078252a30bb42ede8355e2bb130cf8c1c78ed131f75
rm -rf Vendor && mkdir -p Vendor/Voices
TMP=$(mktemp -d)
get() { curl -fsSL --retry 4 -o "$2" "$1"; }

get "$BASE/xcframework/$FW" "$TMP/fw.zip"
echo "$SHA  $TMP/fw.zip" | shasum -a 256 -c -
mkdir "$TMP/fw" && unzip -q "$TMP/fw.zip" -d "$TMP/fw"
mv "$(find "$TMP/fw" -name '*.xcframework' -type d | head -1)" Vendor/sherpa-onnx.xcframework

voice() {
  local name=$1 key=$2 dir="$TMP/$2"
  mkdir "$dir"
  get "$BASE/tts-models/vits-piper-$name-medium.tar.bz2" "$dir.tar.bz2"
  tar xjf "$dir.tar.bz2" -C "$dir" --strip-components 1
  mkdir "Vendor/Voices/$key"
  mv "$dir/$name-medium.onnx" "Vendor/Voices/$key/model.onnx"
  mv "$dir/tokens.txt" "Vendor/Voices/$key/"
}
voice ru_RU-irina irina & A=$!
voice ru_RU-dmitri dmitri & B=$!
voice ru_RU-ruslan ruslan & C=$!
voice ru_RU-denis denis & D=$!
voice en_US-amy amy & E=$!
voice en_US-ryan ryan & F=$!
for p in $A $B $C $D $E $F; do wait "$p"; done
mv "$TMP/irina/espeak-ng-data" Vendor/Voices/espeak-ng-data
rm -rf "$TMP"
find Vendor -maxdepth 3 -name '*.plist' -o -maxdepth 3 -name '*.onnx' | sort
du -sh Vendor
