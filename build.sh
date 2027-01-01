#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
app="$1/Contents"
cache="$2"
mkdir -p "$app/MacOS" "$app/Resources" "$cache/modules"
cp Info.plist "$app/"
cp LICENSE "$app/Resources/Folio-Recorder-LICENSE.txt"
cp "$cache/ggml-base.bin" "$app/Resources/"
cp -R "$cache/engine" "$app/Resources/"
if [ -e "$cache/Folio.icns" ]; then cp "$cache/Folio.icns" "$app/Resources"; fi
clang -target arm64-apple-macosx14.0 -Wall -O3 -c Audio.c -o "$cache/audio.o"
flags=(-O)
if [ "${3:-}" = test ]; then flags=(-D TEST_DESK); fi
swiftc -target arm64-apple-macosx14.0 -module-cache-path "$cache/modules" "${flags[@]}" -import-objc-header Audio.h "$cache/audio.o" Session.swift Manuscript.swift Analysis.swift Capture.swift Resume.swift Studio.swift Timeline.swift Views.swift App.swift -framework AudioToolbox -framework AudioUnit -framework CoreAudio -o "$app/MacOS/Folio"
codesign --force --deep --sign - "$1"
codesign --verify --deep --strict "$1"
