#!/bin/bash
# Builds the app for the simulator, runs it with demo data and saves screenshots to ./screenshots.
set -euo pipefail
OUT=screenshots
mkdir -p "$OUT"
BUNDLE=com.unsugaredatelier.boardapp

xcodebuild build -project BoardApp.xcodeproj -scheme BoardApp \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath build -quiet CODE_SIGNING_ALLOWED=NO
APP=$(find build/Build/Products -name "BoardApp.app" -path "*iphonesimulator*" | head -1)

pick() { # newest available device whose name matches $1
  xcrun simctl list devices available -j | python3 -c "
import json,sys,re
d=json.load(sys.stdin)['devices']
c=[(rt,x) for rt,xs in d.items() if 'iOS' in rt for x in xs if re.search(sys.argv[1], x['name'])]
c.sort(key=lambda t: t[0])
print(c[-1][1]['udid'] if c else '')" "$1"
}

shoot() { # udid name appearance [launch args...]
  local udid=$1 name=$2 look=$3; shift 3
  xcrun simctl ui "$udid" appearance "$look"
  xcrun simctl terminate "$udid" "$BUNDLE" 2>/dev/null || true
  xcrun simctl launch "$udid" "$BUNDLE" -demo YES -AppleLanguages "(ko)" -AppleLocale ko_KR "$@" >/dev/null
  sleep 9
  xcrun simctl io "$udid" screenshot "$OUT/$name.png"
  echo "saved $name"
}

for spec in "iPad Pro 13|ipad" "iPhone 1[0-9] Pro$|iphone"; do
  pattern=${spec%%|*}; label=${spec##*|}
  udid=$(pick "$pattern")
  [ -z "$udid" ] && { echo "no simulator for $pattern"; continue; }
  xcrun simctl boot "$udid" 2>/dev/null || true
  xcrun simctl bootstatus "$udid" -b
  xcrun simctl status_bar "$udid" override --time "9:41" --batteryState charged --batteryLevel 100 2>/dev/null || true
  xcrun simctl install "$udid" "$APP"
  if [ "$label" = ipad ]; then
    shoot "$udid" "${label}-1-board-light" light -demoBoard "이사 준비"
    shoot "$udid" "${label}-2-board-dark" dark -demoBoard "이사 준비"
    shoot "$udid" "${label}-3-tasks" light -demoDestination tasks
    shoot "$udid" "${label}-4-calendar" light -demoDestination calendar
    shoot "$udid" "${label}-5-graph" light -demoDestination graph
    shoot "$udid" "${label}-6-calendar-dark" dark -demoDestination calendar
    shoot "$udid" "${label}-9-inbox" light -demoDestination inbox
    shoot "$udid" "${label}-calendar-week" light -demoDestination calendar -calendar.mode week
    shoot "$udid" "${label}-calendar-list" light -demoDestination calendar -calendar.mode list
    shoot "$udid" "${label}-7-panel-events" light -demoBoard "이사 준비" -panel.tab events
    shoot "$udid" "${label}-8-panel-detail" light -demoBoard "이사 준비" -demoSelect "부동산 미팅"
  else
    shoot "$udid" "${label}-1-sidebar" light
    shoot "$udid" "${label}-2-board" light -demoBoard "이사 준비"
    shoot "$udid" "${label}-3-calendar" light -demoDestination calendar
    shoot "$udid" "${label}-calendar-day" light -demoDestination calendar -calendar.mode day
    shoot "$udid" "${label}-calendar-3days" dark -demoDestination calendar -calendar.mode week
    shoot "$udid" "${label}-calendar-list" light -demoDestination calendar -calendar.mode list
    shoot "$udid" "${label}-4-board-dark" dark -demoBoard "이사 준비"
    shoot "$udid" "${label}-5-tasks" light -demoDestination tasks
    shoot "$udid" "${label}-9-inbox" light -demoDestination inbox
    shoot "$udid" "${label}-graph-dark" dark -demoDestination graph
    shoot "$udid" "${label}-6-panel-tasks" light -demoBoard "이사 준비" -demoPanel YES -panel.tab tasks
    shoot "$udid" "${label}-7-panel-events-dark" dark -demoBoard "이사 준비" -demoPanel YES -panel.tab events
    shoot "$udid" "${label}-8-panel-detail" light -demoBoard "이사 준비" -demoPanel YES -demoSelect "관리비 정산"
  fi
  xcrun simctl shutdown "$udid" || true
done
ls -la "$OUT"
