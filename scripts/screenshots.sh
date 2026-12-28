#!/bin/bash
# Usage: scripts/screenshots.sh <simulator .app> <output folder>
set -euo pipefail
app=$1
out=$2
bundle=com.mikkelfrandsen.nightapp
mkdir -p "$out"

xcrun simctl boot "iPhone 17" 2>/dev/null || true
xcrun simctl bootstatus "iPhone 17" -b >/dev/null
xcrun simctl status_bar booted override --time 22:30 --batteryState charged --batteryLevel 100
xcrun simctl install booted "$app"

shot() {
  local name=$1
  shift
  xcrun simctl launch --terminate-running-process booted "$bundle" "$@"
  sleep 6
  xcrun simctl io booted screenshot "$out/$name.png"
}

shot home
