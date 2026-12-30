#!/bin/bash
# Packs the Claude extension (connector/) into build/board.mcpb. Usage: scripts/pack-connector.sh
set -euo pipefail
cd "$(dirname "$0")/.."
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
mkdir -p build
cp -R connector/manifest.json connector/server "$STAGE/"
cp App/Resources/Assets.xcassets/AppIcon.appiconset/icon-mac-512.png "$STAGE/icon.png"
npx -y @anthropic-ai/mcpb@2.1.2 pack "$STAGE" build/board.mcpb
