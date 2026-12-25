#!/bin/bash
# Builds the SwiftUI app and the privileged helper, then assembles
# "dist/Danny Fantom.app".
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="$ROOT/build"
DIST="$ROOT/dist"
APP="$DIST/Danny Fantom.app"
HELPER_NAME="local.dannyfantom.helper"

mkdir -p "$BUILD" "$DIST"

echo "==> Building DannyFantom (release)"
swift build -c release --package-path "$ROOT"
BIN_DIR="$(swift build -c release --package-path "$ROOT" --show-bin-path)"

echo "==> Building $HELPER_NAME"
clang -O2 -Wall -Wextra -I "$ROOT/Sources/CSMC/include" \
    "$ROOT/Sources/CSMC/SMC.c" "$ROOT/Sources/dannyd/main.c" \
    -framework IOKit -o "$BUILD/$HELPER_NAME"

if [ ! -f "$ROOT/Resources/AppIcon.icns" ]; then
    echo "==> Generating app icon"
    swift "$ROOT/scripts/make_icon.swift" "$ROOT/Resources/AppIcon.icns"
fi

echo "==> Assembling app bundle"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/DannyFantom" "$APP/Contents/MacOS/DannyFantom"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$BUILD/$HELPER_NAME" "$APP/Contents/Resources/$HELPER_NAME"
chmod 755 "$APP/Contents/Resources/$HELPER_NAME"
cp "$ROOT/Resources/$HELPER_NAME.plist" "$APP/Contents/Resources/$HELPER_NAME.plist"
cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
printf 'APPL????' > "$APP/Contents/PkgInfo"

echo "==> Signing (ad-hoc)"
codesign --force --deep --sign - "$APP"

echo "Built: $APP"
