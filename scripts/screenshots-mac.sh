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
let visible = mine.filter { $0[kCGWindowIsOnscreen as String] as? Bool == true }
if let main = (visible.isEmpty ? mine : visible).max(by: { area($0) < area($1) }) { print(main[kCGWindowNumber as String]!) }
SWIFT
swiftc -o build/window-id build/window-id.swift

# Drags one sidebar board onto the top edge of another with the real mouse, and checks the order.
cat > build/drag-board.swift <<'SWIFT'
import AppKit
import ApplicationServices
let app = AXUIElementCreateApplication(pid_t(CommandLine.arguments[1])!)
let (moved, target) = (CommandLine.arguments[2], CommandLine.arguments[3])
func value(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
    var v: CFTypeRef?
    return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
}
func frame(_ e: AXUIElement) -> CGRect {
    var p = CGPoint.zero, s = CGSize.zero
    if let v = value(e, kAXPositionAttribute) { AXValueGetValue(v as! AXValue, .cgPoint, &p) }
    if let v = value(e, kAXSizeAttribute) { AXValueGetValue(v as! AXValue, .cgSize, &s) }
    return CGRect(origin: p, size: s)
}
/// The leftmost text with this title: the sidebar's.
func find(_ title: String) -> CGRect? {
    var hits: [CGRect] = []
    func walk(_ e: AXUIElement, _ depth: Int) {
        if depth > 40 { return }
        if [kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute].contains(where: { value(e, $0) as? String == title || (value(e, $0) as? String)?.hasPrefix(title + ",") == true }) { hits.append(frame(e)) }
        for child in value(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] { walk(child, depth + 1) }
    }
    walk(app, 0)
    return hits.filter { $0.width > 0 }.min { $0.minX < $1.minX }
}
func mouse(_ type: CGEventType, _ p: CGPoint) {
    CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
    usleep(30_000)
}
print("accessibility allowed:", AXIsProcessTrusted())
guard let from = find(moved), let to = find(target) else { print("rows not found"); exit(1) }
print("before:", from, to)
let start = CGPoint(x: from.minX + 20, y: from.midY), end = CGPoint(x: to.minX + 30, y: to.minY + 3)
mouse(.mouseMoved, start); mouse(.leftMouseDown, start); usleep(300_000)
for i in 1...30 {
    let t = CGFloat(i) / 30
    mouse(.leftMouseDragged, CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t))
}
for _ in 0..<10 { mouse(.leftMouseDragged, end) }
if CommandLine.arguments.count > 4 {
    let shot = Process()
    shot.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    shot.arguments = ["-x", CommandLine.arguments[4]]
    try? shot.run(); shot.waitUntilExit()
}
mouse(.leftMouseUp, end)
sleep(2)
guard let a = find(moved), let b = find(target) else { print("rows gone"); exit(1) }
print("after:", a, b)
let ok = a.minY < b.minY && abs(a.minX - b.minX) < 2
print(ok ? "drag OK" : "drag FAILED")
exit(ok ? 0 : 1)
SWIFT
swiftc -o build/drag-board build/drag-board.swift

# Clicks sidebar boards with the real mouse, then presses the down arrow, and checks which board opened.
cat > build/click-boards.swift <<'SWIFT'
import AppKit
import ApplicationServices
let app = AXUIElementCreateApplication(pid_t(CommandLine.arguments[1])!)
func value(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
    var v: CFTypeRef?
    return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
}
func frame(_ e: AXUIElement) -> CGRect {
    var p = CGPoint.zero, s = CGSize.zero
    if let v = value(e, kAXPositionAttribute) { AXValueGetValue(v as! AXValue, .cgPoint, &p) }
    if let v = value(e, kAXSizeAttribute) { AXValueGetValue(v as! AXValue, .cgSize, &s) }
    return CGRect(origin: p, size: s)
}
/// The leftmost text with this title: the sidebar's.
func find(_ title: String) -> CGRect? {
    var hits: [CGRect] = []
    func walk(_ e: AXUIElement, _ depth: Int) {
        if depth > 40 { return }
        if [kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute].contains(where: { value(e, $0) as? String == title || (value(e, $0) as? String)?.hasPrefix(title + ",") == true }) { hits.append(frame(e)) }
        for child in value(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] { walk(child, depth + 1) }
    }
    walk(app, 0)
    return hits.filter { $0.width > 0 }.min { $0.minX < $1.minX }
}
func mouse(_ type: CGEventType, _ p: CGPoint) {
    CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
    usleep(30_000)
}
func windowTitle() -> String {
    (value(app, kAXWindowsAttribute) as? [AXUIElement] ?? []).compactMap { value($0, kAXTitleAttribute) as? String }.joined(separator: "|")
}
/// Waits up to 3 s for the window to show this title.
func shows(_ title: String) -> Bool {
    for _ in 0..<30 { if windowTitle().hasPrefix(title) { return true }; usleep(100_000) }
    return false
}
var failed = false
func check(_ what: String, _ title: String) {
    let ok = shows(title)
    if !ok { failed = true }
    print(ok ? "ok    " : "FAILED", what, "->", windowTitle())
}
// (board, how far right of the title's left edge)
for (title, x) in [("돈 관리", 14.0), ("건강", 14), ("이사 준비", 120), ("돈 관리", 120), ("브랜드 리뉴얼", 14)] {
    guard let row = find(title) else { print("FAILED \(title) not found"); failed = true; continue }
    let p = CGPoint(x: row.minX + x, y: row.midY)
    mouse(.mouseMoved, CGPoint(x: p.x + 3, y: p.y)); mouse(.mouseMoved, p); usleep(200_000)
    mouse(.leftMouseDown, p); usleep(90_000); mouse(.leftMouseUp, p)
    check("click \(title) +\(Int(x))", title)
    usleep(600_000) // or two clicks count as a double click
}
for down in [true, false] { CGEvent(keyboardEventSource: nil, virtualKey: 125, keyDown: down)?.post(tap: .cghidEventTap) }
check("down arrow from 브랜드 리뉴얼", "건강")
print(failed ? "click FAILED" : "click OK")
exit(failed ? 1 : 0)
SWIFT
swiftc -o build/click-boards build/click-boards.swift

