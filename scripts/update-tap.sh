#!/bin/bash
# Points the Homebrew formula at a released tag. Packaging/sightglass.rb is the formula's
# one source: this script writes the tag's url, sha256 and BUILD_NUMBER into it, then copies
# the whole file unchanged to the tap (github.com/lvlohammadi/homebrew-tap,
# Formula/sightglass.rb), so the two cannot drift. Run after the tag is pushed;
# scripts/release.sh prints the exact line. `--check` only reports whether the tap's
# formula is byte-for-byte this checkout's.
#
#   scripts/update-tap.sh <version> <build number> [--dry-run]
#
# It downloads the tag's source archive (the file Homebrew will fetch), takes its SHA-256,
# writes url, sha256 and BUILD_NUMBER, runs `brew style` on the result, copies it into the
# tap, and commits and pushes the tap. --dry-run shows the change and pushes nothing. Packaging/sightglass.rb is
# changed in this checkout; commit it with the release.
set -euo pipefail
cd "$(dirname "$0")/.."

if [ "${1:-}" = "--check" ]; then
    # A clone, not raw.githubusercontent.com, whose cache lags a push by minutes.
    CHECK="$(mktemp -d -t sightglass-tap-check)"
    trap 'rm -rf "$CHECK"' EXIT
    git clone -q --depth 1 https://github.com/lvlohammadi/homebrew-tap.git "$CHECK"
    if diff -u "$CHECK/Formula/sightglass.rb" Packaging/sightglass.rb; then
        echo "The tap's formula is Packaging/sightglass.rb."; exit 0
    fi
    echo "update-tap.sh: the tap's formula differs from Packaging/sightglass.rb" >&2; exit 1
fi

VERSION="${1:-}"; BUILD="${2:-}"; DRY_RUN=0
[ "${3:-}" = "--dry-run" ] && DRY_RUN=1
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.]+)?$ ]] && [[ "$BUILD" =~ ^[0-9]+$ ]] \
    || { echo "usage: $0 <version> <build number> [--dry-run] | $0 --check" >&2; exit 64; }

TAG="v$VERSION"
URL="https://github.com/lvlohammadi/sightglass/archive/refs/tags/$TAG.tar.gz"
WORK="$(mktemp -d -t sightglass-tap)"
trap 'rm -rf "$WORK"' EXIT

curl -fsSL -o "$WORK/source.tar.gz" "$URL" || { echo "update-tap.sh: $URL is not downloadable (is the tag pushed?)" >&2; exit 1; }
SHA="$(shasum -a 256 "$WORK/source.tar.gz" | cut -d' ' -f1)"
echo "$TAG: sha256 $SHA, build $BUILD"

set_formula() {
    sed -i '' -e "s|^  url \".*\"|  url \"$URL\"|" \
              -e "s|^  sha256 \".*\"|  sha256 \"$SHA\"|" \
              -e "s|^  BUILD_NUMBER = \".*\".freeze|  BUILD_NUMBER = \"$BUILD\".freeze|" "$1"
}

set_formula Packaging/sightglass.rb
git clone -q https://github.com/lvlohammadi/homebrew-tap.git "$WORK/tap"
cp Packaging/sightglass.rb "$WORK/tap/Formula/sightglass.rb"
git -C "$WORK/tap" --no-pager diff --stat
if command -v brew >/dev/null; then
    HOMEBREW_NO_AUTO_UPDATE=1 brew style "$WORK/tap/Formula/sightglass.rb"
fi
if [ "$DRY_RUN" = 1 ]; then
    git -C "$WORK/tap" --no-pager diff
    echo "Dry run: the tap was not committed or pushed. Packaging/sightglass.rb was updated here."
    exit 0
fi
if git -C "$WORK/tap" diff --quiet; then
    echo "The tap already points at $TAG."
    exit 0
fi
git -C "$WORK/tap" -c user.name="$(git config user.name)" -c user.email="$(git config user.email)" \
    commit -q -am "Sightglass $VERSION"
git -C "$WORK/tap" push -q origin HEAD:main
echo "Pushed: brew upgrade sightglass now builds $TAG. Commit Packaging/sightglass.rb here too."
