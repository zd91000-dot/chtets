#!/bin/bash
set -uo pipefail
mkdir -p out
ID=$(xcrun simctl list devices available -j | python3 -c "
import json,sys
d=json.load(sys.stdin)['devices']
print([x['udid'] for k in sorted(d) if 'iOS' in k for x in d[k] if x['name'].startswith('iPhone')][-1])")
xcrun simctl boot "$ID"; xcrun simctl bootstatus "$ID"
xcodebuild -project BookVoice.xcodeproj -scheme BookVoice -destination "id=$ID" -derivedDataPath build CODE_SIGNING_ALLOWED=NO test > out/test.log 2>&1
STATUS=$?
grep -E "error:|Test Case.*(passed|failed)|TEST (SUCCEEDED|FAILED)" out/test.log
[ $STATUS -eq 0 ] || bash scripts/annotate.sh out/test.log
xcrun simctl install "$ID" build/Build/Products/Debug-iphonesimulator/BookVoice.app
xcrun simctl launch "$ID" app.chtets.reader; sleep 6
xcrun simctl io "$ID" screenshot out/library.png
xcrun simctl terminate "$ID" app.chtets.reader
xcrun simctl launch "$ID" app.chtets.reader -openReader; sleep 6
xcrun simctl io "$ID" screenshot out/reader.png
# Уменьшенные снимки в сообщениях запуска: их видно без скачивания архива.
for n in library reader; do
  sips -s format jpeg -s formatOptions 45 --resampleWidth 420 "out/$n.png" --out "out/$n.jpg" >/dev/null &&
    echo "::notice title=shot-$n::$(base64 -i "out/$n.jpg" | tr -d '\n')"
done
exit $STATUS
