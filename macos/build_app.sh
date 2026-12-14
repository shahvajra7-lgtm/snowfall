#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT_DIR"

echo "Building SnowfallApp (release Universal arm64 + x86_64)..."
swift build --disable-sandbox -c release --arch arm64 --arch x86_64

BIN_DIR="$(swift build --disable-sandbox -c release --arch arm64 --arch x86_64 --show-bin-path)"
BIN_PATH="$BIN_DIR/SnowfallApp"
APP_DIR="$ROOT_DIR/build/Snowfall.app"
DMG_PATH="$ROOT_DIR/build/Snowfall-macOS.dmg"
DMG_STAGE="$ROOT_DIR/build/dmg_staging"
CONTENTS="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS/MacOS"
RES_DIR="$CONTENTS/Resources"

rm -rf "$APP_DIR" "$DMG_PATH" "$DMG_STAGE" "$ROOT_DIR/build/Snowfall-macOS.zip"
mkdir -p "$MACOS_DIR" "$RES_DIR"

cp "$BIN_PATH" "$MACOS_DIR/SnowfallApp"
chmod +x "$MACOS_DIR/SnowfallApp"
cp "$ROOT_DIR/AppBundle/Info.plist" "$CONTENTS/Info.plist"
cp "$ROOT_DIR/Sources/SnowfallApp/Resources/Shaders.metal" "$RES_DIR/Shaders.metal"

# Copy SwiftPM resource bundle if present
if [ -d "$BIN_DIR/SnowfallMac_SnowfallApp.bundle" ]; then
    cp -R "$BIN_DIR/SnowfallMac_SnowfallApp.bundle" "$RES_DIR/"
fi

# Generate multi-resolution AppIcon.icns directly via ImageIO
swift "$ROOT_DIR/AppBundle/generate_icon.swift" "$RES_DIR/AppIcon.icns"

if command -v codesign >/dev/null 2>&1; then
    codesign --force --deep --sign - "$APP_DIR" >/dev/null 2>&1 || true
fi

# Create macOS DMG disk image with Applications symlink for drag-and-drop install
if command -v hdiutil >/dev/null 2>&1; then
    mkdir -p "$DMG_STAGE"
    if command -v ditto >/dev/null 2>&1; then
        ditto "$APP_DIR" "$DMG_STAGE/Snowfall.app"
    else
        cp -R "$APP_DIR" "$DMG_STAGE/Snowfall.app"
    fi
    ln -s /Applications "$DMG_STAGE/Applications"
    cat <<'EOF' > "$DMG_STAGE/First Launch Instructions.txt"
Snowfall for Mac (Universal: Apple Silicon + Intel, macOS 13+)

1. Drag Snowfall.app into the Applications folder.
2. Open Snowfall.app from Applications.
3. Because this free open-source build is not Apple-notarized, macOS Gatekeeper may show
   '"Snowfall.app" Not Opened' on first launch:
   - Click Done (do not click Move to Bin).
   - Open System Settings -> Privacy & Security -> scroll to Security -> click "Open Anyway".
   - Or run in Terminal once:
       xattr -cr /Applications/Snowfall.app && open /Applications/Snowfall.app
4. Look for the snowflake icon in your top-right menu bar!
EOF
    hdiutil create -volname "Snowfall for Mac" -srcfolder "$DMG_STAGE" -ov -format UDZO "$DMG_PATH" >/dev/null
    rm -rf "$DMG_STAGE"
fi

echo "Built $APP_DIR"
[ -f "$DMG_PATH" ] && echo "Packaged $DMG_PATH"
