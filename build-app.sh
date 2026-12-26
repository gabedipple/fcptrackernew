#!/bin/bash
# Builds "FCP Time Tracker.app" and installs it in ~/Applications.
# Needs Xcode or the Xcode Command Line Tools (xcode-select --install).
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="FCP Time Tracker"
BUNDLE_ID="local.fcptimetracker"
VERSION="1.0"

# With only the Command Line Tools (no Xcode), the macOS 27 SDK's SwiftUI
# macros (@State) have no compiler plugin, so build against the macOS 26 SDK.
CLT_SDK26="/Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk"
if [[ -z "${SDKROOT:-}" && "$(xcode-select -p)" == "/Library/Developer/CommandLineTools" && -d "$CLT_SDK26" ]]; then
    export SDKROOT="$CLT_SDK26"
fi

swift build -c release
BIN="$(swift build -c release --show-bin-path)/FCPTimeTracker"

APP="build/$APP_NAME.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/FCPTimeTracker"
# DM Sans and Outfit (SIL Open Font License), registered at launch.
mkdir -p "$APP/Contents/Resources/Fonts"
cp Resources/Fonts/*.ttf Resources/Fonts/OFL-*.txt "$APP/Contents/Resources/Fonts/"

# Icons: AppIcon.icns (light) for Finder, plus the light and dark PNGs and
# the menu bar glyph, which the app loads at runtime.
cp Resources/Icon/*.png "$APP/Contents/Resources/"
ICONSET="build/AppIcon.iconset"
rm -rf "$ICONSET"; mkdir -p "$ICONSET"
for s in 16 32 128 256 512; do
    sips -z $s $s Resources/Icon/AppIcon-light.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
    sips -z $((s*2)) $((s*2)) Resources/Icon/AppIcon-light.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>$APP_NAME</string>
    <key>CFBundleDisplayName</key><string>$APP_NAME</string>
    <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
    <key>CFBundleExecutable</key><string>FCPTimeTracker</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$VERSION</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

# Sign with the local certificate if there is one, so macOS sees every rebuild
# as the same app and keeps its Accessibility permission. Otherwise ad-hoc
# (then Accessibility must be re-allowed after each rebuild).
SIGN_ID="FCP Time Tracker Local Signing"
SIGN_HASH="$(security find-identity -p codesigning -v | awk -v n="\"$SIGN_ID\"" '$0 ~ n {print $2; exit}')"
if [[ -n "$SIGN_HASH" ]]; then
    codesign --force --deep --sign "$SIGN_HASH" \
        -r="designated => identifier \"$BUNDLE_ID\" and certificate leaf = H\"$SIGN_HASH\"" "$APP"
else
    echo "Note: no \"$SIGN_ID\" certificate; signing ad-hoc."
    codesign --force --deep --sign - "$APP"
fi

DEST="$HOME/Applications"
mkdir -p "$DEST"
pkill -x FCPTimeTracker 2>/dev/null || true
rm -rf "$DEST/$APP_NAME.app"
cp -R "$APP" "$DEST/"
echo "Installed to $DEST/$APP_NAME.app"
if [[ "${1:-}" != "--no-open" ]]; then open "$DEST/$APP_NAME.app"; fi
