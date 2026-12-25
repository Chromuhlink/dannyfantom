#!/bin/bash
# Builds (if needed) and installs "Fan Control.app" into /Applications.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/dist/Fan Control.app"
DEST="/Applications/Fan Control.app"

if [ ! -d "$SRC" ]; then
    "$ROOT/scripts/build.sh"
fi

pkill -x FanControl 2>/dev/null || true
rm -rf "$DEST"
cp -R "$SRC" "$DEST"
echo "Installed: $DEST"
open "$DEST"
