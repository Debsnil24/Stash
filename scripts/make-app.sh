#!/bin/bash
# Assembles Stash.app from the swift build output. SPM produces a bare executable;
# a global hotkey, a menu-bar-only app, Accessibility permission and the open-at-login
# registration all need a real bundle.
#
#   scripts/make-app.sh [debug|release]
set -euo pipefail

CONFIG="${1:-debug}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

# Regenerate the icon if it is missing or the generator is newer than it.
if [[ ! -f Resources/Stash.icns || scripts/make-icon.swift -nt Resources/Stash.icns ]]; then
  echo "==> Rendering the icon"
  swift scripts/make-icon.swift
fi

swift build -c "$CONFIG" --product Stash
BIN_PATH="$(swift build -c "$CONFIG" --show-bin-path)"
APP="$BIN_PATH/Stash.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/Resources/Stash.icns" "$APP/Contents/Resources/Stash.icns"
cp "$BIN_PATH/Stash" "$APP/Contents/MacOS/Stash"

# Signing. A Developer ID identity is used when one exists, which is what makes a
# build notarisable; otherwise an ad-hoc signature. macOS keys the Accessibility
# grant off the signature plus the bundle id, so a stable identity keeps the grant
# across rebuilds either way.
IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null \
  | grep "Developer ID Application" \
  | head -1 \
  | sed -E 's/.*"(.*)"/\1/' || true)"

if [[ -n "$IDENTITY" ]]; then
  echo "==> Signing with: $IDENTITY"
  codesign --force --options runtime --timestamp --sign "$IDENTITY" "$APP"
else
  echo "==> No Developer ID found; signing ad-hoc (Gatekeeper will warn on other Macs)"
  codesign --force --sign - "$APP"
fi

echo "$APP"
