#!/bin/bash
# Measures Sightglass's own CPU and memory from outside the process.
#   scripts/measure-overhead.sh <seconds> [label]
# CPU is the change in the process's CPU time (user + system, from ps) divided by the
# wall time, as a share of one core. Memory is the physical footprint from footprint(1),
# the figure Activity Monitor shows, sampled every 10 s; the peak and the last are kept.
set -euo pipefail
SECONDS_TO_RUN="${1:-300}"
LABEL="${2:-run}"
[ "$SECONDS_TO_RUN" -gt 0 ] 2>/dev/null || { echo "usage: $0 <seconds> [label]" >&2; exit 64; }
PIDS="$(pgrep -x Sightglass || true)"
[ -n "$PIDS" ] || { echo "Sightglass is not running" >&2; exit 1; }
[ "$(echo "$PIDS" | wc -l | tr -d ' ')" -eq 1 ] || { echo "More than one Sightglass is running: $PIDS" >&2; exit 1; }
PID="$PIDS"

cputime() {  # ps TIME as seconds, "M:SS.ss" or "H:MM:SS.ss"
    ps -o time= -p "$PID" | awk -F: '{ if (NF == 3) print $1 * 3600 + $2 * 60 + $3; else print $1 * 60 + $2 }'
}
footprint_mb() {
    footprint -p "$PID" 2>/dev/null | awk '/phys_footprint:/ { v = $2; u = $3; if (u == "KB") v /= 1024; if (u == "GB") v *= 1024; print v; exit }'
}

START_CPU="$(cputime)"; START=$(date +%s)
PEAK=0; LAST=0
END=$((START + SECONDS_TO_RUN))
while [ "$(date +%s)" -lt "$END" ]; do
    sleep 10
    LAST="$(footprint_mb)"
    PEAK="$(echo "$LAST $PEAK" | awk '{ print ($1 > $2) ? $1 : $2 }')"
done
END_CPU="$(cputime)"; ELAPSED=$(( $(date +%s) - START ))
CPU_PCT="$(echo "$START_CPU $END_CPU $ELAPSED" | awk '{ printf "%.3f", ($2 - $1) / $3 * 100 }')"
echo "$LABEL: ${ELAPSED} s, CPU ${CPU_PCT}% of one core (cpu time $(printf '%.2f' "$START_CPU") -> $(printf '%.2f' "$END_CPU") s), footprint last ${LAST} MB, peak ${PEAK} MB"
