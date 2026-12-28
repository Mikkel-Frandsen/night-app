#!/bin/bash
# Usage: scripts/screenshots.sh <simulator .app> <output folder>
set -euo pipefail
app=$1
out=$2
bundle=com.mikkelfrandsen.nightapp
mkdir -p "$out"

phone=$(xcrun simctl list devices available 'iOS 26.2' | grep -E '^ +iPhone 17 \(' | grep -oE '[0-9A-F-]{36}' | head -1)
xcrun simctl bootstatus "$phone" -b >/dev/null
xcrun simctl status_bar "$phone" override --time 22:30 --batteryState charged --batteryLevel 100
xcrun simctl install "$phone" "$app"

shot() {
  local name=$1
  shift
  xcrun simctl launch --terminate-running-process "$phone" "$bundle" "$@"
  sleep 25 # The runner's simulator is slow to draw the first screen.
  xcrun simctl io "$phone" screenshot "$out/$name.png"
}

shot home
shot done -demo done
shot error -demo error
shot settings -demo settings
