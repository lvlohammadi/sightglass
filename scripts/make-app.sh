#!/bin/bash
# Builds build/Sightglass.app: a menu bar app (LSUIElement), ad-hoc signed.
# Needs only the Swift toolchain (Command Line Tools or Xcode). No Developer ID:
# a downloaded copy would have to be approved once in System Settings.
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="${CONFIG:-release}"
swift build -c "$CONFIG" --product SightglassApp
swift build -c "$CONFIG" --product sightglass
BIN="$(swift build -c "$CONFIG" --show-bin-path)"

VERSION="$(sed -n 's/.*static let current = "\(.*\)".*/\1/p' Sources/SightglassEngine/Version.swift)"
SHORT_VERSION="${VERSION%%-*}"
BUILD_NUMBER="$(git rev-list --count HEAD 2>/dev/null || echo 1)"

APP=build/Sightglass.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Helpers" "$APP/Contents/Resources"
cp "$BIN/SightglassApp" "$APP/Contents/MacOS/Sightglass"
cp "$BIN/sightglass" "$APP/Contents/Helpers/sightglass"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Sightglass</string>
    <key>CFBundleDisplayName</key><string>Sightglass</string>
    <key>CFBundleIdentifier</key><string>io.github.lvlohammadi.sightglass</string>
    <key>CFBundleExecutable</key><string>Sightglass</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>${SHORT_VERSION}</string>
    <key>CFBundleVersion</key><string>${BUILD_NUMBER}</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>LSMinimumSystemVersion</key><string>27.0</string>
    <key>LSUIElement</key><true/>
    <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
    <key>NSHumanReadableCopyright</key><string>Copyright © 2026 Ramin Mohammadi. MIT licence.</string>
    <key>NSSupportsAutomaticTermination</key><false/>
    <key>NSSupportsSuddenTermination</key><false/>
</dict>
</plist>
PLIST

# Ad-hoc signature: inner code first, then the bundle.
codesign --force --sign - --timestamp=none "$APP/Contents/Helpers/sightglass"
codesign --force --sign - --timestamp=none "$APP"
codesign --verify --strict --verbose=1 "$APP"
echo "Built $APP ($VERSION, build $BUILD_NUMBER)"
