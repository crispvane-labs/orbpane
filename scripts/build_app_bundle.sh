#!/usr/bin/env bash
set -euo pipefail

CONFIG="${1:-debug}"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
SCRATCH_DIR="/tmp/orbpane-build"
APP_BUNDLE="$ROOT_DIR/build/OrbPane.app"

mkdir -p /tmp/orbpane-clang-cache /tmp/orbpane-tmp "$SCRATCH_DIR"
cd "$ROOT_DIR"

TMPDIR=/tmp/orbpane-tmp CLANG_MODULE_CACHE_PATH=/tmp/orbpane-clang-cache \
  swift build --disable-sandbox --scratch-path "$SCRATCH_DIR" -c "$CONFIG"

BIN_PATH="$(TMPDIR=/tmp/orbpane-tmp CLANG_MODULE_CACHE_PATH=/tmp/orbpane-clang-cache \
  swift build --disable-sandbox --scratch-path "$SCRATCH_DIR" -c "$CONFIG" --show-bin-path)/OrbPane"

rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/OrbPane"
cp "$ROOT_DIR/Resources/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
cp "$ROOT_DIR/Resources/PrivacyInfo.xcprivacy" "$APP_BUNDLE/Contents/Resources/PrivacyInfo.xcprivacy"
if [ -f "$ROOT_DIR/Resources/AppIcon.icns" ]; then
  cp "$ROOT_DIR/Resources/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
fi

codesign --force --sign - "$APP_BUNDLE" >/dev/null 2>&1 || true

echo "Built macOS app bundle: $APP_BUNDLE"
