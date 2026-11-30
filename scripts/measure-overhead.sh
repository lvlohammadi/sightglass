#!/bin/bash
# Measures Sightglass's own CPU and memory from outside the process.
#   scripts/measure-overhead.sh [--pid <pid>] [--budget menubar|panel|window] <seconds> [label]
# --pid measures that process (when more than one Sightglass runs, for example another build).
# --budget fails (exit 2) when the run is over that state's budget (PRD section 9): menu bar
# only 0.5% of one core and 80 MB; one panel open 2% and 120 MB; the main window 5% and 200 MB.
# CPU is the change in the process's CPU time (user + system, from ps) divided by the
# wall time, as a share of one core. Memory is the physical footprint from footprint(1),
# the figure Activity Monitor shows, sampled every 10 s; the peak and the last are kept.
set -euo pipefail
PID_GIVEN=""
if [ "${1:-}" = "--pid" ]; then PID_GIVEN="${2:-}"; shift 2; fi
BUDGET=""
if [ "${1:-}" = "--budget" ]; then BUDGET="${2:-}"; shift 2; fi
case "$BUDGET" in
    "") ;;
    menubar) BUDGET_CPU=0.5; BUDGET_MB=80 ;;
    panel) BUDGET_CPU=2; BUDGET_MB=120 ;;
    window) BUDGET_CPU=5; BUDGET_MB=200 ;;
    *) echo "--budget must be menubar, panel or window" >&2; exit 64 ;;
esac
SECONDS_TO_RUN="${1:-300}"
LABEL="${2:-run}"
[ "$SECONDS_TO_RUN" -gt 0 ] 2>/dev/null || { echo "usage: $0 <seconds> [label]" >&2; exit 64; }
if [ -n "$PID_GIVEN" ]; then
    kill -0 "$PID_GIVEN" 2>/dev/null || { echo "No process $PID_GIVEN" >&2; exit 1; }
    PIDS="$PID_GIVEN"
else
    PIDS="$(pgrep -x Sightglass || true)"
fi
[ -n "$PIDS" ] || { echo "Sightglass is not running" >&2; exit 1; }
[ "$(echo "$PIDS" | wc -l | tr -d ' ')" -eq 1 ] || { echo "More than one Sightglass is running: $PIDS" >&2; exit 1; }
PID="$PIDS"

# A measurement copy (any bundle identifier but the released app's) must not write the owner's
# history: two writers on one file corrupt it and inflate the measured cost.
OWNER_DB="$HOME/Library/Application Support/Sightglass/history.sqlite"
EXE_PATH="$(ps -o comm= -p "$PID")"
PLIST="$(dirname "$(dirname "$EXE_PATH")")/Info.plist"
BUNDLE_ID="$( [ -f "$PLIST" ] && /usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$PLIST" 2>/dev/null || echo "")"
if [ "$BUNDLE_ID" != "io.github.lvlohammadi.sightglass" ] && lsof -p "$PID" -Fn 2>/dev/null | grep -qx "n$OWNER_DB"; then
    echo "Refusing: $PID ($BUNDLE_ID) has the owner's history file open ($OWNER_DB). Use a copy with its own bundle identifier from 1.0.1 on, or --history-file." >&2
    exit 3
fi

cputime() {  # ps TIME as seconds, "M:SS.ss" or "H:MM:SS.ss"
    ps -o time= -p "$PID" | awk -F: '{ if (NF == 3) print $1 * 3600 + $2 * 60 + $3; else print $1 * 60 + $2 }'
}
footprint_mb() {
    footprint -p "$PID" 2>/dev/null | awk '/phys_footprint:/ { v = $2; u = $3; if (u == "KB") v /= 1024; if (u == "GB") v *= 1024; print v; exit }'
}

# The app's own CPU energy, from its rusage counter, in 60 s windows by the CLI.
CLI="$(cd "$(dirname "$0")/.." && swift build -c release --show-bin-path)/sightglass"
ENERGY_LOG="$(mktemp -t sightglass-energy)"
if [ -x "$CLI" ]; then
    ( while :; do "$CLI" top --processes --json --count 500 --interval 60 2>/dev/null \
        | python3 -c "import json,sys; r=[x for x in json.load(sys.stdin) if x['pid']==$PID]; print(r[0]['energyWatts'] if r else '')" >> "$ENERGY_LOG"; done ) &
    ENERGY_LOOP=$!
fi

START_CPU="$(cputime)"; START=$(date +%s)
PEAK=0; LAST=0
END=$((START + SECONDS_TO_RUN))
while [ "$(date +%s)" -lt "$END" ]; do
    sleep 10
    LAST="$(footprint_mb)"
    PEAK="$(echo "$LAST $PEAK" | awk '{ print ($1 > $2) ? $1 : $2 }')"
done
END_CPU="$(cputime)"; ELAPSED=$(( $(date +%s) - START ))
# Stop only this script's own energy loop and its children, never other sessions' commands.
if [ -n "${ENERGY_LOOP:-}" ]; then pkill -P "$ENERGY_LOOP" 2>/dev/null; kill "$ENERGY_LOOP" 2>/dev/null; fi
CPU_PCT="$(echo "$START_CPU $END_CPU $ELAPSED" | awk '{ printf "%.3f", ($2 - $1) / $3 * 100 }')"
ENERGY="$(awk 'NF { s += $1; n++ } END { if (n) printf "%.0f mW over %d windows", s / n * 1000, n; else print "not measured" }' "$ENERGY_LOG")"
rm -f "$ENERGY_LOG"
echo "$LABEL: ${ELAPSED} s, CPU ${CPU_PCT}% of one core (cpu time $(printf '%.2f' "$START_CPU") -> $(printf '%.2f' "$END_CPU") s), footprint last ${LAST} MB, peak ${PEAK} MB, CPU energy ${ENERGY}"
if [ -n "$BUDGET" ]; then
    if awk -v c="$CPU_PCT" -v m="$PEAK" -v bc="$BUDGET_CPU" -v bm="$BUDGET_MB" 'BEGIN { exit !(c > bc || m > bm) }'; then
        echo "OVER BUDGET ($BUDGET: ${BUDGET_CPU}% and ${BUDGET_MB} MB): CPU ${CPU_PCT}%, peak ${PEAK} MB" >&2
        exit 2
    fi
    echo "within budget ($BUDGET: ${BUDGET_CPU}% and ${BUDGET_MB} MB)"
fi
