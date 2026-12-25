#!/bin/bash
# Загружает движок синтеза и голоса. Запускается на сборочной машине macOS.
set -euo pipefail
cd "$(dirname "$0")/.."
BASE=https://github.com/k2-fsa/sherpa-onnx/releases/download
FW=sherpa-onnx-v1.13.8-ios-shared-onnxruntime-static.xcframework.zip
SHA=e259a7d3b38ad7dec49bb078252a30bb42ede8355e2bb130cf8c1c78ed131f75
rm -rf Vendor && mkdir -p Vendor/Voices
TMP=$(mktemp -d)
python3 -m venv "$TMP/py" && "$TMP/py/bin/pip" install -q numpy
PY="$TMP/py/bin/python3"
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
  "$PY" scripts/pack_voice.py "$dir/$name-medium.onnx" "Vendor/Voices/$key/model.pack"
  rm "$dir.tar.bz2" "$dir/$name-medium.onnx"
  mv "$dir/tokens.txt" "Vendor/Voices/$key/"
}
voice ru_RU-irina irina & A=$!
voice ru_RU-dmitri dmitri & B=$!
voice ru_RU-ruslan ruslan & C=$!
voice ru_RU-denis denis & D=$!
live() {
  get "$BASE/tts-models/sherpa-onnx-supertonic-3-tts-int8-2026-05-11.tar.bz2" "$TMP/st.tar.bz2"
  mkdir "$TMP/st" && tar xjf "$TMP/st.tar.bz2" -C "$TMP/st" --strip-components 1
  python3 scripts/mix_voices.py "$TMP/st/voice.bin" "$TMP/st/voice20.bin"
  mv "$TMP/st/voice20.bin" "$TMP/st/voice.bin"
  mv "$TMP/st" Vendor/Voices/supertonic
}
vlc() {
  get https://download.videolan.org/pub/cocoapods/prod/MobileVLCKit-3.7.5-a213fd11-6de05adc.tar.xz "$TMP/vlc.tar.xz"
  mkdir "$TMP/vlc" && tar xJf "$TMP/vlc.tar.xz" -C "$TMP/vlc"
  mv "$(find "$TMP/vlc" -name '*.xcframework' -type d | head -1)" Vendor/MobileVLCKit.xcframework
}
live & E=$!
vlc & F=$!
for p in $A $B $C $D $E $F; do wait "$p"; done
# Быстрые голоса только русские, остальные языки espeak-ng не нужны. Словарь ru_dict – свой, из папки Espeak.
E=Vendor/Voices/espeak-ng-data
mkdir -p $E/lang/zle
for f in phondata phonindex phontab intonations lang/zle/ru; do mv "$TMP/irina/espeak-ng-data/$f" $E/$f; done
rm -rf "$TMP"
find Vendor -maxdepth 3 -name '*.plist' -o -maxdepth 3 -name '*.onnx' | sort
du -sh Vendor
