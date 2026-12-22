#!/bin/bash
set -euo pipefail
cache="$(cd "$1" && pwd)"
cd "$(dirname "$0")"
clang -O2 MonitorTests.c -framework AudioToolbox -framework AudioUnit -framework CoreAudio -o "$cache/test-monitor"
"$cache/test-monitor"
clang -O3 -c Audio.c -o "$cache/test-audio.o"
common=(-O -module-cache-path "$cache/modules" -import-objc-header Audio.h "$cache/test-audio.o" Session.swift Manuscript.swift Analysis.swift Capture.swift -framework AudioToolbox -framework AudioUnit -framework CoreAudio)
swiftc "${common[@]}" ProjectTests.swift -o "$cache/test-project"
"$cache/test-project"
swiftc "${common[@]}" Resume.swift Studio.swift ResumeTests.swift -o "$cache/test-resume"
"$cache/test-resume"
if [ "${LONG_TEST:-0}" = 1 ]; then
  dir="$(mktemp -d "$cache/long.XXXXXX")"
  swiftc "${common[@]}" LongTests.swift -o "$cache/test-long"
  "$cache/test-long" "$dir"
  ffprobe -v error -show_chapters -show_entries format=duration,size "$dir/RF64.wav"
fi
if [ ! -f "$cache/english.wav" ] || [ ! -f "$cache/german.wav" ]; then python3 fixtures.py "$cache"; fi
if [ ! -f "$cache/misread.wav" ] || [ ! -f "$cache/falsch.wav" ] || [ ! -f "$cache/prefix.wav" ]; then
  python3 fixtures.py "$cache" misread falsch prefix
fi
swiftc "${common[@]}" ManuscriptTests.swift -o "$cache/test-manuscript"
"$cache/test-manuscript" "$cache"
swiftc -O -module-cache-path "$cache/modules" Session.swift Manuscript.swift Analysis.swift Tests.swift -o "$cache/test-audio"
"$cache/test-audio" "$cache"
python3 verify.py "$cache"
