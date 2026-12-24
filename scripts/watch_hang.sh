#!/bin/bash
# Если журнал тестов долго молчит, снимает стек зависшей программы.
n=0
while sleep 10; do
  [ -f out/test.log ] || continue
  age=$(( $(date +%s) - $(stat -f %m out/test.log) ))
  if [ $age -gt 100 ] && [ $n -lt 4 ] && pgrep -x BookVoice >/dev/null; then
    n=$((n+1))
    grep -E "Test Case.*started" out/test.log | tail -1 > out/hang$n.txt
    sample "$(pgrep -x BookVoice | head -1)" 2 -mayDie -file out/s.txt >/dev/null 2>&1
    sed -n '/^Call graph/,/^Total number/p' out/s.txt >> out/hang$n.txt
    touch out/test.log
  fi
done
