#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="SignalFusion"
BUNDLE_ID="com.ahas.signal-fusion"
DIST="$ROOT/dist"
APP="$DIST/$APP_NAME.app"
BIN="$ROOT/.build/release/$APP_NAME"

cd "$ROOT"
pkill -x "$APP_NAME" >/dev/null 2>&1 || true
swift build -c release

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/$APP_NAME"
cp "$ROOT/Resources/SignalFusion.icns" "$APP/Contents/Resources/SignalFusion.icns"
chmod +x "$APP/Contents/MacOS/$APP_NAME"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key>
  <string>$APP_NAME</string>
  <key>CFBundleIdentifier</key>
  <string>$BUNDLE_ID</string>
  <key>CFBundleName</key>
  <string>$APP_NAME</string>
  <key>CFBundleDisplayName</key>
  <string>Signal Fusion</string>
  <key>CFBundleIconFile</key>
  <string>SignalFusion</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>1.0</string>
  <key>CFBundleVersion</key>
  <string>1</string>
  <key>LSMinimumSystemVersion</key>
  <string>13.0</string>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>NSBluetoothAlwaysUsageDescription</key>
  <string>Signal Fusion scans nearby Bluetooth transmitters to estimate proximity.</string>
  <key>NSBluetoothPeripheralUsageDescription</key>
  <string>Signal Fusion scans nearby Bluetooth transmitters to estimate proximity.</string>
  <key>NSLocalNetworkUsageDescription</key>
  <string>Signal Fusion scans local radio signals to estimate proximity.</string>
  <key>NSPrincipalClass</key>
  <string>NSApplication</string>
</dict>
</plist>
PLIST

if command -v codesign >/dev/null 2>&1; then
  codesign --force --deep --sign - "$APP" >/dev/null
fi

if [[ "${1:-}" == "--build-only" ]]; then
  echo "$APP"
  exit 0
fi

if [[ "${1:-}" == "--verify" ]]; then
  /usr/bin/open -n "$APP"
  sleep 2
  pgrep -x "$APP_NAME" >/dev/null
  echo "Verified $APP_NAME is running."
else
  /usr/bin/open -n "$APP"
fi
