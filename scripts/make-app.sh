#!/bin/bash
# Builds build/Sightglass.app from this checkout: release build, Info.plist from
# Packaging/Info.plist, the app icon, the command-line tool inside the bundle, an ad-hoc
# signature with the hardened runtime, then checks the result and launches it once.
#
#   scripts/make-app.sh [--no-launch] [--output <dir>] [--disable-sandbox]
#
#   --no-launch        skip the launch check (for builds without a logged-in desktop session)
#   --output           where to put Sightglass.app and its dSYMs (default: build; the dSYMs
#                      hold build-machine paths and are for local crash reports only)
#   --disable-sandbox  passed to swift build, for builds that already run in a sandbox (Homebrew)
#
# Needs the Swift toolchain (Command Line Tools or Xcode). With Xcode, the icon is
# compiled from Packaging/AppIcon.icon with actool (layered glass, light, dark, tinted);
# without it, Packaging/flatten-icon.swift draws a flat icon from the same sources.
# There is no Developer ID: a copy downloaded from elsewhere has to be approved once
# in System Settings (see the README).
set -euo pipefail
cd "$(dirname "$0")/.."

LAUNCH=1
OUT=build
# No absolute path of the build machine may land in a shipped binary: source paths (in
# #filePath, C's __FILE__ and debug info) are written as "Sources/…". Only the sources are
# mapped, so dsymutil still finds the module caches under .build; the dSYMs keep those
# paths and are not published. scripts/check-paths.sh checks the result.
ROOT="$(pwd -P)"
SWIFT_FLAGS=(-c release --arch arm64
    -Xswiftc -file-prefix-map -Xswiftc "$ROOT/Sources=Sources"
    -Xcc "-ffile-prefix-map=$ROOT/Sources=Sources")
while [ $# -gt 0 ]; do
    case "$1" in
        --no-launch) LAUNCH=0 ;;
        --output) OUT="$2"; shift ;;
        --disable-sandbox) SWIFT_FLAGS+=(--disable-sandbox) ;;
        *) echo "usage: $0 [--no-launch] [--output <dir>] [--disable-sandbox]" >&2; exit 64 ;;
    esac
    shift
done

step() { printf '\n==> %s\n' "$*"; }

VERSION="$(scripts/version.sh)"
SHORT_VERSION="$(scripts/version.sh --short)"
BUILD_NUMBER="$(scripts/version.sh --build)"
COMMIT="$(scripts/version.sh --commit)"

step "Building Sightglass $VERSION (build $BUILD_NUMBER, $COMMIT), release, arm64"
swift build "${SWIFT_FLAGS[@]}" --product SightglassApp
swift build "${SWIFT_FLAGS[@]}" --product sightglass
swift build "${SWIFT_FLAGS[@]}" --product sightglass-helper
BIN="$(swift build "${SWIFT_FLAGS[@]}" --show-bin-path)"

APP="$OUT/Sightglass.app"
WORK="$(mktemp -d -t sightglass-app)"
trap 'rm -rf "$WORK"' EXIT
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Helpers" "$APP/Contents/Resources"
cp "$BIN/SightglassApp" "$APP/Contents/MacOS/Sightglass"
cp "$BIN/sightglass" "$APP/Contents/Helpers/sightglass"
# The optional privileged helper and the scripts that install and remove it (Settings › Privacy).
cp "$BIN/sightglass-helper" "$APP/Contents/Helpers/sightglass-helper"
mkdir -p "$APP/Contents/Resources/helper"
cp Packaging/helper/install-helper.sh Packaging/helper/remove-helper.sh "$APP/Contents/Resources/helper/"
# Symbols go to dSYMs beside the bundle (for crash reports), then out of the binaries:
# this halves their size.
rm -rf "$OUT/dSYMs" && mkdir -p "$OUT/dSYMs"
dsymutil "$APP/Contents/MacOS/Sightglass" -o "$OUT/dSYMs/Sightglass.app.dSYM"
dsymutil "$APP/Contents/Helpers/sightglass" -o "$OUT/dSYMs/sightglass.dSYM"
dsymutil "$APP/Contents/Helpers/sightglass-helper" -o "$OUT/dSYMs/sightglass-helper.dSYM"
strip -S -x "$APP/Contents/MacOS/Sightglass" "$APP/Contents/Helpers/sightglass" "$APP/Contents/Helpers/sightglass-helper"
cp LICENSE "$APP/Contents/Resources/LICENSE"
printf 'APPL????' > "$APP/Contents/PkgInfo"

