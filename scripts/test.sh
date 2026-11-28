#!/bin/bash
# Runs the unit tests. With the Command Line Tools alone (no Xcode), the build
# sometimes fails to resolve the Swift Testing macro plugin ("plugin for module
# 'TestingMacros' not found"); the same command passes when repeated. This
# wrapper retries only on that one error and passes everything else through.
# Pass --tsan to run under Thread Sanitizer (separate build folder, about three times slower).
set -u
cd "$(dirname "$0")/.."
if [ "${1:-}" = "--tsan" ]; then
    shift
    set -- --sanitize=thread --scratch-path .build/tsan "$@"
fi
log="$(mktemp -t sightglass-test)"
for attempt in 1 2 3 4 5 6; do
    swift test "$@" >"$log" 2>&1
    status=$?
    if [ $status -ne 0 ] && grep -q "plugin for module 'TestingMacros' not found" "$log"; then
        echo "test.sh: Swift Testing macro plugin was not resolved (attempt $attempt), retrying" >&2
        continue
    fi
    cat "$log"; rm -f "$log"
    exit $status
done
cat "$log"; rm -f "$log"
exit 1
