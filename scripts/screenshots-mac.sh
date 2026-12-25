#!/bin/bash
# Builds the Mac app, runs it with demo data and saves screenshots of the board panel to ./screenshots-mac.
set -euo pipefail
OUT=screenshots-mac
mkdir -p "$OUT"

xcodebuild build -project BoardApp.xcodeproj -scheme BoardApp \
  -destination 'platform=macOS' -derivedDataPath build -quiet CODE_SIGNING_ALLOWED=NO
APP=$(find "$PWD/build/Build/Products" -maxdepth 2 -name "BoardApp.app" -not -path "*iphone*" | head -1)

shoot() { # name appearance [launch args...]
  local name=$1 look=$2; shift 2
  if [ "$look" = dark ]; then defaults write -g AppleInterfaceStyle Dark; else defaults delete -g AppleInterfaceStyle 2>/dev/null || true; fi
  "$APP/Contents/MacOS/BoardApp" -demo YES -demoBoard "이사 준비" -ApplePersistenceIgnoreState YES \
    -panel.open YES -AppleLanguages "(ko)" -AppleLocale ko_KR "$@" >/dev/null 2>&1 &
  local pid=$!
  sleep 8
  osascript -e 'tell application "System Events" to set frontmost of (first process whose unix id is '"$pid"') to true' || true
  sleep 1
  screencapture -x "$OUT/$name.png"
  kill "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
  echo "saved $name"
}

shoot mac-1-tasks-dark dark -panel.tab tasks -panel.showCompleted YES
shoot mac-2-events-dark dark -panel.tab events
shoot mac-3-task-detail-dark dark -demoSelect "관리비 정산"
shoot mac-4-tasks-light light -panel.tab tasks
shoot mac-5-event-detail-light light -demoSelect "부동산 미팅"
ls -la "$OUT"
