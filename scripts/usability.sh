#!/bin/bash
# Runs the persona UI tests on an iPhone and an iPad simulator and collects screenshots + journals in ./usability.
# Pass "iphone" or "ipad" to run only that one (CI runs them side by side).
# ONLY_TESTS="testA testB" runs just those, to check a fix quickly.
set -uo pipefail
OUT="$PWD/usability"
mkdir -p "$OUT"

xcodebuild build-for-testing -project BoardApp.xcodeproj -scheme BoardApp \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath build -quiet CODE_SIGNING_ALLOWED=NO || exit 1

pick() {
  xcrun simctl list devices available -j | python3 -c "
import json,sys,re
d=json.load(sys.stdin)['devices']
c=[(rt,x) for rt,xs in d.items() if 'iOS' in rt for x in xs if re.search(sys.argv[1], x['name'])]
c.sort(key=lambda t: t[0])
print(c[-1][1]['udid'] if c else '')" "$1"
}

status=0
for spec in "iPhone 1[0-9] Pro$|iphone" "iPad Pro 13|ipad"; do
  pattern=${spec%%|*}; label=${spec##*|}
  [ -n "${1:-}" ] && [ "$1" != "$label" ] && continue
  udid=$(pick "$pattern")
  [ -z "$udid" ] && { echo "no simulator for $pattern"; status=1; continue; }
  xcrun simctl boot "$udid" 2>/dev/null || true
  xcrun simctl bootstatus "$udid" -b
  xcrun simctl status_bar "$udid" override --time "9:41" --batteryState charged --batteryLevel 100 2>/dev/null || true
  xcrun simctl ui "$udid" appearance light
  if [ -n "${ONLY_TESTS:-}" ]; then
    only=()
    for t in $ONLY_TESTS; do only+=(-only-testing:"BoardAppUITests/PersonaUsabilityTests/$t"); done
    TEST_RUNNER_SHOT_DIR="$OUT" xcodebuild test-without-building -project BoardApp.xcodeproj -scheme BoardApp \
      -destination "id=$udid" -derivedDataPath build "${only[@]}" \
      -resultBundlePath "build/$label-only.xcresult" 2>&1 | grep -E "error|failed|passed|Test Case|XCTAssert" | tail -40 \
      | tee "$OUT/xcodebuild-$label-only.txt"
    [ "${PIPESTATUS[0]}" -ne 0 ] && status=1
    xcrun simctl shutdown "$udid" || true
    continue
  fi
  TEST_RUNNER_SHOT_DIR="$OUT" xcodebuild test-without-building -project BoardApp.xcodeproj -scheme BoardApp \
    -destination "id=$udid" -derivedDataPath build -only-testing:"BoardAppUITests/PersonaUsabilityTests/testTextFieldsKeepKeyboard" \
    -only-testing:"BoardAppUITests/PersonaUsabilityTests/testReturnAddsLineInCards" \
    -only-testing:"BoardAppUITests/PersonaUsabilityTests/testLongDocument" \
    -only-testing:"BoardAppUITests/PersonaUsabilityTests/testWritingOnTheBoard" \
    -only-testing:"BoardAppUITests/PersonaUsabilityTests/testCalendarDraft" \
    -only-testing:"BoardAppUITests/PersonaUsabilityTests/testCalendarPlanning" \
    -only-testing:"BoardAppUITests/PersonaUsabilityTests/testInboxSorting" \
    -only-testing:"BoardAppUITests/PersonaUsabilityTests/testQuickCapture" \
    -only-testing:"BoardAppUITests/PersonaUsabilityTests/testAreaAddButtons" \
    -only-testing:"BoardAppUITests/PersonaUsabilityTests/testGraphNodeTapAndDrag" \
    -only-testing:"BoardAppUITests/PersonaUsabilityTests/testSortingBoardsInAnArea" \
    -only-testing:"BoardAppUITests/PersonaUsabilityTests/testAffiliations" \
    -only-testing:"BoardAppUITests/PersonaUsabilityTests/testAffiliationCalendar" \
    -only-testing:"BoardAppUITests/PersonaUsabilityTests/testMovingAroundOverCards" \
    -only-testing:"BoardAppUITests/PersonaUsabilityTests/testPictures" \
    -only-testing:"BoardAppUITests/PersonaUsabilityTests/testPhotoUpload" \
    -only-testing:"BoardAppUITests/PersonaUsabilityTests/testChosenAlarmTime" \
    -only-testing:"BoardAppUITests/PersonaUsabilityTests/testMorningDigest" \
    -only-testing:"BoardAppUITests/PersonaUsabilityTests/testPanelAdd" \
    -resultBundlePath "build/$label-keyboard.xcresult" 2>&1 | grep -E "error|failed|passed|Test Case|XCTAssert" | tail -40 \
    | tee "$OUT/xcodebuild-$label-keyboard.txt"
  [ "${PIPESTATUS[0]}" -ne 0 ] && status=1
  for look in light dark; do
    xcrun simctl ui "$udid" appearance "$look"
    test=PersonaUsabilityTests/testPersonaJourney
    [ "$look" = dark ] && test=PersonaUsabilityTests/testDarkTour
    TEST_RUNNER_SHOT_DIR="$OUT" xcodebuild test-without-building -project BoardApp.xcodeproj -scheme BoardApp \
      -destination "id=$udid" -derivedDataPath build -only-testing:"BoardAppUITests/$test" \
      -resultBundlePath "build/$label-$look.xcresult" 2>&1 | grep -E "error|failed|passed|Test Case|XCTAssert" | tail -40 \
      | tee "$OUT/xcodebuild-$label-$look.txt"
    [ "${PIPESTATUS[0]}" -ne 0 ] && status=1
  done
  xcrun simctl shutdown "$udid" || true
done
# Crash reports of the app, if it died during a run.
mkdir -p "$OUT/crashes"
find ~/Library/Logs/DiagnosticReports -name '*Board*' -exec cp {} "$OUT/crashes/" \; 2>/dev/null
for r in build/*.xcresult; do
  xcrun xcresulttool get test-results tests --path "$r" 2>/dev/null | head -c 20000 > "$OUT/crashes/$(basename "$r" .xcresult)-tests.json" || true
done
find "$OUT" -type f | sort
exit "$status"
