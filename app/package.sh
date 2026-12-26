#!/usr/bin/env bash
# Builds the desktop app: app/package.sh <darwin|win32> <arm64|x64> <output folder>
set -euo pipefail
cd "$(dirname "$0")/.."
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
mkdir "$STAGE/app"
cp app/main.js app/link.js app/minecut.lua "$STAGE/app/"
cp app/package.json "$STAGE/"
cp -R panel "$STAGE/panel"
rm -rf "$STAGE/panel/icons" "$STAGE/panel/main.js" "$STAGE/panel/manifest.xml" "$STAGE/panel/package.json"
icon=assets/minecut.icns
if [[ "$1" == win32 ]]; then icon=assets/minecut.ico; fi
npx --yes @electron/packager@20.3.1 "$STAGE" minecut --platform="$1" --arch="$2" --electron-version=45.8.2 \
  --icon="$icon" --app-bundle-id=dev.micr.minecut --out="$3" --overwrite --no-prune --no-asar
