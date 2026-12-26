#!/bin/bash
# Builds the Mac app, runs it with demo data and saves screenshots of the board panel to ./screenshots-mac.
set -euo pipefail
OUT=screenshots-mac
mkdir -p "$OUT"

xcodebuild build -project BoardApp.xcodeproj -scheme BoardApp \
  -destination 'platform=macOS' -derivedDataPath build -quiet CODE_SIGNING_ALLOWED=NO
APP=$(find "$PWD/build/Build/Products" -maxdepth 2 -name "BoardApp.app" -not -path "*iphone*" | head -1)

cat > build/window-id.swift <<'SWIFT'
import CoreGraphics
let pid = Int(CommandLine.arguments[1])!
let windows = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as! [[String: Any]]
func area(_ w: [String: Any]) -> Double {
    let b = w[kCGWindowBounds as String] as! [String: Double]
    return b["Width"]! * b["Height"]!
}
let mine = windows.filter { $0[kCGWindowOwnerPID as String] as? Int == pid && $0[kCGWindowLayer as String] as? Int == 0 }
if let main = mine.max(by: { area($0) < area($1) }) { print(main[kCGWindowNumber as String]!) }
SWIFT
swiftc -o build/window-id build/window-id.swift

shoot() { # name appearance [launch args...]
  local name=$1 look=$2; shift 2
  osascript -e "tell application \"System Events\" to tell appearance preferences to set dark mode to $([ "$look" = dark ] && echo true || echo false)" || true
  "$APP/Contents/MacOS/BoardApp" -demo YES -demoBoard "이사 준비" -ApplePersistenceIgnoreState YES \
    -panel.open YES -AppleLanguages "(ko)" -AppleLocale ko_KR "$@" >/dev/null 2>&1 &
  local pid=$!
  sleep 8
  osascript -e 'tell application "System Events" to set frontmost of (first process whose unix id is '"$pid"') to true' || true
  sleep 1
  # The runner's display is smaller than the window: capture the window itself, not the screen.
  screencapture -x -o -l "$(./build/window-id "$pid")" "$OUT/$name.png" || screencapture -x "$OUT/$name.png"
  kill "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
  echo "saved $name"
}

shoot mac-1-tasks-dark dark -panel.tab tasks -panel.showCompleted YES
shoot mac-2-events-dark dark -panel.tab events
shoot mac-3-task-detail-dark dark -demoSelect "관리비 정산"
shoot mac-4-tasks-light light -panel.tab tasks
shoot mac-5-event-detail-light light -demoSelect "부동산 미팅"
shoot mac-6-inbox light -demoDestination inbox
shoot mac-7-task-list light -demoDestination tasks
shoot mac-8-calendar-week light -demoDestination calendar -calendar.mode week
shoot mac-9-calendar-month light -demoDestination calendar -calendar.mode month
shoot mac-10-calendar-day-dark dark -demoDestination calendar -calendar.mode day
shoot mac-11-calendar-list light -demoDestination calendar -calendar.mode list
shoot mac-12-add-task-light light -panel.tab tasks -demoAdd YES
shoot mac-13-add-event-dark dark -panel.tab events -demoAdd YES
ls -la "$OUT"
