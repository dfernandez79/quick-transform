#!/bin/zsh
# Builds the test harness as a signed .app (build/QTHarness.app), so
# it can hold its own Accessibility grant inside the test VM.
set -euo pipefail

CONFIG="${1:-debug}"
ROOT="${0:A:h:h}"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
SIGN_IDENTITY="${SIGN_IDENTITY:-06BF11A38733045C05D41D6242D4D229DADC498F}"

cd "$ROOT"
swift build -c "$CONFIG" --product QTHarness
BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"

APP="$ROOT/build/QTHarness.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN_DIR/QTHarness" "$APP/Contents/MacOS/QTHarness"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>QTHarness</string>
  <key>CFBundleIdentifier</key><string>com.diegoux.quicktransform.harness</string>
  <key>CFBundleName</key><string>QTHarness</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>LSUIElement</key><true/>
</dict></plist>
PLIST
codesign --force --options runtime --timestamp=none --sign "$SIGN_IDENTITY" "$APP"
codesign --verify --strict "$APP"
echo "Built $APP"
