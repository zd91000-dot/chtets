#!/bin/bash
# Загружает движок синтеза и голоса. Запускается на сборочной машине macOS.
set -euo pipefail
cd "$(dirname "$0")/.."
BASE=https://github.com/k2-fsa/sherpa-onnx/releases/download
FW=sherpa-onnx-v1.13.8-ios-shared-onnxruntime-static.xcframework.zip
SHA=e259a7d3b38ad7dec49bb078252a30bb42ede8355e2bb130cf8c1c78ed131f75
rm -rf Vendor && mkdir -p Vendor/Voices
TMP=$(mktemp -d)
python3 -m venv "$TMP/py" && "$TMP/py/bin/pip" install -q numpy onnx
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
silero() {
  # Модель Silero v5_6_ru, разобранная на части проектом RuOnix TTS.
  local url=https://github.com/kobrarus-ops/ruonix/releases/download/v1.1.7-ruonix.1
  mkdir "$TMP/silero" Vendor/Voices/silero
  for k in dur_predictor pitch_predictor acoustic vocoder; do get "$url/${k}_v5_6_ru.onnx" "$TMP/silero/$k.onnx"; done
  (cd "$TMP/silero" && shasum -a 256 -c - <<'X'
0c2b7aa3ecf4b7288ea158228ada75eb966b8a10b5bf38bb1445498247d95c0c  dur_predictor.onnx
b280b2bd65a0f36f750fe9de80a37c605c2af29b97a4d2cd90308c88a920346c  pitch_predictor.onnx
da129dfadbd10741d836b9401508a257e24615d9d60af03811549a8f14bf6a57  acoustic.onnx
d3428c7307f7c92238ebdab55f984fe984da8c88de4a03df1c191008c79681f0  vocoder.onnx
X
  )
  "$PY" scripts/make_silero.py "$TMP/silero" Vendor/Voices/silero
}
ort() {
  get https://github.com/csukuangfj/onnxruntime-libs/releases/download/v1.28.2/onnxruntime-ios-static-xcframework-1.28.2.xcframework.zip "$TMP/ort.zip"
  echo "2c2299acbb461d26d4bac4bc85985d40e7c7177ed6072703ae0846d88b0b4599  $TMP/ort.zip" | shasum -a 256 -c -
  mkdir "$TMP/ort" && unzip -q "$TMP/ort.zip" -d "$TMP/ort"
  mv "$(find "$TMP/ort" -name '*.xcframework' -type d | head -1)" Vendor/onnxruntime.xcframework
}
silero & G=$!
ort & H=$!
live & E=$!
vlc & F=$!
for p in $A $B $C $D $E $F $G $H; do wait "$p"; done
# Быстрые голоса только русские, остальные языки espeak-ng не нужны. Словарь ru_dict – свой, из папки Espeak.
E=Vendor/Voices/espeak-ng-data
mkdir -p $E/lang/zle
for f in phondata phonindex phontab intonations lang/zle/ru; do mv "$TMP/irina/espeak-ng-data/$f" $E/$f; done
rm -rf "$TMP"
find Vendor -maxdepth 3 -name '*.plist' -o -maxdepth 3 -name '*.onnx' | sort
du -sh Vendor
