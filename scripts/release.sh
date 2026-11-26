#!/usr/bin/env bash
# Tags, builds, zips and publishes a GitHub release, then updates the Homebrew cask in the tap.
#   scripts/release.sh 0.1.0
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="${1:?usage: scripts/release.sh <version>}"
TAP_DIR="${TAP_DIR:-$HOME/.cache/cachalot-homebrew-tap}"

git diff --quiet && git diff --cached --quiet || { echo "commit your changes first" >&2; exit 1; }
git tag -a "v$VERSION" -m "Cachalot $VERSION" 2>/dev/null || true
git push -q origin "v$VERSION"

VERSION="$VERSION" ./scripts/build.sh
mkdir -p dist
ZIP="dist/Cachalot-$VERSION.zip"
rm -f "$ZIP"
ditto -c -k --keepParent "build/Cachalot.app" "$ZIP"
SHA=$(shasum -a 256 "$ZIP" | cut -d' ' -f1)

gh release create "v$VERSION" "$ZIP" --title "Cachalot $VERSION" --notes "Install: \`brew install --cask chdominguez/tap/cachalot\`" 2>/dev/null \
  || gh release upload "v$VERSION" "$ZIP" --clobber

sed -e "s/__VERSION__/$VERSION/" -e "s/__SHA256__/$SHA/" Casks/cachalot.rb.template > Casks/cachalot.rb
if [ ! -d "$TAP_DIR/.git" ]; then gh repo clone chdominguez/homebrew-tap "$TAP_DIR"; fi
git -C "$TAP_DIR" pull -q --rebase || true
mkdir -p "$TAP_DIR/Casks"
cp Casks/cachalot.rb "$TAP_DIR/Casks/cachalot.rb"
git -C "$TAP_DIR" add Casks/cachalot.rb
git -C "$TAP_DIR" commit -qm "cachalot $VERSION" && git -C "$TAP_DIR" push -q
echo "Released $VERSION ($SHA)"
