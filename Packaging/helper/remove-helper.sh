#!/bin/bash
# Removes Sightglass's privileged helper: stops it and deletes its program, its launchd job and
# its socket. Run as root (the app asks for an administrator), or by hand:
#   sudo "/Applications/Sightglass.app/Contents/Resources/helper/remove-helper.sh"
set -euo pipefail
LABEL=io.github.lvlohammadi.sightglass.helper
[ "$(id -u)" = 0 ] || { echo "remove-helper.sh: run as root (the app asks for an administrator)" >&2; exit 77; }
launchctl bootout system "/Library/LaunchDaemons/$LABEL.plist" 2>/dev/null || true
rm -f "/Library/LaunchDaemons/$LABEL.plist" "/Library/PrivilegedHelperTools/$LABEL" "/var/run/$LABEL.socket"
echo "Removed $LABEL"
