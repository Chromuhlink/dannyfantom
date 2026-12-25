#!/bin/bash
# Builds the SwiftUI app and the privileged helper, then assembles
# "dist/Fan Control.app".
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="$ROOT/build"
DIST="$ROOT/dist"
APP="$DIST/Fan Control.app"

mkdir -p "$BUILD" "$DIST"

echo "==> Building FanControl (release)"
swift build -c release --package-path "$ROOT"
BIN_DIR="$(swift build -c release --package-path "$ROOT" --show-bin-path)"

echo "==> Building local.fancontrol.helper"
clang -O2 -Wall -Wextra -I "$ROOT/Sources/CSMC/include" \
    "$ROOT/Sources/CSMC/SMC.c" "$ROOT/Sources/fanctrld/main.c" \
    -framework IOKit -o "$BUILD/local.fancontrol.helper"

if [ ! -f "$ROOT/Resources/AppIcon.icns" ]; then
    echo "==> Generating app icon"
    swift "$ROOT/scripts/make_icon.swift" "$ROOT/Resources/AppIcon.icns"
fi

echo "==> Assembling app bundle"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/FanControl" "$APP/Contents/MacOS/FanControl"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$BUILD/local.fancontrol.helper" "$APP/Contents/Resources/local.fancontrol.helper"
chmod 755 "$APP/Contents/Resources/local.fancontrol.helper"
cp "$ROOT/Resources/local.fancontrol.helper.plist" "$APP/Contents/Resources/local.fancontrol.helper.plist"
cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
printf 'APPL????' > "$APP/Contents/PkgInfo"

echo "==> Signing (ad-hoc)"
codesign --force --deep --sign - "$APP"

echo "Built: $APP"
