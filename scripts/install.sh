#!/bin/bash
# Builds (if needed) and installs "Danny Fantom.app" into /Applications.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/dist/Danny Fantom.app"
DEST="/Applications/Danny Fantom.app"

if [ ! -d "$SRC" ]; then
    "$ROOT/scripts/build.sh"
fi

pkill -x DannyFantom 2>/dev/null || true
rm -rf "$DEST"
cp -R "$SRC" "$DEST"
echo "Installed: $DEST"
open "$DEST"
