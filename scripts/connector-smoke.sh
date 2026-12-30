#!/bin/bash
# Runs a built Mac app with demo data inside the App Sandbox and drives it through the Claude extension.
# Usage: scripts/connector-smoke.sh path/to/BoardApp.app
set -euo pipefail
cd "$(dirname "$0")/.."
WORK=$(mktemp -d)
cp -R "$1" "$WORK/BoardApp.app"
# CI builds are unsigned, which also leaves out the sandbox. Without iCloud, which needs a real profile.
cat > "$WORK/sandbox.entitlements" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
PLIST
for key in com.apple.security.app-sandbox com.apple.security.network.client com.apple.security.network.server; do
  [ "$(/usr/libexec/PlistBuddy -c "Print :$key" App/BoardApp-macOS.entitlements)" = true ]
  echo "<key>$key</key><true/>" >> "$WORK/sandbox.entitlements"
done
echo '</dict></plist>' >> "$WORK/sandbox.entitlements"
codesign --force --deep --sign - --entitlements "$WORK/sandbox.entitlements" "$WORK/BoardApp.app"
"$WORK/BoardApp.app/Contents/MacOS/BoardApp" -demo YES -demoDestination tasks -connectorTestCode smoke-test \
  -ApplePersistenceIgnoreState YES > "$WORK/app.log" 2>&1 &
APP=$!
trap 'kill $APP 2>/dev/null || true' EXIT
node connector/test/smoke.mjs smoke-test || { tail -30 "$WORK/app.log"; exit 1; }
