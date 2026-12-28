# Shared helpers for the Tart VM scripts. Source, don't run.
ROOT="${0:A:h:h}"
BASE_VM="${BASE_VM:-qt-base}"        # pulled from ghcr.io/cirruslabs/macos-golden-gate-base
GOLDEN_VM="${GOLDEN_VM:-qt-golden}"  # BASE_VM plus apps and Accessibility grants
SHARE="/Volumes/My Shared Files/qt" # build/ as seen from the guest

# Not a pipe into grep -q: it can stop reading early, which pipefail takes for a failure.
vm_exists() { [[ $'\n'"$(tart list --quiet 2>/dev/null)"$'\n' == *$'\n'"$1"$'\n'* ]]; }

# Starts a VM in the background with build/ shared, then waits for the guest agent.
vm_start() {
  local vm="$1"; shift
  mkdir -p "$ROOT/build"
  tart run "$vm" --dir="qt:$ROOT/build" "$@" > "$ROOT/build/tart-$vm.log" 2>&1 &
  echo "Waiting for $vm to boot…"
  for _ in {1..120}; do
    if tart exec "$vm" /usr/bin/true 2>/dev/null; then
      # The shared folder can appear a little after the agent does.
      for _ in {1..30}; do
        tart exec "$vm" /bin/test -d "$SHARE" 2>/dev/null && return 0
        sleep 2
      done
      echo "The shared folder $SHARE did not appear in the guest." >&2; return 1
    fi
    sleep 3
  done
  echo "$vm did not start (see build/tart-$vm.log)." >&2
  return 1
}

# Copies the freshly built apps from the share into the guest's ~/Applications.
vm_install_apps() {
  local vm="$1"
  tart exec "$vm" /bin/zsh -c "
    mkdir -p ~/Applications
    rm -rf ~/Applications/'Quick Transform.app' ~/Applications/QTHarness.app
    ditto '$SHARE/Quick Transform.app' ~/Applications/'Quick Transform.app'
    ditto '$SHARE/QTHarness.app' ~/Applications/QTHarness.app
    defaults write com.diegoux.quicktransform onboardingDone -bool true
  "
}

build_apps() {
  "$ROOT/scripts/bundle.sh" >/dev/null
  "$ROOT/scripts/bundle-harness.sh" >/dev/null
  echo "Built Quick Transform.app and QTHarness.app"
}