step "App Intents metadata"
# Shortcuts and Spotlight find the app's actions (Sources/SightglassApp/Intents.swift) through
# Contents/Resources/Metadata.appintents, which Xcode writes with appintentsmetadataprocessor.
# SwiftPM's build already emits the constant values it reads; this runs the same tool on them.
INTERMEDIATES="$(cd "$BIN/../.." && pwd)/Intermediates.noindex/Sightglass.build/Release/SightglassApp-p.build/Objects-normal/arm64"
if PROCESSOR="$(xcrun --find appintentsmetadataprocessor 2>/dev/null)" && [ -f "$INTERMEDIATES/SightglassApp-primary.swiftconstvalues" ]; then
    echo "$INTERMEDIATES/SightglassApp-primary.swiftconstvalues" > "$WORK/constvalues.txt"
    ls "$ROOT"/Sources/SightglassApp/*.swift > "$WORK/sources.txt"
    "$PROCESSOR" --output "$WORK/intents" \
        --toolchain-dir "$(dirname "$(dirname "$(dirname "$(xcrun --find swiftc)")")")" \
        --module-name SightglassApp --sdk-root "$(xcrun --show-sdk-path)" \
        --xcode-version "$(xcodebuild -version 2>/dev/null | awk '/Build version/ {print $3}')" \
        --platform-family macOS --deployment-target 27.0 --target-triple arm64-apple-macos27.0 \
        --source-file-list "$WORK/sources.txt" --swift-const-vals-list "$WORK/constvalues.txt" --force --quiet-warnings 2>&1 \
        | grep -v "Starting App Intents\|Writing Metadata\|Metadata root" || true
    if [ -d "$WORK/intents/Metadata.appintents" ]; then
        cp -R "$WORK/intents/Metadata.appintents" "$APP/Contents/Resources/"
        echo "Metadata.appintents: $(python3 -c 'import json,sys; print(", ".join(sorted(json.load(open(sys.argv[1]))["actions"])))' "$APP/Contents/Resources/Metadata.appintents/extract.actionsdata")"
    else
        echo "make-app.sh: App Intents metadata was not produced; Shortcuts will not list the app's actions" >&2
    fi
else
    echo "No App Intents metadata: needs Xcode (appintentsmetadataprocessor) and SwiftPM's build system output"
fi

step "Info.plist"
sed -e "s|@VERSION@|$VERSION|g" \
    -e "s|@SHORT_VERSION@|$SHORT_VERSION|g" \
    -e "s|@BUILD_NUMBER@|$BUILD_NUMBER|g" \
    -e "s|@COMMIT@|$COMMIT|g" \
    Packaging/Info.plist > "$APP/Contents/Info.plist"
if grep -q '@[A-Z_]*@' "$APP/Contents/Info.plist"; then
    echo "make-app.sh: Info.plist still has a placeholder" >&2; exit 1
fi
plutil -lint "$APP/Contents/Info.plist"

step "App icon"
flat_icon() {
    swift Packaging/flatten-icon.swift Packaging/AppIcon.icon "$WORK/AppIcon.iconset"
    iconutil --convert icns --output "$APP/Contents/Resources/AppIcon.icns" "$WORK/AppIcon.iconset"
    echo "Flat AppIcon.icns drawn by Packaging/flatten-icon.swift: $1"
}
if ACTOOL="$(xcrun --find actool 2>/dev/null)"; then
    # Absolute paths: actool passes them to a long-lived agent process, which resolves a
    # relative path against its own working directory, not this one.
    if "$ACTOOL" "$PWD/Packaging/AppIcon.icon" --compile "$(cd "$APP/Contents/Resources" && pwd)" \
            --platform macosx --minimum-deployment-target 27.0 --app-icon AppIcon \
            --output-partial-info-plist "$WORK/icon.plist" --output-format human-readable-text \
            --errors --warnings --notices > "$WORK/actool.txt" 2>&1 \
        && ! grep -q 'com.apple.actool.\(errors\|warnings\|notices\)' "$WORK/actool.txt" \
        && [ -f "$APP/Contents/Resources/Assets.car" ] && [ -f "$APP/Contents/Resources/AppIcon.icns" ]; then
        echo "Compiled with actool: Assets.car (layered: light, dark, tinted) and AppIcon.icns"
    else
        cat "$WORK/actool.txt" >&2
        rm -f "$APP/Contents/Resources/Assets.car" "$APP/Contents/Resources/AppIcon.icns"
        flat_icon "actool failed (output above)"
    fi
else
    flat_icon "no actool (Command Line Tools only)"
fi

step "Strings"
# Sources/SightglassUI/Resources/Localizable.xcstrings (scripts/update-strings.sh) becomes <lang>.lproj/Localizable.strings.
# Without Xcode there is no compiler for it; the English text in the code is shown, as it is now.
if XCSTRINGS="$(xcrun --find xcstringstool 2>/dev/null)"; then
    "$XCSTRINGS" compile Sources/SightglassUI/Resources/Localizable.xcstrings --output-directory "$APP/Contents/Resources"
    echo "Compiled: $(cd "$APP/Contents/Resources" && ls -d *.lproj | tr '\n' ' ')"
else
    echo "No xcstringstool (Command Line Tools only): English only"
fi

step "Signing ad hoc with the hardened runtime"
# Inner code first, then the bundle. --timestamp=none: an ad-hoc signature cannot be timestamped.
codesign --force --sign - --options runtime --timestamp=none \
    --identifier io.github.lvlohammadi.sightglass.cli "$APP/Contents/Helpers/sightglass"
codesign --force --sign - --options runtime --timestamp=none \
    --identifier io.github.lvlohammadi.sightglass.helper "$APP/Contents/Helpers/sightglass-helper"
codesign --force --sign - --options runtime --timestamp=none \
    --entitlements Packaging/Sightglass.entitlements "$APP"

step "Checking the bundle"
codesign --verify --deep --strict --verbose=2 "$APP"
FLAGS="$(codesign --display --verbose=2 "$APP" 2>&1 | sed -n 's/^CodeDirectory.*flags=\(0x[0-9a-f]*\)(\([^)]*\)).*/\2/p')"
case ",$FLAGS," in
    *,adhoc,*runtime,*|*,runtime,*adhoc,*) echo "Signature flags: $FLAGS" ;;
    *) echo "make-app.sh: expected an ad-hoc signature with the hardened runtime, got '$FLAGS'" >&2; exit 1 ;;
