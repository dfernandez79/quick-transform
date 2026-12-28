#!/bin/zsh
# Builds, signs and notarizes the app from a pushed tag, and creates a draft
# release on GitHub with it. Review the draft there, then publish it.
#
#   scripts/release.sh <tag>             for example v1.0.0, or v1.1.0-beta.1
#   scripts/release.sh <tag> --dry-run   test, build and zip only. Works with a tag that
#                                        isn't pushed, and signs with any certificate.
#
# It builds the tag's own files, not the working copy. The app's version comes
# from the tag. A tag with a suffix makes a prerelease.
#
# The tag must be signed, and its commit must be on GitHub's main. The app keeps the
# commit in its Info.plist, as QTSourceCommit. Immutable releases must be on: once the
# draft is published, the tag and the zip can't change (docs/adr/0005-release-from-the-mac.md).
# A dry run only warns about these.
#
# One-time setup, with a paid Apple Developer account:
#   1. Create a "Developer ID Application" certificate (Xcode → Settings → Accounts).
#   2. Save the credentials for Apple's notary service, with an app-specific password:
#      xcrun notarytool store-credentials quick-transform --apple-id <email> --team-id <team>
#   3. Set up a key for signed tags (git config user.signingkey).
#   4. On GitHub: Settings → General → Releases → Enable release immutability.
#
# Environment:
#   SIGN_IDENTITY    the certificate, by SHA-1 (default: the only valid Developer ID one)
#   NOTARY_PROFILE   the name used in step 2 (default: quick-transform)
set -euo pipefail

ROOT="${0:A:h:h}"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
NOTARY_PROFILE="${NOTARY_PROFILE:-quick-transform}"
fail() { echo "FAILED: $1" >&2; exit 1; }
# For what a dry run can go without.
unmet() { (( DRY_RUN )) || fail "$1"; echo "WARNING, a release would stop here: $1" >&2; }

TAG=""; DRY_RUN=0
for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY_RUN=1 ;;
    -*) fail "unknown option: $arg" ;;
    *) [[ -z "$TAG" ]] || fail "only one tag, please."; TAG="$arg" ;;
  esac
done
[[ -n "$TAG" ]] || { echo "usage: scripts/release.sh <tag> [--dry-run]" >&2; exit 2; }
[[ "$TAG" =~ '^v([0-9]+\.[0-9]+\.[0-9]+)(-[0-9A-Za-z.-]+)?$' ]] || fail "the tag must look like v1.2.3 or v1.2.3-beta.1."
VERSION="${match[1]}"
PRERELEASE=(); [[ -z "${match[2]:-}" ]] || PRERELEASE=(--prerelease)

# Everything that can fail early, before the slow parts.
cd "$ROOT"
COMMIT="$(git rev-parse --verify --quiet "refs/tags/$TAG^{commit}")" || fail "there is no tag $TAG here."
git verify-tag "$TAG" >/dev/null 2>&1 || unmet "$TAG isn't signed, or its signature can't be checked. Make it with: git tag -s $TAG"
# What GitHub has now, not the last fetch.
if git fetch --quiet origin main; then
  git merge-base --is-ancestor "$COMMIT" FETCH_HEAD || unmet "the commit of $TAG isn't on GitHub's main."
else
  unmet "can't get main from GitHub."
fi
if (( ! DRY_RUN )); then
  # An annotated tag has a second line, ending in ^{}, with its commit.
  REMOTE="$(git ls-remote origin "refs/tags/$TAG" "refs/tags/$TAG^{}" | tail -1 | cut -f1)"
  [[ -n "$REMOTE" ]] || fail "$TAG isn't on GitHub. Push it: git push origin $TAG"
  [[ "$REMOTE" == "$COMMIT" ]] || fail "$TAG on GitHub is a different commit from the one here."
  gh auth status >/dev/null 2>&1 || fail "sign in to GitHub first: gh auth login"
  [[ "$(gh api 'repos/{owner}/{repo}/immutable-releases' --jq .enabled 2>/dev/null)" == true ]] \
    || fail "immutable releases are off, or GitHub didn't say. See the setup in this script."
  if gh release view "$TAG" >/dev/null 2>&1; then fail "GitHub already has a release for $TAG."; fi

  IDS=(${(f)"$(security find-identity -v -p codesigning | awk '/"Developer ID Application:/ {print $2}')"})
  if [[ -z "${SIGN_IDENTITY:-}" ]]; then
    (( ${#IDS} )) || fail "no Developer ID Application certificate. Without one, macOS blocks the app on other Macs. See the setup in this script."
    (( ${#IDS} == 1 )) || fail "there are several Developer ID certificates. Set SIGN_IDENTITY to the SHA-1 of one."
    SIGN_IDENTITY="${IDS[1]}"
  fi
  (( ${IDS[(Ie)$SIGN_IDENTITY]} )) || fail "SIGN_IDENTITY isn't the SHA-1 of a valid Developer ID Application certificate."
  export SIGN_IDENTITY
  xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null 2>&1 \
    || fail "can't reach the notary service with the profile \"$NOTARY_PROFILE\". See the setup in this script."
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
git archive "$COMMIT" | tar -x -C "$WORK"
[[ -f "$WORK/LICENSE" ]] || fail "$TAG has no LICENSE. It is older than this script; make a new tag."

echo "Testing $TAG…"
(cd "$WORK" && swift test >"$WORK/test.log" 2>&1) || { tail -40 "$WORK/test.log" >&2; fail "the tests failed."; }

echo "Building $TAG…"
export APP_VERSION="$VERSION" APP_BUILD="$(git rev-list --count "$COMMIT")" APP_COMMIT="$COMMIT"
(( DRY_RUN )) || export SIGN_TIMESTAMP=1 # the notary service requires it
"$WORK/scripts/bundle.sh" release >"$WORK/build.log" 2>&1 || { tail -40 "$WORK/build.log" >&2; fail "the build failed."; }
APP="$WORK/build/Quick Transform.app"
BUILT="$(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist")"
[[ "$BUILT" == "$VERSION" ]] || fail "the app says it is version $BUILT, not $VERSION."
BUILT="$(plutil -extract QTSourceCommit raw "$APP/Contents/Info.plist" 2>/dev/null || true)"
[[ "$BUILT" == "$COMMIT" ]] || fail "the app doesn't say it comes from $COMMIT."

OUT="$ROOT/build/release"
ZIP="$OUT/Quick-Transform-${TAG#v}.zip"
mkdir -p "$OUT"
rm -f "$ZIP"

if (( DRY_RUN )); then
  ditto -c -k --keepParent "$APP" "$ZIP"
  echo "Dry run: built $ZIP. It is not notarized. Don't share it."
  exit 0
fi

echo "Notarizing (this can take a few minutes)…"
ditto -c -k --keepParent "$APP" "$WORK/notarize.zip"
xcrun notarytool submit "$WORK/notarize.zip" --keychain-profile "$NOTARY_PROFILE" --wait 2>&1 | tee "$WORK/notary.log"
# notarytool can exit 0 for an app that Apple rejected.
grep -qE '^ *status: Accepted' "$WORK/notary.log" \
  || fail "Apple didn't accept the app. See why: xcrun notarytool log <id> --keychain-profile $NOTARY_PROFILE"
xcrun stapler staple "$APP"
spctl --assess --type execute --verbose "$APP"
ditto -c -k --keepParent "$APP" "$ZIP" # again, now with the ticket stapled

gh release create "$TAG" "$ZIP" --verify-tag --draft --generate-notes --title "Quick Transform ${TAG#v}" "${PRERELEASE[@]}"
echo "Created a draft. Review it, then publish it on GitHub."
