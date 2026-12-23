#!/bin/bash
# Выводит ошибки сборки на страницу запуска GitHub, по 12 в сообщении.
grep -E 'error:|Undefined symbol|ld: |TEST FAILED|BUILD FAILED' "$1" | sed "s#$PWD/##g" | cut -c1-700 | awk '!seen[$0]++' | head -96 |
  awk '{gsub(/%/,"%25"); b=b $0 "%0A"; if (NR%12==0) {print "::error::" b; b=""}} END {if (b!="") print "::error::" b}'
exit 0
