#!/usr/bin/env bash
# Builds "Cachalot.app" into ./build. Needs only the Xcode Command Line Tools.
#   SIGN_IDENTITY  code-signing identity (default: "Cachalot Dev", else ad-hoc)
#   VERSION        marketing version (default: from git tag, else 0.0.0)
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${VERSION:-$(git describe --tags --abbrev=0 2>/dev/null | sed 's/^v//' || true)}"
VERSION="${VERSION:-0.0.0}"
BUILD="$(git rev-list --count HEAD 2>/dev/null || echo 1)"
APP="build/Cachalot.app"

swift build -c release --arch arm64
BIN="$(swift build -c release --arch arm64 --show-bin-path)/Cachalot"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Cachalot"
sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD/" Resources/Info.plist > "$APP/Contents/Info.plist"
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns "$APP/Contents/Resources/"
plutil -lint "$APP/Contents/Info.plist" >/dev/null

IDENTITY="${SIGN_IDENTITY:-Cachalot Dev}"
if ! security find-certificate -c "$IDENTITY" >/dev/null 2>&1 && [ "$IDENTITY" != "-" ]; then
  echo "warning: identity '$IDENTITY' not found; signing ad-hoc (permissions reset on every build)." >&2
  echo "         run scripts/make-cert.sh once to fix that." >&2
  IDENTITY="-"
fi
codesign --force --options runtime --timestamp=none \
  --entitlements Resources/Cachalot.entitlements --sign "$IDENTITY" "$APP"
codesign --verify --strict "$APP"
echo "Built $APP ($VERSION, signed: $IDENTITY)"
