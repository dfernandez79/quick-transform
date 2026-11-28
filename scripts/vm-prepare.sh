#!/bin/zsh
# One-time setup of the golden test VM.
#
#   scripts/vm-prepare.sh          clone, boot with a window, install apps
#   scripts/vm-prepare.sh --done   after you granted access: stop the VM
#
# Between the two steps, in the VM window:
#   1. System Settings → Privacy & Security → Accessibility: turn on
#      "Quick Transform" and "QTHarness".
#   2. Open Chrome, VS Code, Safari, Notes, Preview and Terminal once and
#      dismiss any first-run dialogs.
set -euo pipefail
source "${0:A:h}/vm-common.sh"

if [[ "${1:-}" == "--done" ]]; then
  tart stop "$GOLDEN_VM"
  echo "Stopped $GOLDEN_VM. It is now the golden image for scripts/vm-test.sh."
  exit 0
fi

vm_exists "$BASE_VM" || tart clone ghcr.io/cirruslabs/macos-golden-gate-base:latest "$BASE_VM"
vm_exists "$GOLDEN_VM" || tart clone "$BASE_VM" "$GOLDEN_VM"

build_apps
vm_start "$GOLDEN_VM"
vm_install_apps "$GOLDEN_VM"

echo "Installing Chrome and VS Code in the guest (this takes a while)…"
tart exec "$GOLDEN_VM" /bin/zsh -lc 'brew install --cask google-chrome visual-studio-code &&
  xattr -dr com.apple.quarantine "/Applications/Google Chrome.app" "/Applications/Visual Studio Code.app"' || \
  echo "brew install failed; install them by hand in the VM window."

# Launch both apps once so they appear in the Accessibility list.
tart exec "$GOLDEN_VM" /bin/zsh -c 'open ~/Applications/"Quick Transform.app"' || true
tart exec "$GOLDEN_VM" /bin/zsh -c "open ~/Applications/QTHarness.app --args probe --out '$SHARE/prepare'" || true

cat <<MSG

The VM window is open. In it:
  1. System Settings → Privacy & Security → Accessibility:
     turn on "Quick Transform" and "QTHarness".
  2. Open Chrome, VS Code, Safari, Notes, Preview and Terminal once,
     and dismiss any first-run dialogs.
Then run:  scripts/vm-prepare.sh --done
MSG
