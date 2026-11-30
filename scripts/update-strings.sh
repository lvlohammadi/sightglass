#!/bin/bash
# Brings Sources/SightglassUI/Resources/Localizable.xcstrings up to date with the strings in the app's sources
# and in the engine, module and CLI targets:
# String(localized:), LocalizedStringResource and SwiftUI's Text, Button, Toggle, Label…
# New strings are added, strings no longer used are marked stale, translations are kept.
#   scripts/update-strings.sh          (needs Xcode: xcstringstool)
#   scripts/update-strings.sh --check  (fails if the catalog is not up to date; used by CI)
set -euo pipefail
cd "$(dirname "$0")/.."
CATALOG=Sources/SightglassUI/Resources/Localizable.xcstrings
TOOL="$(xcrun --find xcstringstool 2>/dev/null)" || { echo "update-strings.sh: needs Xcode (xcstringstool)" >&2; exit 1; }
WORK="$(mktemp -d -t sightglass-strings)"
trap 'rm -rf "$WORK"' EXIT

[ -f "$CATALOG" ] || printf '{\n  "sourceLanguage" : "en",\n  "strings" : {\n\n  },\n  "version" : "1.0"\n}\n' > "$CATALOG"
cp "$CATALOG" "$WORK/before.xcstrings"
# The app's own sources, and the engine and module targets whose text is looked up in the app
# bundle (String(localized:bundle: .sightglass)).
find Sources/SightglassUI Sources/SightglassEngine Sources/SightglassInsights Sources/SightglassDeveloper \
     Sources/SightglassAI Sources/SightglassNetwork Sources/SightglassPackages Sources/SightglassHistory \
     Sources/SightglassCLI -name '*.swift' -print0 | xargs -0 "$TOOL" extract --modern-localizable-strings --SwiftUI --output-directory "$WORK/data"
"$TOOL" sync "$CATALOG" --stringsdata "$WORK"/data/*.stringsdata
if [ "${1:-}" = "--check" ]; then
    if ! cmp -s "$CATALOG" "$WORK/before.xcstrings"; then
        cp "$WORK/before.xcstrings" "$CATALOG"
        echo "update-strings.sh: Sources/SightglassUI/Resources/Localizable.xcstrings is out of date; run scripts/update-strings.sh" >&2
        exit 1
    fi
    echo "String catalog is up to date ($("$TOOL" print "$CATALOG" | grep -c . ) lines)"
else
    echo "Updated $CATALOG: $(python3 -c "import json,sys; print(len(json.load(open(sys.argv[1]))['strings']))" "$CATALOG") strings"
fi
