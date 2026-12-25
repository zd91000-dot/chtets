#!/bin/bash
set -uo pipefail
mkdir -p out
ID=$(xcrun simctl list devices available -j | python3 -c "
import json,sys
d=json.load(sys.stdin)['devices']
print([x['udid'] for k in sorted(d) if 'iOS' in k for x in d[k] if x['name'].startswith('iPhone')][-1])")
xcrun simctl boot "$ID"; xcrun simctl bootstatus "$ID"
bash scripts/watch_hang.sh &
WATCH=$!
xcodebuild -project BookVoice.xcodeproj -scheme BookVoice -destination "id=$ID" -derivedDataPath build CODE_SIGNING_ALLOWED=NO \
  -test-timeouts-enabled YES -default-test-execution-time-allowance 300 -maximum-test-execution-time-allowance 600 test > out/test.log 2>&1
STATUS=$?
kill $WATCH
grep -E "error:|Test Case.*(passed|failed)|TEST (SUCCEEDED|FAILED)" out/test.log
grep "^WEB " out/test.log | grep -v играет: | head -10 | sed 's/^/::notice title=web::/'
[ $STATUS -eq 0 ] || bash scripts/annotate.sh out/test.log
xcrun simctl install "$ID" build/Build/Products/Debug-iphonesimulator/BookVoice.app
xcrun simctl launch "$ID" app.chtets.reader; sleep 6
xcrun simctl io "$ID" screenshot out/library.png
xcrun simctl terminate "$ID" app.chtets.reader
xcrun simctl launch "$ID" app.chtets.reader -openReader; sleep 6
xcrun simctl io "$ID" screenshot out/reader.png
xcrun simctl terminate "$ID" app.chtets.reader
xcrun simctl launch "$ID" app.chtets.reader -openReader -backdrop; sleep 7
xcrun simctl io "$ID" screenshot out/backdrop.png
for s in music radio web webSearch playlist; do
  xcrun simctl terminate "$ID" app.chtets.reader
  xcrun simctl launch "$ID" app.chtets.reader -$s; sleep 14
  xcrun simctl io "$ID" screenshot out/$s.png
done
for s in video videoWeb videoFeed; do
  xcrun simctl terminate "$ID" app.chtets.reader
  xcrun simctl launch "$ID" app.chtets.reader -$s; sleep 16
  xcrun simctl io "$ID" screenshot out/$s.png
done
xcrun simctl terminate "$ID" app.chtets.reader
cp Tests/Video/long.mp4 /tmp/Проба.mp4
xcrun simctl launch "$ID" app.chtets.reader -videoPlay /tmp/Проба.mp4; sleep 9
xcrun simctl io "$ID" screenshot out/videoPlay.png
xcrun simctl terminate "$ID" app.chtets.reader
cp Tests/Audio/long.mp3 /tmp/Песня.mp3
for s in playDeck playModes; do
  xcrun simctl launch "$ID" app.chtets.reader -playSong /tmp/Песня.mp3 -$s; sleep 9
  xcrun simctl io "$ID" screenshot out/$s.png
  xcrun simctl terminate "$ID" app.chtets.reader
done
for s in shelves shelvesList; do
  xcrun simctl launch "$ID" app.chtets.reader -$s; sleep 9
  xcrun simctl io "$ID" screenshot out/$s.png
  xcrun simctl terminate "$ID" app.chtets.reader
done
xcrun simctl launch "$ID" app.chtets.reader -visual -visualMenu -scene 20; sleep 14
xcrun simctl io "$ID" screenshot out/visual.png
xcrun simctl terminate "$ID" app.chtets.reader
xcrun simctl launch "$ID" app.chtets.reader -visual -visualSettings -scene 22; sleep 12
xcrun simctl io "$ID" screenshot out/visualSettings.png
exit $STATUS
