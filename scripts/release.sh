#!/bin/bash
# Prepares a GitHub release of Sightglass in build/release/. It never tags, pushes or
# publishes: at the end it prints the commands that do, for a person to run.
#
#   scripts/release.sh --dry-run   everything, with failed checks reported instead of fatal
#   scripts/release.sh             the real thing: every check must pass
#
# What it does:
#   1. Checks: a clean checkout of main that matches origin/main, a version without
#      "-dev" in Sources/SightglassEngine/Version.swift, a CHANGELOG.md section for that
#      version, no tag of that name yet, and the tests passing.
#   2. Builds, signs and checks build/release/Sightglass.app (scripts/make-app.sh).
#   3. Checks that no file in the app holds a home-folder path (scripts/check-paths.sh),
#      then zips the app with ditto (keeps the signature and extended attributes). The
#      dSYMs stay in build/release/dSYMs and are not published: they carry build paths.
#   4. Writes SHA256SUMS.txt and release-notes.md (the CHANGELOG section, plus how to
#      install an ad-hoc signed app and check the download).
set -euo pipefail
cd "$(dirname "$0")/.."

DRY_RUN=0
case "${1:-}" in
    --dry-run) DRY_RUN=1 ;;
    "") ;;
    *) echo "usage: $0 [--dry-run]" >&2; exit 64 ;;
esac

OUT=build/release
VERSION="$(scripts/version.sh)"
TAG="v$VERSION"
PROBLEMS=0

step() { printf '\n==> %s\n' "$*"; }
problem() {
    PROBLEMS=$((PROBLEMS + 1))
    if [ "$DRY_RUN" = 1 ]; then
        echo "  ✗ $* (dry run: continuing)"
    else
        echo "release.sh: $*" >&2; exit 1
    fi
}
ok() { echo "  ✓ $*"; }

step "Checks for $TAG"
if [ -n "$(git status --porcelain)" ]; then problem "the checkout has uncommitted changes"; else ok "clean checkout"; fi
BRANCH="$(git rev-parse --abbrev-ref HEAD)"
if [ "$BRANCH" != main ]; then problem "on branch '$BRANCH', not main"; else ok "on main"; fi
git fetch --quiet origin main --tags 2>/dev/null || problem "could not fetch origin"
if [ "$(git rev-parse HEAD)" != "$(git rev-parse origin/main 2>/dev/null)" ]; then
    problem "HEAD is not origin/main"
else
    ok "HEAD is origin/main ($(git rev-parse --short HEAD))"
fi
case "$VERSION" in
    *-dev*) problem "version $VERSION is a development version; set the release version in Sources/SightglassEngine/Version.swift" ;;
    *) ok "version $VERSION" ;;
esac
if git rev-parse -q --verify "refs/tags/$TAG" >/dev/null || git ls-remote --exit-code --tags origin "refs/tags/$TAG" >/dev/null 2>&1; then
    problem "tag $TAG already exists"
else
    ok "tag $TAG is free"
fi

# The CHANGELOG section for this version: from its "## [x]" heading to the next "## [".
changelog_section() {
    awk -v v="$1" '
        index($0, "## [" v "]") == 1 { on = 1; next }
        on && /^## \[/ { exit }
        on && /^\[[^]]+\]: / { next }
        on { print }
    ' CHANGELOG.md | sed -e '/./,$!d'
}
NOTES_FROM="$VERSION"
SECTION="$(changelog_section "$VERSION")"
if [ -z "$SECTION" ]; then
    problem "CHANGELOG.md has no '## [$VERSION]' section"
    NOTES_FROM=Unreleased
    SECTION="$(changelog_section Unreleased)"
else
    ok "CHANGELOG.md has a section for $VERSION"
fi

step "Tests"
if ./scripts/test.sh >"$(mktemp -t sightglass-release-tests)" 2>&1; then ok "tests pass"; else problem "tests fail (run ./scripts/test.sh)"; fi
# Background work nobody asked for: with only the menu bar shown and default settings, nothing
# polls the network, records network or quality in the background, or runs the full network
# model. These tests assert it; a release that fails them is not tagged.
IDLE_TESTS="menuBarOnlyPollsNothingByDefault|BackgroundRecordingTests|OwnersOnlyNetworkTests|staleProcessLookupUsesAnIndex"
if IDLE_OUT="$(./scripts/test.sh --filter "$IDLE_TESTS" 2>&1)" && echo "$IDLE_OUT" | grep -q "Test run with [1-9]"; then
    ok "idle subsystems: nothing runs in the background by default"
