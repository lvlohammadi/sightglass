#!/bin/bash
# Prints the version of this checkout.
#   scripts/version.sh            0.1.0-dev   (what the app and `sightglass --version` report)
#   scripts/version.sh --short    0.1.0       (CFBundleShortVersionString: numbers only)
#   scripts/version.sh --build    65          (CFBundleVersion: commits reachable from HEAD)
#   scripts/version.sh --commit   ebba03d     (short commit, "unknown" outside git)
# The version has one home, Sources/SightglassEngine/Version.swift. The build number is
# the commit count, so it only grows along main; SIGHTGLASS_BUILD_NUMBER overrides it
# for a source tree without git history.
set -euo pipefail
cd "$(dirname "$0")/.."

version="$(sed -n 's/.*static let current = "\(.*\)".*/\1/p' Sources/SightglassEngine/Version.swift)"
[ -n "$version" ] || { echo "version.sh: no version in Sources/SightglassEngine/Version.swift" >&2; exit 1; }

case "${1:-}" in
    "") echo "$version" ;;
    --short)
        short="${version%%-*}"
        [[ "$short" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "version.sh: '$version' does not start with MAJOR.MINOR.PATCH" >&2; exit 1; }
        echo "$short" ;;
    --build)
        if [ -n "${SIGHTGLASS_BUILD_NUMBER:-}" ]; then
            echo "$SIGHTGLASS_BUILD_NUMBER"
        elif count="$(git rev-list --count HEAD 2>/dev/null)"; then
            if [ "$(git rev-parse --is-shallow-repository 2>/dev/null)" = "true" ]; then
                echo "version.sh: shallow clone, the build number would be wrong; fetch the full history or set SIGHTGLASS_BUILD_NUMBER" >&2
                exit 1
            fi
            echo "$count"
        else
            echo "version.sh: not a git checkout; set SIGHTGLASS_BUILD_NUMBER" >&2
            exit 1
        fi ;;
    --commit) git rev-parse --short HEAD 2>/dev/null || echo unknown ;;
    *) echo "usage: $0 [--short | --build | --commit]" >&2; exit 64 ;;
esac
