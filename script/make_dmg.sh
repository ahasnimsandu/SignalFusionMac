#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="SignalFusion"
DIST="$ROOT/dist"
DMG="$DIST/SignalFusion.dmg"
DOWNLOAD_DMG="$HOME/Downloads/SignalFusion.dmg"
STAGE="$DIST/dmg-stage"

"$ROOT/script/build_and_run.sh" --build-only >/dev/null
pkill -x "$APP_NAME" >/dev/null 2>&1 || true

rm -rf "$STAGE" "$DMG"
mkdir -p "$STAGE"
cp -R "$DIST/$APP_NAME.app" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "Signal Fusion" -srcfolder "$STAGE" -ov -format UDZO "$DMG"
hdiutil verify "$DMG"
cp "$DMG" "$DOWNLOAD_DMG"
echo "$DMG"
echo "$DOWNLOAD_DMG"
