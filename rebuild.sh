#!/bin/bash
# Reuse the model, engine and icon from a downloaded release.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
cache="$(mktemp -d /private/tmp/folio-rebuild.XXXXXX)"
cp -R "$1/Contents/Resources/engine" "$cache/"
cp "$1/Contents/Resources/ggml-base.bin" "$1/Contents/Resources/Folio.icns" "$cache/"
cd "$here"
bash build.sh "$cache/Folio Recorder.app" "$cache"
echo "$cache/Folio Recorder.app"
