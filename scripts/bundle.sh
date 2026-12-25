#!/bin/zsh
# Builds Quick Transform and assembles a signed .app bundle.
#
#   scripts/bundle.sh [debug|release]      (default: debug)
#
# Environment:
#   DEVELOPER_DIR    full Xcode (default: /Applications/Xcode.app/Contents/Developer)
#   SIGN_IDENTITY    codesign identity, by SHA-1 (default: the stable Apple
#                    Development certificate, so the Accessibility grant
#                    survives rebuilds; design §8.2). Use "-" for ad-hoc.
set -euo pipefail

CONFIG="${1:-debug}"
ROOT="${0:A:h:h}"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
SIGN_IDENTITY="${SIGN_IDENTITY:-06BF11A38733045C05D41D6242D4D229DADC498F}"

cd "$ROOT"
swift build -c "$CONFIG" --product QuickTransform
BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"

APP="$ROOT/build/Quick Transform.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/QuickTransform" "$APP/Contents/MacOS/QuickTransform"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/Resources/MenuBarIcon.pdf" "$APP/Contents/Resources/MenuBarIcon.pdf"

codesign --force --options runtime --timestamp=none \
  --entitlements "$ROOT/Resources/QuickTransform.entitlements" \
  --sign "$SIGN_IDENTITY" "$APP"
codesign --verify --strict "$APP"
echo "Built $APP"
