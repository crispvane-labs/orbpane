#!/usr/bin/env bash
# Usage: build_app_bundle.sh [debug|release] [direct|mas]
#
# SIGN_IDENTITY   codesign identity: "Developer ID Application: …" for direct, "Apple Distribution: …"
#                 for mas. Default "-" (ad-hoc) is for local testing only and is refused for release
#                 unless ALLOW_ADHOC_RELEASE=1.
# PROVISION_PROFILE  optional .provisionprofile to embed (required for mas and for the data protection
#                 keychain).
set -euo pipefail

CONFIG="${1:-debug}"
CHANNEL="${2:-direct}"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"

case "$CONFIG" in debug|release) ;; *) echo "error: configuration must be debug or release" >&2; exit 2 ;; esac
case "$CHANNEL" in
  direct) ENTITLEMENTS_NAME="OrbPane-Direct.entitlements" ;;
  mas)    ENTITLEMENTS_NAME="OrbPane-MAS.entitlements" ;;
  *) echo "error: channel must be direct or mas" >&2; exit 2 ;;
esac
if [ "$CONFIG" = release ] && [ "$SIGN_IDENTITY" = "-" ] && [ "${ALLOW_ADHOC_RELEASE:-0}" != 1 ]; then
  echo "error: a release build needs SIGN_IDENTITY; an ad-hoc signature cannot be notarized or submitted" >&2
  exit 2
fi

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
ENTITLEMENTS="$ROOT_DIR/Config/$ENTITLEMENTS_NAME"
APP_BUNDLE="$ROOT_DIR/build/OrbPane.app"
# Private scratch space: a fixed path under /tmp could be created in advance by another local user.
WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/orbpane-build.XXXXXX")"
trap 'rm -rf "${WORK_DIR:?}"' EXIT

cd "$ROOT_DIR"

BUILD_ARGS=(--disable-sandbox --scratch-path "$WORK_DIR/build" -c "$CONFIG"
  # Keep the developer's home folder and user name out of the shipped binary.
  -Xswiftc -file-prefix-map -Xswiftc "$ROOT_DIR=."
  -Xswiftc -file-prefix-map -Xswiftc "$WORK_DIR=.")
swift build "${BUILD_ARGS[@]}"
BIN_PATH="$(swift build "${BUILD_ARGS[@]}" --show-bin-path)/OrbPane"

rm -rf "${APP_BUNDLE:?}"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"
cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/OrbPane"
cp "$ROOT_DIR/Resources/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
cp "$ROOT_DIR/Resources/PrivacyInfo.xcprivacy" "$APP_BUNDLE/Contents/Resources/PrivacyInfo.xcprivacy"
if [ -f "$ROOT_DIR/Resources/AppIcon.icns" ]; then
  cp "$ROOT_DIR/Resources/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
fi
if [ -n "${PROVISION_PROFILE:-}" ]; then
  cp "$PROVISION_PROFILE" "$APP_BUNDLE/Contents/embedded.provisionprofile"
fi

if [ "$CONFIG" = release ]; then
  strip -S -x "$APP_BUNDLE/Contents/MacOS/OrbPane"
  if strings -a "$APP_BUNDLE/Contents/MacOS/OrbPane" | grep -F -q "$HOME/"; then
    echo "error: the binary contains local paths under the home folder" >&2
    exit 1
  fi
fi

SIGN_ARGS=(--force --options runtime --entitlements "$ENTITLEMENTS" --sign "$SIGN_IDENTITY")
if [ "$SIGN_IDENTITY" != "-" ]; then
  SIGN_ARGS+=(--timestamp)
fi
codesign "${SIGN_ARGS[@]}" "$APP_BUNDLE"

# Fail here, not in App Store Connect or on a user's Mac.
codesign --verify --strict --verbose=2 "$APP_BUNDLE"
SIGNED_ENTITLEMENTS="$(codesign -d --entitlements :- "$APP_BUNDLE" 2>/dev/null)"
grep -q "com.apple.security.device.audio-input" <<<"$SIGNED_ENTITLEMENTS" || {
  echo "error: the signed app carries no entitlements" >&2; exit 1; }
if [ "$CHANNEL" = mas ]; then
  grep -q "com.apple.security.app-sandbox" <<<"$SIGNED_ENTITLEMENTS" || {
    echo "error: the Mac App Store build is not sandboxed" >&2; exit 1; }
fi

echo "Built $CONFIG/$CHANNEL app bundle: build/OrbPane.app"
