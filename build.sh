#!/bin/bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

APP="pixelplane.app"
INSTALL_DIR="$HOME/Applications"

echo "== swift build =="
swift build -c release

echo "== assembling bundle =="
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/pixelplane "$APP/Contents/MacOS/pixelplane"
cp Info.plist "$APP/Contents/Info.plist"

echo "== copying sprite assets =="
cp Art/sprite_delta.png "$APP/Contents/Resources/sprite_delta.png"
cp Art/sprite_generic.png "$APP/Contents/Resources/sprite_generic.png"
cp Art/sprite_delta_climb.png "$APP/Contents/Resources/sprite_delta_climb.png"
cp Art/sprite_delta_descent.png "$APP/Contents/Resources/sprite_delta_descent.png"
cp Art/sprite_generic_climb.png "$APP/Contents/Resources/sprite_generic_climb.png"
cp Art/sprite_generic_descent.png "$APP/Contents/Resources/sprite_generic_descent.png"

# Shared self-signed identity, also used by notchplay and missionquit. macOS
# ties permission grants to the code signature, so an identity that changes
# hash between builds would silently misbehave; this one is fixed in Keychain
# Access and reused across all three apps.
IDENTITY="jhfranco-codesign"
echo "== signing (deep) =="
if security find-identity -p codesigning | grep -q "$IDENTITY"; then
    codesign -s "$IDENTITY" -f --deep "$APP"
else
    echo "!! $IDENTITY not found; falling back to ad-hoc."
    codesign -s - -f --deep "$APP"
fi

echo "== installing to $INSTALL_DIR =="
mkdir -p "$INSTALL_DIR"
rm -rf "$INSTALL_DIR/$APP"
cp -R "$APP" "$INSTALL_DIR/$APP"

echo "== done: $INSTALL_DIR/$APP =="
