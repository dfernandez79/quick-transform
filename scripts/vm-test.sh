#!/bin/zsh
# Runs the Phase 1 harness in a throwaway clone of the golden VM.
#
#   scripts/vm-test.sh [probe|run] [--window] [--keep] [--only <targets>]
#                      [--no-build] [--results <name>]
#
#   probe     one TextEdit replace, to check the setup (default: run)
#   --window  show the VM window, to watch the run
#   --keep    don't delete the clone afterwards
#   --only    comma-separated target names and groups, such as "TextEdit,chooser".
#             A name the harness doesn't know fails the run and lists the valid ones.
#   --no-build, --results: to split the matrix over two VMs at a time (the most
#             macOS allows): build once, then give each run its own folder.
# Results land in build/results/ (results.md, results.json, harness.log), or
# build/<name>/ with --results.
set -euo pipefail
source "${0:A:h}/vm-common.sh"

MODE=run; WINDOW=0; KEEP=0; BUILD=1; RESULTS=results; ONLY=()
while (( $# )); do
  case "$1" in
    probe|run) MODE="$1" ;;
    --window) WINDOW=1 ;;
    --keep) KEEP=1 ;;
    --no-build) BUILD=0 ;;
    --results) RESULTS="$2"; shift ;;
    --only) ONLY=(--only "$2"); shift ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
  shift
done

vm_exists "$GOLDEN_VM" || { echo "No $GOLDEN_VM VM. Run scripts/vm-prepare.sh first." >&2; exit 1; }
RUN_VM="qt-run-$$"
cleanup() {
  tart stop "$RUN_VM" >/dev/null 2>&1 || true
  (( KEEP )) || tart delete "$RUN_VM" >/dev/null 2>&1 || true
}
trap cleanup EXIT

[[ "$RESULTS" =~ ^results[A-Za-z0-9_-]*$ ]] || { echo "--results must start with \"results\"." >&2; exit 2; }
if (( BUILD )); then build_apps; fi
rm -rf "$ROOT/build/$RESULTS"
tart clone "$GOLDEN_VM" "$RUN_VM"
# Tart shares the clipboard by default: the user's copies would leak into the
# tests, and the tests' copies into the user's clipboard.
if (( WINDOW )); then vm_start "$RUN_VM" --no-clipboard; else vm_start "$RUN_VM" --no-clipboard --no-graphics; fi
vm_install_apps "$RUN_VM"

# A copy relaunched at login would ignore --args, so start a fresh one.
tart exec "$RUN_VM" /bin/zsh -c 'pkill -x QuickTransform; sleep 1; open ~/Applications/"Quick Transform.app" --args --fake-provider=300'
sleep 3

tart exec "$RUN_VM" /bin/zsh -c "open -W ~/Applications/QTHarness.app --args $MODE --out '$SHARE/$RESULTS' ${ONLY[*]:+--only '${ONLY[2]}'}" || true

# `open -W` doesn't pass the harness's exit code through, so judge by its log.
LOG="$ROOT/build/$RESULTS/harness.log"
echo
if [[ ! -f "$LOG" ]]; then
  echo "FAILED: the harness wrote no log." >&2
  exit 1
fi
cat "$LOG"
[[ -f "$ROOT/build/$RESULTS/results.md" ]] && echo "\nResults: build/$RESULTS/results.md"
if [[ "$MODE" == probe ]]; then
  grep -q '^PROBE PASS' "$LOG" || { echo "FAILED: probe did not pass." >&2; exit 1; }
else
  # At least one pass: a run that skipped everything tested nothing.
  grep -qE '^Done: [1-9][0-9]* passed, 0 failed, 0 setup failed' "$LOG" || { echo "FAILED: see the log above." >&2; exit 1; }
fi
