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

# Signing.
#
# This matters more than it looks: macOS keys the Accessibility grant to the code
# signature. An ad-hoc signature is identified by its cdhash, which changes on every
# rebuild, so an ad-hoc build silently loses Accessibility — and therefore the ability
# to paste — every single time it is rebuilt. A certificate-backed signature is
# identified by the team, which is stable, so the grant survives.
#
# Preference: Developer ID (distributable and notarisable) > Apple Development (local
# builds keep their permissions) > ad-hoc (works, but re-grant after every build).
# `|| true` is load-bearing: under `set -euo pipefail` a grep that matches nothing
# fails the pipeline, which fails the assignment, which exits the script — silently,
# before it ever signs anything.
find_identity() {
  security find-identity -v -p codesigning 2>/dev/null \
    | grep "$1" | head -1 | sed -E 's/.*"(.*)"/\1/' || true
}

IDENTITY="$(find_identity "Developer ID Application")"
KIND="Developer ID"
if [[ -z "$IDENTITY" ]]; then
  IDENTITY="$(find_identity "Apple Development")"
  KIND="Apple Development"
fi

if [[ -n "$IDENTITY" ]]; then
  echo "==> Signing with $KIND: $IDENTITY"
  # Hardened runtime on every certificate build, not just Developer ID: without it
  # another process can inject a library (DYLD_INSERT_LIBRARIES) into Stash and
  # inherit its Accessibility grant. Stash needs no runtime exceptions.
  if [[ "$KIND" == "Developer ID" ]]; then
    codesign --force --options runtime --timestamp --sign "$IDENTITY" "$APP"
  else
    codesign --force --options runtime --sign "$IDENTITY" "$APP"
  fi
else
  echo "==> No signing identity found; signing ad-hoc"
  echo "    Accessibility will need re-granting after every rebuild."
  codesign --force --sign - "$APP"
fi

echo "$APP"
