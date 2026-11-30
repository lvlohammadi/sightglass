#!/bin/bash
# Fails if any file under the given folders (a built Sightglass.app, a release folder)
# holds an absolute path into a home folder: `strings -a` on every regular file, looking
# for "/Users/". The only allowed ones are the documented example paths:
#   /Users/dev/…   the sample data in DeveloperPreviewData.swift and the gallery
#   /Users/demo/…  the --demo data set (Sources/SightglassEngine/Demo, Sources/SightglassUI/Demo)
#   /Users/…       the placeholder Copy diagnostics writes in place of a user name
#
#   scripts/check-paths.sh build/Sightglass.app [more folders or files]
set -euo pipefail
[ $# -gt 0 ] || { echo "usage: $0 <folder or file>..." >&2; exit 64; }

ALLOWED='/Users/(dev|demo)(/|$|[^A-Za-z0-9._-])|/Users/…|/Users/\[\^'
FOUND=0
while IFS= read -r -d '' file; do
    hits="$(strings -a "$file" 2>/dev/null | grep -o '/Users/[^[:space:]"]*' | grep -Ev "^($ALLOWED)" | sort -u || true)"
    if [ -n "$hits" ]; then
        FOUND=1
        echo "$file:"
        printf '%s\n' "$hits" | head -20 | sed 's/^/    /'
    fi
done < <(find "$@" -type f -print0)
if [ "$FOUND" = 1 ]; then
    echo "check-paths.sh: home-folder paths found in the files above" >&2
    exit 1
fi
echo "No home-folder paths in: $*"