esac
ENTITLEMENTS="$(codesign --display --entitlements - --xml "$APP" 2>/dev/null | plutil -convert xml1 -o - - | grep -c '<key>' || true)"
[ "$ENTITLEMENTS" = "1" ] || { echo "make-app.sh: expected exactly one entitlement, found $ENTITLEMENTS" >&2; exit 1; }
for key in CFBundleIdentifier CFBundleShortVersionString CFBundleVersion NSLocationUsageDescription NSLocalNetworkUsageDescription; do
    printf '%-30s %s\n' "$key" "$(/usr/libexec/PlistBuddy -c "Print :$key" "$APP/Contents/Info.plist")"
done
lipo -archs "$APP/Contents/MacOS/Sightglass"
"$APP/Contents/Helpers/sightglass" --version
"$APP/Contents/Helpers/sightglass-helper" --version

if [ "$LAUNCH" = 1 ]; then
    step "Launching once"
    # Started directly, not through `open`, so it never attaches to a copy that is
    # already running. It has to stay up for five seconds (its first samples and the
    # menu bar item), then it is asked to quit.
    # --no-single-instance: an installed copy that is running must not make the check fail.
    "$APP/Contents/MacOS/Sightglass" --no-single-instance --no-history >"$WORK/launch.log" 2>&1 &
    PID=$!
    sleep 5
    if kill -0 "$PID" 2>/dev/null; then
        kill -TERM "$PID"; wait "$PID" 2>/dev/null || true
        echo "Launched and ran for 5 s (pid $PID), then quit"
    else
        wait "$PID"; STATUS=$?
        echo "make-app.sh: Sightglass exited during the launch check (status $STATUS):" >&2
        cat "$WORK/launch.log" >&2
        exit 1
    fi
fi

step "Done"
echo "Built $APP ($VERSION, build $BUILD_NUMBER, $(du -sh "$APP" | cut -f1 | tr -d ' '))"
