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
#   APP_VERSION, APP_BUILD, APP_COMMIT, SIGN_TIMESTAMP=1    set by scripts/release.sh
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
[[ -z "${APP_VERSION:-}" ]] || plutil -replace CFBundleShortVersionString -string "$APP_VERSION" "$APP/Contents/Info.plist"
[[ -z "${APP_BUILD:-}" ]] || plutil -replace CFBundleVersion -string "$APP_BUILD" "$APP/Contents/Info.plist"
[[ -z "${APP_COMMIT:-}" ]] || plutil -insert QTSourceCommit -string "$APP_COMMIT" "$APP/Contents/Info.plist"
# Both licenses ask for a copy to go with the app.
cp "$ROOT/LICENSE" "$APP/Contents/Resources/LICENSE.txt"
cp "$ROOT/Sources/CQuickJS/LICENSE" "$APP/Contents/Resources/LICENSE-QuickJS-ng.txt"
cp "$ROOT/Resources/MenuBarIcon.pdf" "$APP/Contents/Resources/MenuBarIcon.pdf"
cp "$ROOT/Resources/AllowAccess.mp4" "$APP/Contents/Resources/AllowAccess.mp4"
# Writes Assets.car and AppIcon.icns. Info.plist already has the icon keys, but
# actool insists on writing its partial plist somewhere.
xcrun actool "$ROOT/Resources/AppIcon.icon" \
  --compile "$APP/Contents/Resources" --app-icon AppIcon \
  --platform macosx --minimum-deployment-target 26.0 \
  --output-partial-info-plist "$ROOT/build/AppIcon-partial.plist" \
  --errors --warnings --output-format human-readable-text >&2
# The welcome window's icon in dark mode: an app can't ask macOS for that version.
"$DEVELOPER_DIR/../Applications/Icon Composer.app/Contents/Executables/ictool" "$ROOT/Resources/AppIcon.icon" \
  --export-image --output-file "$APP/Contents/Resources/AppIconDark.png" \
  --platform macOS --rendition Dark --width 104 --height 104 --scale 2 >/dev/null

TIMESTAMP=--timestamp=none
[[ -z "${SIGN_TIMESTAMP:-}" ]] || TIMESTAMP=--timestamp
codesign --force --options runtime "$TIMESTAMP" \
  --entitlements "$ROOT/Resources/QuickTransform.entitlements" \
  --sign "$SIGN_IDENTITY" "$APP"
codesign --verify --strict "$APP"
echo "Built $APP"