else
    problem "idle subsystems: a menu-bar-only guard failed or did not run (./scripts/test.sh --filter '$IDLE_TESTS')"
fi

step "Building the app"
rm -rf "$OUT"
mkdir -p "$OUT"
scripts/make-app.sh --output "$OUT"
BUILD_NUMBER="$(scripts/version.sh --build)"

step "Packaging"
APP_ZIP="Sightglass-$VERSION.zip"
if scripts/check-paths.sh "$OUT/Sightglass.app"; then ok "no home-folder paths in the app"; else problem "home-folder paths in the app (see above)"; fi
ditto -c -k --keepParent "$OUT/Sightglass.app" "$OUT/$APP_ZIP"
# The zip must give back a bundle whose signature still verifies.
CHECK="$(mktemp -d -t sightglass-unzip)"
ditto -x -k "$OUT/$APP_ZIP" "$CHECK"
codesign --verify --deep --strict "$CHECK/Sightglass.app" && ok "the zipped app verifies after unzipping"
rm -rf "$CHECK"
(cd "$OUT" && shasum -a 256 "$APP_ZIP" > SHA256SUMS.txt)
cat "$OUT/SHA256SUMS.txt"

step "Release notes"
APP_SHA="$(cut -d' ' -f1 < <(grep " $APP_ZIP\$" "$OUT/SHA256SUMS.txt"))"
{
    echo "$SECTION"
    echo
    echo "## Install"
    echo
    echo "Requires an Apple silicon Mac with macOS 27 or later."
    echo
    echo "1. Download \`$APP_ZIP\`, open it, and move **Sightglass** to Applications."
    echo "2. Open it once. macOS says it cannot check the app for malicious software, because"
    echo "   Sightglass is signed ad hoc and not notarised (that needs a paid Apple Developer membership, which I do not have)."
    echo "   Click **Done**, open **System Settings › Privacy & Security**, scroll to the"
    echo "   message about Sightglass and click **Open Anyway**, then confirm. This is needed"
    echo "   once per download. If macOS instead says the app \"is damaged and can't be opened\","
    echo "   see https://github.com/lvlohammadi/sightglass/wiki/Troubleshooting-and-FAQ"
    echo
    echo "Check the download first if you like:"
    echo
    echo '```'
    echo "shasum -a 256 $APP_ZIP"
    echo "# $APP_SHA"
    echo '```'
    echo
    echo "## Build from source"
    echo
    echo "Needs the Swift 6.4 toolchain (the Xcode Command Line Tools are enough) on an Apple silicon Mac with macOS 27."
    echo
    echo '```bash'
    echo "git clone https://github.com/lvlohammadi/sightglass.git"
    echo "cd sightglass"
    echo "git checkout v$VERSION"
    echo "swift build -c release --product sightglass   # the command-line tool, .build/release/sightglass"
    echo "scripts/make-app.sh --no-launch                # the app, build/Sightglass.app"
    echo '```'
    echo
    echo "A build made on your own Mac opens without the approval above. Build $BUILD_NUMBER, commit $(scripts/version.sh --commit)."
} > "$OUT/release-notes.md"
echo "Notes from the CHANGELOG section '$NOTES_FROM' written to $OUT/release-notes.md"

step "Result"
ls -l "$OUT" | sed 1d
PRERELEASE=""
case "$VERSION" in *-*) PRERELEASE=" --prerelease" ;; esac
if [ "$DRY_RUN" = 1 ]; then
    echo
    echo "Dry run finished with $PROBLEMS failed check(s). Nothing was tagged, pushed or published."
else
    cat <<EOF

Everything is ready in $OUT. Nothing has been tagged, pushed or published. To publish:

  git tag -a $TAG -m "Sightglass $VERSION"
  git push origin $TAG
  gh release create $TAG$PRERELEASE --verify-tag --title "Sightglass $VERSION" \\
      --notes-file $OUT/release-notes.md \\
      $OUT/$APP_ZIP $OUT/SHA256SUMS.txt

Then point Homebrew at the new tag (tap and Packaging/sightglass.rb):

  scripts/update-tap.sh $VERSION $BUILD_NUMBER
EOF
fi
