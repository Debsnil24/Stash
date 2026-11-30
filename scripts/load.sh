#!/bin/bash
# Load test of a release build against throwaway histories. Prints a summary table.
#
#   scripts/load.sh [COPIES] [INTERVAL_MS] [SEEDED]     defaults: 2000 50 20000
#
# 1. Burst: COPIES distinct clipboard writes, one every INTERVAL_MS (faster than the
#    app's 0.2 s poll, so some are expected to be missed), then panel and search
#    timings at that history size.
# 2. Large history: SEEDED pinned items written straight into the store, then
#    launch, panel and search timings.
# Like e2e.sh, it quits and relaunches the installed Stash and restores the clipboard.
source "$(dirname "$0")/e2e-common.sh"

COPIES="${1:-2000}"
INTERVAL="${2:-50}"
SEEDED="${3:-20000}"
RUN="$RANDOM"

now_ms() { perl -MTime::HiRes=time -e 'printf "%d\n", time * 1000'; }
peak() { sort -n -k"$1" "$2" | tail -1 | awk -v k="$1" '{ print $k }'; }
mb() { echo "$(( $1 / 1024 )) MB"; }

# Samples RSS and CPU every 0.25 s until the flag file is removed.
# A bare `wait` would also wait for the app, which is a background job too.
start_sampler() {
  : >"$1"; touch "$WORK/sampling"
  (while [[ -f "$WORK/sampling" ]]; do sample_app "$1"; sleep 0.25; done) &
  SAMPLER=$!
}
stop_sampler() { rm -f "$WORK/sampling"; wait "$SAMPLER" 2>/dev/null || true; }

# Opens the panel; sets OPEN_APP (in-app ms) and OPEN_WALL (round trip ms). Not
# run in a subshell, which would lose the nonce counter `cmd` advances.
open_panel() {
  local start; start="$(now_ms)"
  cmd toggle-panel
  OPEN_WALL=$(( $(now_ms) - start ))
  OPEN_APP="$(state openMs | xargs printf %.1f)"
}

setup
(cd "$ROOT" && swift build -c release --product StashSeed >"$WORK/build.log" 2>&1)
SEED="$(cd "$ROOT" && swift build -c release --show-bin-path)/StashSeed"

# --- 1. burst -----------------------------------------------------------------
DIR="$WORK/burst"
mkdir -m 700 "$DIR"
echo '{"historyLimit": 2000}' >"$DIR/settings.json"   # the largest limit the app allows
launch_app "$DIR"
sample_app "$WORK/idle"
IDLE_RSS="$(awk '{ print $1 }' "$WORK/idle")"

log "Writing $COPIES copies, one every $INTERVAL ms"
start_sampler "$WORK/burst.samples"
START="$(now_ms)"
"$HELPER" burst "$COPIES" "$INTERVAL" "load-$RUN"
WRITE_MS=$(( $(now_ms) - START ))
sleep 1
stop_sampler
cmd dump
CAPTURED="$(state totalCount)"

open_panel
B_OPEN_APP="$OPEN_APP"; B_OPEN_WALL="$OPEN_WALL"
cmd search "load-$RUN-$((COPIES - 1))"
SEARCH_MS="$(state refreshMs | xargs printf %.1f)"
cmd toggle-panel

# --- 2. large history ---------------------------------------------------------
stop_app
DIR="$WORK/large"
log "Seeding $SEEDED items"
"$SEED" "$DIR" "$SEEDED" >/dev/null
START="$(now_ms)"
launch_app "$DIR"
LAUNCH_MS=$(( $(now_ms) - START ))
start_sampler "$WORK/large.samples"
open_panel
L_OPEN_APP="$OPEN_APP"; L_OPEN_WALL="$OPEN_WALL"
cmd search "seeded item 19999"
L_SEARCH_MS="$(state refreshMs | xargs printf %.1f)"
L_TOTAL="$(state totalCount)"
cmd toggle-panel
START="$(now_ms)"
printf %s "one more copy $RUN" | pbcopy
# Counted rather than looked up: the new row sorts below every pinned one, past
# the 500 rows the snapshot lists.
for _ in $(seq 100); do cmd dump; [[ "$(state totalCount)" == $((L_TOTAL + 1)) ]] && break; sleep 0.05; done
[[ "$(state totalCount)" == $((L_TOTAL + 1)) ]] || { echo "the copy was not recorded" >&2; exit 1; }
L_COPY_MS=$(( $(now_ms) - START ))
stop_sampler

# --- summary ------------------------------------------------------------------
echo
printf '%-44s %s\n' \
  "Burst: copies written / captured / missed" "$COPIES / $CAPTURED / $((COPIES - CAPTURED))" \
  "Burst: write time (target $((COPIES * INTERVAL)) ms)" "$WRITE_MS ms" \
  "Burst: RSS idle → peak" "$(mb "$IDLE_RSS") → $(mb "$(peak 1 "$WORK/burst.samples")")" \
  "Burst: peak CPU" "$(peak 2 "$WORK/burst.samples")%" \
  "Panel open at $CAPTURED items (in-app / round trip)" "$B_OPEN_APP ms / $B_OPEN_WALL ms" \
  "Search at $CAPTURED items (refresh)" "$SEARCH_MS ms" \
  "Large: items" "$L_TOTAL" \
  "Large: launch to first snapshot" "$LAUNCH_MS ms" \
  "Large: panel open (in-app / round trip)" "$L_OPEN_APP ms / $L_OPEN_WALL ms" \
  "Large: search (refresh)" "$L_SEARCH_MS ms" \
  "Large: one copy until recorded" "$L_COPY_MS ms" \
  "Large: peak RSS / CPU" "$(mb "$(peak 1 "$WORK/large.samples")") / $(peak 2 "$WORK/large.samples")%"
echo "(round trips include up to 50 ms of polling; CPU is ps's decaying average)"