# Checks that nothing inside the window is taller than the window: a long document once stretched
# the layout, which pushed the sidebar and the title under the toolbar.
cat > build/check-layout.swift <<'SWIFT'
import AppKit
import ApplicationServices
let app = AXUIElementCreateApplication(pid_t(CommandLine.arguments[1])!)
func value(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
    var v: CFTypeRef?
    return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
}
func frame(_ e: AXUIElement) -> CGRect {
    var p = CGPoint.zero, s = CGSize.zero
    if let v = value(e, kAXPositionAttribute) { AXValueGetValue(v as! AXValue, .cgPoint, &p) }
    if let v = value(e, kAXSizeAttribute) { AXValueGetValue(v as! AXValue, .cgSize, &s) }
    return CGRect(origin: p, size: s)
}
guard let window = (value(app, kAXWindowsAttribute) as? [AXUIElement])?.first else { print("no window"); exit(1) }
let bounds = frame(window)
print("window", bounds, "screen", NSScreen.main?.frame ?? .zero)
var failed = false
func walk(_ e: AXUIElement, _ depth: Int) {
    if depth > 14 { return }
    let role = value(e, kAXRoleAttribute) as? String ?? ""
    if role == kAXSplitGroupRole {
        let f = frame(e)
        let ok = f.minY >= bounds.minY - 1 && f.maxY <= bounds.maxY + 1
        if !ok { failed = true }
        print(ok ? "ok    " : "FAILED", role, f)
    }
    for child in value(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] { walk(child, depth + 1) }
}
walk(window, 0)
print(failed ? "layout FAILED" : "layout OK")
exit(failed ? 1 : 0)
SWIFT
swiftc -o build/check-layout build/check-layout.swift

