#!/bin/bash
# Shared by scripts/e2e.sh and scripts/load.sh. Sourced, not run.
#
# Runs a release build of Stash against a throwaway support folder with STASH_E2E=1,
# so the user's real history is never read or written. The installed
# /Applications/Stash.app is quit first (it would record every test copy) and
# relaunched at the end; the user's clipboard is saved and restored.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
REAL_APP="/Applications/Stash.app"
REAL_SETTINGS="$HOME/Library/Application Support/Stash/settings.json"
WORK="$(mktemp -d -t stash-e2e)"
HELPER="$WORK/e2e-helper"
APP="$WORK/Stash.app"
APP_PID=""
REAL_WAS_RUNNING=0
CLIPBOARD_SAVED=0
NONCE=0

log() { echo "==> $*" >&2; }

real_stash_pids() { pgrep -f "^$REAL_APP/Contents/MacOS/Stash" || true; }

stop_app() {
  [[ -n "$APP_PID" ]] || return 0
  kill "$APP_PID" 2>/dev/null || true
  for _ in $(seq 50); do kill -0 "$APP_PID" 2>/dev/null || break; sleep 0.1; done
  kill -9 "$APP_PID" 2>/dev/null || true
  APP_PID=""
}

# Order matters: the test app goes first, so relaunching the real one (same bundle
# id) cannot just re-activate the test instance.
cleanup() {
  local status=$?
  stop_app
  if [[ "$CLIPBOARD_SAVED" == 1 ]]; then "$HELPER" restore "$WORK/clipboard.plist" || true; fi
  if [[ "$REAL_WAS_RUNNING" == 1 ]]; then open -g "$REAL_APP" || true; fi
  rm -rf "$WORK"
  exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT TERM

setup() {
  log "Building"
  xcrun swiftc -O -o "$HELPER" "$ROOT/scripts/e2e-helper.swift"
  (cd "$ROOT" && swift build -c release --product Stash >"$WORK/build.log" 2>&1) ||
    { grep -E "error:" "$WORK/build.log" | head -20 >&2; exit 1; }
  local bin
  bin="$(cd "$ROOT" && swift build -c release --show-bin-path)"
  # A minimal bundle, ad-hoc signed: Info.plist is what makes it a menu-bar app.
  mkdir -p "$APP/Contents/MacOS"
  cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
  cp "$bin/Stash" "$APP/Contents/MacOS/Stash"
  codesign --force --sign - "$APP" 2>/dev/null

  "$HELPER" save "$WORK/clipboard.plist"
  CLIPBOARD_SAVED=1

  if [[ -n "$(real_stash_pids)" ]]; then
    # Quitting runs applicationWillTerminate, which wipes history when the user
    # turned on "clear history on quit". Never cause that.
    if [[ "$(plutil -extract clearHistoryOnQuit raw -o - "$REAL_SETTINGS" 2>/dev/null || true)" == "true" ]]; then
      echo "Your Stash is set to clear history on quit; refusing to quit it. Quit it yourself and rerun." >&2
      exit 1
    fi
    log "Quitting $REAL_APP for the duration of the run"
    REAL_WAS_RUNNING=1
    osascript -e "quit app \"$REAL_APP\"" >/dev/null
    for _ in $(seq 100); do [[ -z "$(real_stash_pids)" ]] && break; sleep 0.1; done
    [[ -z "$(real_stash_pids)" ]] || { echo "Stash did not quit" >&2; exit 1; }
  fi
}

# launch_app SUPPORT_DIR: started by executable path, never through LaunchServices,
# so the installed copy with the same bundle id is never the one that opens.
launch_app() {
  SUPPORT="$1"
  STATE="$SUPPORT/e2e-state.json"
  rm -f "$STATE"
  STASH_E2E=1 STASH_SUPPORT_DIR="$SUPPORT" "$APP/Contents/MacOS/Stash" >>"$WORK/app.log" 2>&1 &
  APP_PID=$!
  for _ in $(seq 300); do
    [[ "$(state nonce)" == launch ]] && return 0
    kill -0 "$APP_PID" 2>/dev/null || break
    sleep 0.1
  done
  echo "Stash did not start; log:" >&2; cat "$WORK/app.log" >&2; return 1
}

state() { plutil -extract "$1" raw -o - "$STATE" 2>/dev/null || true; }

# cmd COMMAND [ARG]: run an e2e command and wait for the snapshot that answers it.
cmd() {
  NONCE=$((NONCE + 1))
  "$HELPER" post "$NONCE $*"
  for _ in $(seq 100); do
    [[ "$(state nonce)" == "$NONCE" ]] && return 0
    sleep 0.05
  done
  echo "no answer to: $*" >&2; return 1
}

# items: the current snapshot as "kind<TAB>pinned<TAB>selected<TAB>text" lines.
items() { "$HELPER" items "$STATE"; }

# wait_for_text TEXT: poll until a row with exactly this text is in history.
wait_for_text() {
  for _ in $(seq 50); do
    cmd dump
    items | cut -f4 | grep -qxF -- "$1" && return 0
    sleep 0.1
  done
  return 1
}

# sample_app OUT: one "rss_kb cpu%" line per call.
sample_app() { ps -o rss=,%cpu= -p "$APP_PID" >>"$1" 2>/dev/null || true; }
