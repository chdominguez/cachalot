#!/usr/bin/env bash
# Builds an unsigned Cachalot.ipa for sideloading (e.g. Sideloadly signs it with your Apple ID).
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
(cd iOS && xcodegen generate -q)
xcodebuild -project iOS/CachalotPhone.xcodeproj -scheme CachalotPhone -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath .build/ios-release \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build | grep -E "error:|BUILD" || true
APP=.build/ios-release/Build/Products/Release-iphoneos/Cachalot.app
[ -d "$APP" ] || { echo "Build failed." >&2; exit 1; }
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/Payload" dist
cp -R "$APP" "$TMP/Payload/"
(cd "$TMP" && zip -qry Cachalot.ipa Payload)
mv "$TMP/Cachalot.ipa" dist/Cachalot.ipa
echo "dist/Cachalot.ipa ($(du -h dist/Cachalot.ipa | cut -f1))"
