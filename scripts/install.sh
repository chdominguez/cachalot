#!/usr/bin/env bash
# Builds and installs Cachalot into /Applications, then launches it.
set -euo pipefail
cd "$(dirname "$0")/.."
./scripts/build.sh
pkill -x Cachalot 2>/dev/null && sleep 0.5 || true
rm -rf "/Applications/Cachalot.app"
ditto "build/Cachalot.app" "/Applications/Cachalot.app"
open "/Applications/Cachalot.app"
echo "Installed /Applications/Cachalot.app"
