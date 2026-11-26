#!/usr/bin/env bash
# Builds the iPhone app and installs it on a connected iPhone.
# Needs Xcode signed in with your Apple ID (Xcode → Settings → Accounts) and the phone in
# Developer Mode. With a free Apple ID the install lasts 7 days; run this again to renew.
#   TEAM=<team id> scripts/install-ios.sh   (the team is detected when you have one)
set -euo pipefail
cd "$(dirname "$0")/../iOS"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

TEAM="${TEAM:-$(security find-identity -v -p codesigning | grep -oE '"Apple Development: [^"]+\(([A-Z0-9]{10})\)"' | head -1 | grep -oE '\([A-Z0-9]{10}\)' | tr -d '()' || true)}"
if [ -z "$TEAM" ]; then
  echo "No Apple Development certificate found. Open Xcode → Settings → Accounts, sign in, then run again" >&2
  echo "(or pass TEAM=<your team id>)." >&2
  exit 1
fi

DEVICE="${DEVICE:-$(xcrun devicectl list devices 2>/dev/null | awk '/available|connected/ && /iPhone/ {print $3; exit}')}"
[ -n "$DEVICE" ] || { echo "Connect your iPhone (USB or same Wi-Fi) and unlock it." >&2; exit 1; }

xcodegen generate -q
xcodebuild -project CachalotPhone.xcodeproj -scheme Cachalot -configuration Release \
  -destination "id=$DEVICE" -derivedDataPath ../.build/ios-device \
  -allowProvisioningUpdates CACHALOT_TEAM="$TEAM" build | grep -E "error:|BUILD" || true
APP=../.build/ios-device/Build/Products/Release-iphoneos/Cachalot.app
[ -d "$APP" ] || { echo "Build failed." >&2; exit 1; }
xcrun devicectl device install app --device "$DEVICE" "$APP"
xcrun devicectl device process launch --device "$DEVICE" com.chdominguez.cachalot || true
echo "Installed Cachalot on your iPhone."
