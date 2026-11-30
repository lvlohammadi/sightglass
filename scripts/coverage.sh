#!/bin/bash
# Line coverage per target, for docs/coverage.md.
#   scripts/coverage.sh            runs `swift test --enable-code-coverage`, then reports
#   scripts/coverage.sh --report   reports from the last coverage run
# Every test bundle's profile is merged and reported against every test binary, so a target
# tested from several bundles (the engine is) counts each line once.
set -euo pipefail
cd "$(dirname "$0")/.."
[ "${1:-}" = "--report" ] || swift test --enable-code-coverage >/dev/null
PRODUCTS="$(dirname "$(swift test --show-codecov-path 2>/dev/null | tail -1)")/.."
WORK="$(mktemp -d -t sightglass-coverage)"
trap 'rm -rf "$WORK"' EXIT
xcrun llvm-profdata merge -sparse "$PRODUCTS"/codecov/*.profraw -o "$WORK/all.profdata"
OBJECTS=()
for bundle in "$PRODUCTS"/*.xctest; do
    name="$(basename "$bundle" .xctest)"
    [ -f "$bundle/Contents/MacOS/$name" ] && OBJECTS+=(-object "$bundle/Contents/MacOS/$name")
done
# The first binary is positional, the others follow as -object.
xcrun llvm-cov export -summary-only -instr-profile "$WORK/all.profdata" "${OBJECTS[1]}" "${OBJECTS[@]:2}" > "$WORK/coverage.json"
python3 - "$WORK/coverage.json" "$PWD/Sources/" <<'PY'
import collections, json, sys
data, root = json.load(open(sys.argv[1])), sys.argv[2]
lines = collections.defaultdict(lambda: [0, 0])
for f in data["data"][0]["files"]:
    if f["filename"].startswith(root):
        target = f["filename"][len(root):].split("/")[0]
        s = f["summary"]["lines"]
        lines[target][0] += s["covered"]; lines[target][1] += s["count"]
print("| Target | Lines covered | Coverage |\n|---|---|---|")
total = [0, 0]
for target, (c, n) in sorted(lines.items()):
    print(f"| {target} | {c:,} of {n:,} | {100 * c / n:.1f}% |")
    total[0] += c; total[1] += n
print(f"| **All** | {total[0]:,} of {total[1]:,} | {100 * total[0] / total[1]:.1f}% |")
PY
