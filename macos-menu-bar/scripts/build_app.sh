#!/bin/zsh
set -euo pipefail

APP_NAME="Codex Usage Monitor"
EXECUTABLE_NAME="CodexUsageMonitor"
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$ROOT_DIR/build"
APP_PATH="$BUILD_DIR/$APP_NAME.app"
CONTENTS_DIR="$APP_PATH/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"

rm -rf "$APP_PATH"
mkdir -p "$MACOS_DIR"

swiftc \
  -O \
  -target arm64-apple-macosx13.0 \
  "$ROOT_DIR/Sources/CodexUsageMonitor.swift" \
  -o "$MACOS_DIR/$EXECUTABLE_NAME" \
  -framework AppKit \
  -framework Foundation

cp "$ROOT_DIR/Info.plist" "$CONTENTS_DIR/Info.plist"
chmod +x "$MACOS_DIR/$EXECUTABLE_NAME"

if command -v codesign >/dev/null 2>&1; then
  codesign --force --deep --sign - "$APP_PATH" >/dev/null
fi

echo "$APP_PATH"
