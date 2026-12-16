#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
cache="$1"
mkdir -p "$cache/engine"
archive="$cache/whisper.tar.gz"
if [ ! -f "$archive" ]; then
  curl -fLSs --retry 2 https://codeload.github.com/ggml-org/whisper.cpp/tar.gz/refs/tags/v1.9.5 -o "$archive"
fi
echo "ff1a9053feb509ff9d7729703355541ae9690073a6b1c40eb692c962e0dc1720  $archive" | shasum -a 256 -c -
tar -xzf "$archive" -C "$cache"
src="$cache/whisper.cpp-1.9.5"
cmake -S "$src" -B "$cache/cmake" -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0 -DCMAKE_OSX_ARCHITECTURES=arm64 \
  -DBUILD_SHARED_LIBS=OFF -DGGML_NATIVE=OFF -DGGML_OPENMP=OFF -DGGML_METAL=OFF -DGGML_BLAS=OFF \
  -DGGML_CCACHE=OFF -DWHISPER_BUILD_TESTS=OFF -DWHISPER_BUILD_SERVER=OFF -DWHISPER_CURL=OFF
cmake --build "$cache/cmake" --target whisper-cli -j 6
cp "$cache/cmake/bin/whisper-cli" "$cache/engine/"
cp "$src/LICENSE" "$cache/engine/whisper.cpp-LICENSE.txt"
cp Whisper-model-LICENSE.txt "$cache/engine/"
codesign -fs - "$cache/engine/whisper-cli"
otool -L "$cache/engine/whisper-cli"
