#!/bin/bash
# Renders the screenshot set and the README images from the demo data set, off screen.
#   scripts/readme-screenshots.sh [screenshot folder]
# The screenshot set (every panel, window area, menu bar form, look, at 2x, dark and light) goes
# to the given folder (default: build/screenshots); the composed README images go to
# docs/screenshots. Nothing here reads this Mac's own figures: --demo runs the engine and every
# module on a fixed, invented data set.
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="${1:-build/screenshots}"
mkdir -p "$OUT" docs/screenshots
swift build --product SightglassApp
"$(swift build --show-bin-path)/SightglassApp" --render "$OUT" --demo --gallery --readme docs/screenshots
du -ch docs/screenshots/*.jpg | tail -1
