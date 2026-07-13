#!/bin/zsh
set -e
ROOT="$(cd "$(dirname "$0")" && pwd)"
export CLANG_MODULE_CACHE_PATH="$ROOT/.cache/clang"
export SWIFTPM_MODULECACHE_OVERRIDE="$ROOT/.cache/swiftpm"
mkdir -p "$CLANG_MODULE_CACHE_PATH" "$SWIFTPM_MODULECACHE_OVERRIDE"
APP_SUPPORT="$HOME/Library/Application Support/Musa"
MODEL="$APP_SUPPORT/models/ggml-small.en.bin"
mkdir -p "$APP_SUPPORT/models"
if [[ ! -f "$MODEL" ]]; then
  echo "Musa: downloading the open-source Whisper small.en model (466 MB, one time only)…"
  curl -L --fail --progress-bar "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-small.en.bin" -o "$MODEL.part"
  mv "$MODEL.part" "$MODEL"
fi
if [[ ! -x "$ROOT/.build/release/Musa" ]]; then
  echo "Musa: building the native app…"
  cd "$ROOT"
  swift build -c release
fi
APP="$ROOT/Musa.app"
mkdir -p "$APP/Contents/MacOS"
cp "$ROOT/.build/release/Musa" "$APP/Contents/MacOS/Musa"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
codesign --force --deep --sign - "$APP" >/dev/null
open "$APP"
