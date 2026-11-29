#!/bin/bash
# Prints the version of this source tree.
#   scripts/version.sh            0.1.0-dev   (what the app and `sightglass --version` report)
#   scripts/version.sh --short    0.1.0       (CFBundleShortVersionString: numbers only)
#   scripts/version.sh --build    65          (CFBundleVersion)
#   scripts/version.sh --commit   ebba03d     (short commit, or "unknown")
#
# The version has one home, Sources/SightglassEngine/Version.swift.
#
# The build number is the number of commits in this checkout's history, so it only grows
# along main. SIGHTGLASS_BUILD_NUMBER overrides it (the Homebrew formula sets the
# release's). Without the history to count (a source archive, a shallow clone) it is the
# short version, 0.1.0 for 0.1.0-dev, which is a valid CFBundleVersion that still grows
# from release to release.
#
# The commit comes from git, or, in an archive made by `git archive` or GitHub's source
# downloads, from the line below, which .gitattributes asks git to fill in.
set -euo pipefail
cd "$(dirname "$0")/.."

archive_commit='$Format:%h$'

version="$(sed -n 's/.*static let current = "\(.*\)".*/\1/p' Sources/SightglassEngine/Version.swift)"
[ -n "$version" ] || { echo "version.sh: no version in Sources/SightglassEngine/Version.swift" >&2; exit 1; }
short="${version%%-*}"
[[ "$short" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "version.sh: '$version' does not start with MAJOR.MINOR.PATCH" >&2; exit 1; }

# True only when this folder is the top of its own git checkout, not a source archive
# unpacked somewhere inside another repository.
own_checkout() {
    [ "$(git rev-parse --show-toplevel 2>/dev/null)" = "$(pwd -P)" ]
}

case "${1:-}" in
    "") echo "$version" ;;
    --short) echo "$short" ;;
    --build)
        if [ -n "${SIGHTGLASS_BUILD_NUMBER:-}" ]; then
            echo "$SIGHTGLASS_BUILD_NUMBER"
        elif own_checkout && [ "$(git rev-parse --is-shallow-repository)" = false ]; then
            git rev-list --count HEAD
        else
            echo "version.sh: no full git history here; build number $short (set SIGHTGLASS_BUILD_NUMBER to choose one)" >&2
            echo "$short"
        fi ;;
    --commit)
        if own_checkout; then
            git rev-parse --short HEAD
        else
            case "$archive_commit" in
                '$''Format'*) echo unknown ;;   # not filled in: a copy that did not come from git archive
                *) echo "$archive_commit" ;;
            esac
        fi ;;
    *) echo "usage: $0 [--short | --build | --commit]" >&2; exit 64 ;;
esac