shoot() { # name appearance [launch args...]
  local name=$1 look=$2; shift 2
  [[ -z "${ONLY_SHOTS:-}" || "$name" =~ $ONLY_SHOTS ]] || return 0
  osascript -e "tell application \"System Events\" to tell appearance preferences to set dark mode to $([ "$look" = dark ] && echo true || echo false)" || true
  "$APP/Contents/MacOS/BoardApp" -demo YES -demoBoard "이사 준비" -ApplePersistenceIgnoreState YES \
    -panel.open YES -AppleLanguages "(ko)" -AppleLocale ko_KR "$@" >"build/$name.log" 2>&1 &
  local pid=$!
  sleep 8
  osascript -e 'tell application "System Events" to set frontmost of (first process whose unix id is '"$pid"') to true' || true
  sleep 1
  if [ -n "${DRAG:-}" ]; then
    ./build/drag-board "$pid" "${DRAG%%>*}" "${DRAG##*>}" "$OUT/$name-while-dragging.png" 2>&1 | tee "$OUT/$name.txt" || true
  fi
  if [ -n "${CLICK:-}" ]; then
    ./build/click-boards "$pid" 2>&1 | tee "$OUT/$name.txt" || CLICKS_FAILED=1
  fi
  if [ -n "${WRITE:-}" ]; then
    # Types into the document that -demoWrite opened, with real key presses.
    # Says how long the app took to show it all, and where the time went (typing must stay quick).
    sample "$pid" 6 -file "build/$name.sample.txt" >/dev/null 2>&1 &
    local sampler=$!
    python3 - "$pid" <<'PY' | tee "$OUT/$name.txt" || WRITE_FAILED=1
import subprocess, sys, time
lines = ["# Writing here", "Plain **bold** and *tilted* words", "- one", "two", "", "[] to do", "", "> quoted", "", "```", "let a = 1", "```",
         "| a | b |", "|---|---|", "| 1 | 2 |", "", "Last line"]
def osa(script):
    return subprocess.run(["osascript", "-e", script], capture_output=True, text=True).stdout.strip()
start = time.time()
body = "\n".join(f'keystroke "{l}"\nkeystroke return' for l in lines)
osa(f'tell application "System Events"\n{body}\nend tell')
sent = time.time()
text = ""
while time.time() - start < 90:
    text = osa(f'tell application "System Events" to tell (first process whose unix id is {sys.argv[1]}) to get value of attribute "AXValue" of (value of attribute "AXFocusedUIElement")')
    if text.rstrip().endswith("Last line"): break
    time.sleep(0.3)
count = sum(len(l) + 1 for l in lines)
print(f"{count} keys: sent in {sent - start:.1f} s, shown after {time.time() - start:.1f} s")
print(text)
sys.exit(0 if text.rstrip().endswith("Last line") and "- one\n- two\n- [ ] to do\n> quoted\n```" in text else 1)
PY
    wait "$sampler" || true
    grep -v "^ *$" "build/$name.sample.txt" | awk '/Main Thread|com.apple.main-thread/{on=1} on' | head -400 > "$OUT/$name.sample.txt" || true
    sleep 1
  fi
  if [ -n "${MENU:-}" ]; then
    # Opens a window from the app menu. That window is smaller than the main one, so close the main one.
    osascript -e 'tell application "System Events" to tell (first process whose unix id is '"$pid"')
      click (first menu item of menu 1 of menu bar item 2 of menu bar 1 whose name starts with "'"$MENU"'")
      delay 1
      click (first button of (first window whose name is not "'"$MENU"'") whose subrole is "AXCloseButton")
      delay 1
    end tell' || true
  fi
  if [ -n "${LAYOUT:-}" ]; then
    ./build/check-layout "$pid" 2>&1 | tee "$OUT/$name.txt" || LAYOUT_FAILED=1
  fi
  # The runner's display is smaller than the window: capture the window itself, not the screen.
  screencapture -x -o -l "$(./build/window-id "$pid")" "$OUT/$name.png" || screencapture -x "$OUT/$name.png"
  if ! kill -0 "$pid" 2>/dev/null; then
    # The app died: say why, here in the log.
    echo "::warning::BoardApp quit during $name"
    grep -v "Graph state revived\|Simulation st\|^deinit" "build/$name.log" | tail -30
    sleep 5
    local report
    report=$(ls -t ~/Library/Logs/DiagnosticReports/BoardApp* 2>/dev/null | head -1)
    [ -n "$report" ] && python3 - "$report" <<'PY'
import json, sys
crash = json.loads(open(sys.argv[1]).read().split("\n", 1)[1])
print(crash.get("exception"), crash.get("termination"), crash.get("asi"))
images = crash["usedImages"]
for frame in crash["threads"][crash["faultingThread"]]["frames"][:45]:
    print(images[frame["imageIndex"]].get("name"), frame.get("symbol"), frame.get("sourceFile", ""), frame.get("sourceLine", ""))
PY
  fi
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
# Both boards must be on screen: the newest runners have a small display.
DRAG="돈 관리>건강" shoot mac-14-sidebar-order dark -demoDestination inbox
# Intel runners have no Metal device, and opening a board crashes there.
[ "$(uname -m)" != arm64 ] || CLICK=1 shoot mac-15-sidebar-click light -demoDestination inbox
shoot mac-16-graph-dark dark -demoDestination graph
MENU="클로드 연결" shoot mac-21-connector-light light -demoDestination inbox -connectorTestCode a1b2c3d4e5f6
MENU="클로드 연결" shoot mac-22-connector-dark dark -demoDestination inbox -connectorTestCode a1b2c3d4e5f6
# Intel runners have no Metal device, and opening a board crashes there.
if [ "$(uname -m)" = arm64 ]; then
  LAYOUT=1 shoot mac-17-longdoc-card dark -demoBoard "긴 문서" -demoLongDoc 380
  LAYOUT=1 shoot mac-18-longdoc-selected dark -demoBoard "긴 문서" -demoLongDoc 380 -demoSelect "답을 정하는"
  LAYOUT=1 shoot mac-19-longdoc-tall-card light -demoBoard "긴 문서" -demoLongDoc 1500
  shoot mac-20-longdoc-open dark -demoBoard "긴 문서" -demoLongDoc 380 -demoOpenDoc YES
  WRITE=1 shoot mac-23-write-light light -demoBoard "건강" -demoWrite YES
  WRITE=1 shoot mac-24-write-dark dark -demoBoard "건강" -demoWrite YES
fi
ls -la "$OUT"
[ -z "${CLICKS_FAILED:-}" ] || { echo "::error::A sidebar click did not open its board"; exit 1; }
[ -z "${LAYOUT_FAILED:-}" ] || { echo "::error::A long document stretched the window"; exit 1; }
[ -z "${WRITE_FAILED:-}" ] || { echo "::error::Typing into a document failed"; exit 1; }
