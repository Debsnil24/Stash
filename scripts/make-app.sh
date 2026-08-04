#!/bin/bash
# Assembles Stash.app from the swift build output. SPM produces a bare executable;
# a global hotkey, a menu-bar-only app and Accessibility permission all need a bundle.
set -euo pipefail

CONFIG="${1:-debug}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

swift build -c "$CONFIG" --product Stash
BIN_PATH="$(swift build -c "$CONFIG" --show-bin-path)"
APP="$BIN_PATH/Stash.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$BIN_PATH/Stash" "$APP/Contents/MacOS/Stash"

# Ad-hoc signature. macOS keys the Accessibility grant off the signature plus the
# bundle id, so a stable ad-hoc identity keeps the grant across rebuilds.
codesign --force --sign - "$APP"

echo "$APP"
