#!/bin/bash
# Usage: scripts/screenshots.sh <simulator .app> <output folder> <booted simulator id>
set -euo pipefail
app=$1
out=$2
phone=$3
bundle=com.mikkelfrandsen.nightapp
mkdir -p "$out"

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
