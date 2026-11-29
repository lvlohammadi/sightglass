#!/bin/bash
# Renders Packaging/AppIcon.icon in every appearance and at the sizes macOS shows it,
# for looking at after changing the icon.
#   scripts/render-icon.sh [output folder]     (default: build/icon)
# Needs Xcode (Icon Composer's ictool). The renders are full bleed: the system adds the
# margin and shadow when it shows the icon.
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="${1:-build/icon}"
ICTOOL="$(dirname "$(xcode-select -p)")/Applications/Icon Composer.app/Contents/Executables/ictool"
[ -x "$ICTOOL" ] || { echo "render-icon.sh: needs Xcode with Icon Composer ($ICTOOL)" >&2; exit 1; }
mkdir -p "$OUT"
render() {  # rendition, points, scale
    "$ICTOOL" Packaging/AppIcon.icon --export-image --output-file "$OUT/$1-$2pt@$3x.png" \
        --platform macOS --rendition "$1" --width "$2" --height "$2" --scale "$3" >/dev/null
}
for rendition in Default Dark TintedLight TintedDark ClearLight ClearDark; do
    render "$rendition" 512 1
done
for points in 16 32 128 256 512; do
    for scale in 1 2; do
        render Default "$points" "$scale"
        render Dark "$points" "$scale"
    done
done
echo "Rendered $(ls "$OUT" | wc -l | tr -d ' ') images to $OUT"
