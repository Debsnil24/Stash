#!/bin/bash
# Builds a release Stash.app, packages it as a DMG, notarises and staples it.
#
#   scripts/release.sh 1.0.0
#
# Needs a "Developer ID Application" identity in the keychain and a notarytool keychain
# profile (default name: aeza-notary; override with NOTARY_PROFILE):
#   xcrun notarytool store-credentials aeza-notary --key AuthKey_<ID>.p8 \
#     --key-id <ID> --issuer <ISSUER_ID>
# Without both it stops before building: an unnotarised DMG is not shipped.
set -euo pipefail

NOTARY_PROFILE="${NOTARY_PROFILE:-aeza-notary}"

VERSION="${1:-}"
if [[ -z "$VERSION" ]]; then
  echo "usage: scripts/release.sh <version>   e.g. scripts/release.sh 1.0.0" >&2
  exit 1
fi
if [[ ! "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "version must be MAJOR.MINOR.PATCH, got '$VERSION'" >&2
  exit 1
fi

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

# Check signing and notarisation up front, so a missing credential fails in a second
# rather than after the tests and the build.
if ! security find-identity -v -p codesigning 2>/dev/null | grep -q "Developer ID Application"; then
  echo "No 'Developer ID Application' identity in the keychain." >&2
  exit 1
fi
if ! xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null 2>&1; then
  echo "notarytool profile '$NOTARY_PROFILE' is missing or invalid." >&2
  exit 1
fi

DIST="$ROOT/dist"
DMG="$DIST/Stash-$VERSION.dmg"
NOTES="$DIST/release-notes-$VERSION.md"

# The changelog is the single source of truth for what a release contains. Extracting
# the section here means the notes cannot drift from the file people read in the repo,
# and a version with no section stops the release rather than shipping empty notes.
extract_changelog() {
  awk -v version="$1" '
    $0 ~ "^## \\[" version "\\]" { found = 1; next }
    found && /^## \[/ { exit }
    found { print }
  ' CHANGELOG.md
}

if ! grep -q "^## \[$VERSION\]" CHANGELOG.md; then
  echo "CHANGELOG.md has no '## [$VERSION]' section. Add one before releasing." >&2
  exit 1
fi

# Stamp the version into the bundle's Info.plist. The source plist stays the record
# of what the last release was, so the tag and the About pane cannot disagree.
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" Resources/Info.plist
BUILD="$(( $(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" Resources/Info.plist) + 1 ))"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD" Resources/Info.plist
echo "==> Version $VERSION (build $BUILD)"

echo "==> Testing"
swift test

APP="$("$ROOT/scripts/make-app.sh" release | tail -1)"
echo "==> Built $APP"

# Stage a folder with the app and an Applications symlink, so the DMG opens as the
# familiar drag-to-install window.
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
cp -R "$APP" "$STAGE/Stash.app"
ln -s /Applications "$STAGE/Applications"

mkdir -p "$DIST"
rm -f "$DMG"
hdiutil create \
  -volname "Stash $VERSION" \
  -srcfolder "$STAGE" \
  -ov -format UDZO \
  "$DMG" >/dev/null
echo "==> Packaged $DMG"

# Sign the DMG too. The app inside is already signed, but an unsigned DMG has no
# signature for Gatekeeper to assess, so `spctl` rejects the download itself.
codesign --force --timestamp --sign "Developer ID Application" "$DMG"

echo "==> Notarising"
# --wait returns 0 even when Apple rejects the upload, so check the status explicitly.
SUBMIT_OUT="$(xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait)"
echo "$SUBMIT_OUT"
if ! grep -q "status: Accepted" <<<"$SUBMIT_OUT"; then
  echo "Notarisation was not accepted. Inspect with: xcrun notarytool log <id> --keychain-profile $NOTARY_PROFILE" >&2
  exit 1
fi
xcrun stapler staple "$DMG"
spctl --assess --type open --context context:primary-signature -v "$DMG"
echo "==> Notarised, stapled and accepted by Gatekeeper"

# Assemble the release notes: the install instructions people need first, then this
# version's changelog section verbatim.
{
  cat <<'PREAMBLE'
## Install

Open the DMG and drag Stash to Applications. Stash is signed and notarised by Apple, so
it opens like any other app.

PREAMBLE
  extract_changelog "$VERSION"
  cat <<'FOOTER'

## Requirements

macOS 26+, Apple Silicon.

---

Made with ♥ by [Debsnil Samudra](https://github.com/Debsnil24)
FOOTER
} > "$NOTES"

shasum -a 256 "$DMG"
echo
echo "Release notes written to $NOTES"
echo
echo "Next:"
echo "  git add -A && git commit -m \"Release $VERSION\""
echo "  git tag -a v$VERSION -m \"Stash $VERSION\" && git push --follow-tags"
echo "  gh release create v$VERSION \"$DMG\" --title \"Stash $VERSION\" --notes-file \"$NOTES\""
echo "  Then bump the Homebrew cask (Debsnil24/homebrew-tap, Casks/stash-clipboard.rb):"
echo "    version \"$VERSION\""
echo "    sha256 \"$(shasum -a 256 "$DMG" | cut -d' ' -f1)\""
