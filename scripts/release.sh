#!/bin/bash
# Builds a release Stash.app, packages it as a DMG, and (when a Developer ID identity
# and notarytool credentials exist) notarises and staples it.
#
#   scripts/release.sh 1.0.0
#
# Without a Developer ID the DMG still works — users allow it once in Privacy & Security › Open Anyway, or
# run the xattr command the README documents. Notarisation is skipped, not faked.
set -euo pipefail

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

# Notarisation, only when it can actually succeed. `notarytool` needs a stored
# keychain profile: xcrun notarytool store-credentials stash-notary --apple-id ... \
#   --team-id ... --password <app-specific-password>
IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null \
  | grep "Developer ID Application" | head -1 || true)"

if [[ -n "$IDENTITY" ]] && xcrun notarytool history --keychain-profile stash-notary >/dev/null 2>&1; then
  echo "==> Notarising"
  xcrun notarytool submit "$DMG" --keychain-profile stash-notary --wait
  xcrun stapler staple "$DMG"
  echo "==> Notarised and stapled"
else
  echo "==> Skipping notarisation (no Developer ID identity or no 'stash-notary' profile)"
  echo "    The DMG is not notarised. First launch on another Mac needs Privacy & Security › Open Anyway."
fi

# Assemble the release notes: the install instructions people need first, then this
# version's changelog section verbatim.
{
  cat <<'PREAMBLE'
## Install

Open the DMG and drag Stash to Applications.

Stash is signed but **not notarised** yet, so macOS blocks the first launch. To allow
it, once:

1. Open Stash. macOS says it can't verify the app — click **Done**.
2. Open **System Settings › Privacy & Security** and scroll down to the
   *"Stash" was blocked* message.
3. Click **Open Anyway**, enter your password, then click **Open**.

If macOS says the app is damaged, or you prefer the terminal:

```bash
xattr -dr com.apple.quarantine /Applications/Stash.app
```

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
