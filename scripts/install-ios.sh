#!/usr/bin/env bash
# Builds the iPhone app and installs it on a connected iPhone.
# Needs Xcode signed in with your Apple ID (Xcode → Settings → Accounts) and the phone in
# Developer Mode. With a free Apple ID the install lasts 7 days; run this again to renew.
#   TEAM=<team id> scripts/install-ios.sh   (the team is detected when you have one)
set -euo pipefail
cd "$(dirname "$0")/../iOS"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

# The team ID is the OU of the Apple Development certificate Xcode created for you.
TEAM="${TEAM:-$(security find-certificate -c "Apple Development" -p 2>/dev/null | openssl x509 -noout -subject 2>/dev/null | grep -oE 'OU ?= ?[A-Z0-9]{10}' | grep -oE '[A-Z0-9]{10}$' | head -1 || true)}"
if [ -z "$TEAM" ]; then
  echo "No Apple Development certificate found. Open Xcode → Settings → Accounts, sign in, then run again" >&2
  echo "(or pass TEAM=<your team id>)." >&2
  exit 1
fi

DEVICE="${DEVICE:-$(xcrun devicectl list devices 2>/dev/null | grep -E 'available|connected' | grep -v simulated | grep -oE '[0-9A-F]{8}-[0-9A-F]{16}' | head -1)}"
[ -n "$DEVICE" ] || { echo "Connect your iPhone (USB or same Wi-Fi) and unlock it." >&2; exit 1; }

xcodegen generate -q
xcodebuild -project CachalotPhone.xcodeproj -scheme CachalotPhone -configuration Release \
  -destination "id=$DEVICE" -derivedDataPath ../.build/ios-device \
  -allowProvisioningUpdates CACHALOT_TEAM="$TEAM" build | grep -E "error:|BUILD" || true
APP=../.build/ios-device/Build/Products/Release-iphoneos/Cachalot.app
[ -d "$APP" ] || { echo "Build failed." >&2; exit 1; }
xcrun devicectl device install app --device "$DEVICE" "$APP"
xcrun devicectl device process launch --device "$DEVICE" com.chdominguez.cachalot || true
echo "Installed Cachalot on your iPhone."
