#!/bin/bash
# Installs Sightglass's optional privileged helper as a launchd daemon. Run as root: the app
# runs it through macOS's administrator prompt, or by hand:
#   sudo "/Applications/Sightglass.app/Contents/Resources/helper/install-helper.sh" "$(id -u)"
#
# What it does, and nothing else:
#   - copies Contents/Helpers/sightglass-helper to /Library/PrivilegedHelperTools/
#     io.github.lvlohammadi.sightglass.helper (root:wheel, 0755)
#   - writes /Library/LaunchDaemons/io.github.lvlohammadi.sightglass.helper.plist, which runs
#     it as root with --allowed-uid <uid>: only that user's Sightglass may ask it anything
#   - loads it with launchctl
# remove-helper.sh undoes all three.
set -euo pipefail
LABEL=io.github.lvlohammadi.sightglass.helper
TOOL=/Library/PrivilegedHelperTools/$LABEL
PLIST=/Library/LaunchDaemons/$LABEL.plist

[ "$(id -u)" = 0 ] || { echo "install-helper.sh: run as root (the app asks for an administrator)" >&2; exit 77; }
USER_ID="${1:-}"
[[ "$USER_ID" =~ ^[0-9]+$ ]] && [ "$USER_ID" -ge 500 ] || { echo "usage: install-helper.sh <uid of the user running Sightglass>" >&2; exit 64; }
APP="$(cd "$(dirname "$0")/../../.." && pwd)"
SOURCE="$APP/Contents/Helpers/sightglass-helper"
[ -x "$SOURCE" ] || { echo "install-helper.sh: no helper in $APP" >&2; exit 66; }
codesign --verify --strict "$SOURCE" || { echo "install-helper.sh: the helper's signature does not verify" >&2; exit 65; }

launchctl bootout system "$PLIST" 2>/dev/null || true
install -d -o root -g wheel -m 0755 /Library/PrivilegedHelperTools
install -o root -g wheel -m 0755 "$SOURCE" "$TOOL"
cat > "$PLIST" <<PLISTEND
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key><string>$LABEL</string>
    <key>ProgramArguments</key>
    <array><string>$TOOL</string><string>--allowed-uid</string><string>$USER_ID</string></array>
    <key>RunAtLoad</key><true/>
    <key>KeepAlive</key><true/>
    <key>ProcessType</key><string>Background</string>
    <key>LowPriorityIO</key><true/>
</dict>
</plist>
PLISTEND
chown root:wheel "$PLIST"
chmod 0644 "$PLIST"
launchctl bootstrap system "$PLIST"
echo "Installed $LABEL for user $USER_ID"
