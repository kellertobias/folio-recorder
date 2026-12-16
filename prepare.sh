#!/bin/bash
# Keep generated assets outside the checkout.
set -euo pipefail
cd "$(dirname "$0")"
cache="${1:-$(mktemp -d /private/tmp/folio-build.XXXXXX)}"
mkdir -p "$cache"
cache="$(cd "$cache" && pwd)"
echo "Build directory: $cache"
if [ ! -f "$cache/ggml-base.bin" ]; then
  curl -fLSs --retry 2 https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-base.bin -o "$cache/ggml-base.bin"
fi
echo "60ed5bc3dd14eea856493d334349b405782ddcaf0028d4b5df4088345fba2efe  $cache/ggml-base.bin" | shasum -a 256 -c -
bash bundle-engine.sh "$cache"
swift -module-cache-path "$cache/modules" Icon.swift "$cache/Folio.iconset"
python3 icon.py "$cache"
bash build.sh "$cache/Folio Recorder.app" "$cache"
echo "$cache/Folio Recorder.app"
