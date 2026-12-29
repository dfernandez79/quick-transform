#!/bin/zsh
# Points the Homebrew cask at a published release. Merge the result to main with a
# pull request: Homebrew reads the cask from there.
#
#   scripts/update-cask.sh <tag>         for example v1.0.0
#
# It uses the zip that GitHub serves, and checks it against the release's attestation.
set -euo pipefail

ROOT="${0:A:h:h}"
CASK="$ROOT/Casks/quick-transform.rb"
fail() { echo "FAILED: $1" >&2; exit 1; }

(( $# == 1 )) || { echo "usage: scripts/update-cask.sh <tag>" >&2; exit 2; }
TAG="$1"
[[ "$TAG" =~ '^v[0-9]+\.[0-9]+\.[0-9]+$' ]] || fail "the tag must look like v1.2.3. Homebrew doesn't get prereleases."

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
cd "$ROOT"
ZIP="$WORK/Quick-Transform-${TAG#v}.zip"
gh release download "$TAG" --pattern "${ZIP:t}" --dir "$WORK" || fail "can't download ${ZIP:t} from the release $TAG."
gh release verify-asset "$TAG" "$ZIP" >/dev/null || fail "GitHub doesn't confirm the zip. Is $TAG published, and immutable?"

SHA="$(shasum -a 256 "$ZIP" | cut -d' ' -f1)"
sed -i '' -E "s/^  version \".*\"/  version \"${TAG#v}\"/; s/^  sha256 \".*\"/  sha256 \"$SHA\"/" "$CASK"
grep -qF "  version \"${TAG#v}\"" "$CASK" && grep -qF "  sha256 \"$SHA\"" "$CASK" || fail "couldn't change $CASK."
echo "The cask now installs ${TAG#v}. Merge it to main with a pull request."
