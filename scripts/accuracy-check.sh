#!/bin/bash
# Compares per-process CPU and memory from Sightglass with top(1) over the same window.
#   scripts/accuracy-check.sh [seconds]
# top's second sample under-reports busy processes (it covers its own start-up), so top
# runs three samples and its third is compared with a Sightglass window that starts at
# top's second sample and has the same length.
set -euo pipefail
cd "$(dirname "$0")/.."
WINDOW="${1:-5}"
# Always build, so the check measures the code in this working tree.
swift build -c release --product sightglass >/dev/null
BIN="$(swift build -c release --show-bin-path)/sightglass"
TMP="$(mktemp -d)"

top -l 3 -s "$WINDOW" -o cpu -n 40 -stats pid,command,cpu,mem > "$TMP/top.txt" &
TOP_PID=$!
sleep "$WINDOW"
"$BIN" top --processes --json --count 400 --interval "$WINDOW" > "$TMP/sg.json"
wait "$TOP_PID"

python3 - "$TMP/top.txt" "$TMP/sg.json" <<'PY'
import json, re, sys
top_txt, sg_json = sys.argv[1], sys.argv[2]
blocks = open(top_txt).read().split("Processes:")
third = blocks[-1]
units = {"B": 1, "K": 1024, "M": 1024 ** 2, "G": 1024 ** 3}
top = {}
for line in third.splitlines():
    m = re.match(r"\s*(\d+)\s+(.+?)\s+(\d+\.\d+)\s+(\d+(?:\.\d+)?)([BKMG])\+?-?\s*$", line)
    if m:
        top[int(m.group(1))] = (m.group(2).strip(), float(m.group(3)), float(m.group(4)) * units[m.group(5)])
sg = {r["pid"]: r for r in json.load(open(sg_json))}
rows = []
for pid, (name, cpu, mem) in top.items():
    if pid in sg and (cpu >= 1.0 or sg[pid]["cpu"] * 100 >= 1.0):
        r = sg[pid]
        rows.append((name[:24], pid, r["cpu"] * 100, cpu, r["footprintBytes"], mem))
rows.sort(key=lambda r: -r[3])
print(f"{'PROCESS':24} {'PID':>6} {'SG CPU':>7} {'TOP CPU':>7} {'DIFF':>6}  {'SG MEM':>9} {'TOP MEM':>9} {'DIFF':>7}")
cpu_diffs, mem_diffs = [], []
for name, pid, c1, c2, m1, m2 in rows[:15]:
    md = (m1 - m2) / m2 * 100 if m2 else 0
    cpu_diffs.append(abs(c1 - c2)); mem_diffs.append(abs(md))
    print(f"{name:24} {pid:6d} {c1:6.1f}% {c2:6.1f}% {c1 - c2:+5.1f}  {m1 / 1048576:7.1f}MB {m2 / 1048576:7.1f}MB {md:+6.1f}%")
if cpu_diffs:
    print(f"\n{len(cpu_diffs)} processes. CPU difference: mean {sum(cpu_diffs) / len(cpu_diffs):.2f} points, max {max(cpu_diffs):.2f}. "
          f"Memory difference: mean {sum(mem_diffs) / len(mem_diffs):.2f}%, max {max(mem_diffs):.2f}%.")
    print("Budget (PRD 9): within 2 percentage points of CPU and 5% of memory.")
PY
rm -rf "$TMP"
