#!/bin/bash
# Уменьшенный снимок частями по 4000 знаков в сообщениях запуска (не больше 10 на шаг).
sips -s format jpeg -s formatOptions 40 --resampleWidth 340 "out/$1.png" --out "out/$1.jpg" >/dev/null || exit 0
base64 -i "out/$1.jpg" | tr -d '\n' | fold -w 4000 | head -10 | awk -v n="$1" '{printf "::notice title=shot-%s-%02d::%s\n", n, NR, $0}'
