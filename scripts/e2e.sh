#!/bin/bash
# End-to-end test of a release build against a throwaway history. No prompts, no
# new permissions; prints PASS/FAIL per scenario and exits non-zero on any failure.
#
#   scripts/e2e.sh
#
# The panel takes keyboard focus for a few seconds while it is open.
source "$(dirname "$0")/e2e-common.sh"

FAILURES=0
pass() { echo "PASS  $1"; }
fail() { echo "FAIL  $1${2:+ — $2}"; FAILURES=$((FAILURES + 1)); }
check() { local name="$1"; shift; if "$@"; then pass "$name"; else fail "$name"; fi; }

kind_of() { items | awk -F'\t' -v t="$1" '$4 == t { print $1; exit }'; }
has_text() { cmd dump; items | cut -f4 | grep -qxF -- "$1"; }

setup
DIR="$WORK/support"
launch_app "$DIR"
RUN="$RANDOM$RANDOM"

# A filtered copy leaves no trace, so each negative check is followed by a sentinel
# copy: once the sentinel is recorded, the monitor has definitely seen the change
# before it. The pause spans two 0.2 s polls, so the two writes cannot land in one
# poll and the filtered one go unexamined.
sentinel() { sleep 0.5; local s="sentinel-$RUN-$1"; printf %s "$s" | pbcopy; wait_for_text "$s"; }

# a) plain text
TEXT="stash e2e text $RUN"
printf %s "$TEXT" | pbcopy
check "a  text is recorded as Text" eval 'wait_for_text "$TEXT" && [[ "$(kind_of "$TEXT")" == text ]]'

# b) classification
URL="https://example.com/stash-e2e/$RUN"
printf %s "$URL" | pbcopy
check "b1 URL is recorded as Links" eval 'wait_for_text "$URL" && [[ "$(kind_of "$URL")" == link ]]'
printf %s "#FF00AA" | pbcopy
check "b2 #FF00AA is recorded as Colors" eval 'wait_for_text "#FF00AA" && [[ "$(kind_of "#FF00AA")" == color ]]'
printf %s "428913" | pbcopy
check "b3 OTP 428913 is recorded as Text" eval 'wait_for_text "428913" && [[ "$(kind_of 428913)" == text ]]'

# c) concealed content
SECRET="concealed password $RUN"
"$HELPER" concealed "$SECRET"
sentinel c
check "c  ConcealedType content is not recorded" eval '! has_text "$SECRET"'

# d) credential-shaped text, assembled here so the script itself holds no key
KEY="AKIA""E2ETESTKEY$(printf '%06d' $((RUN % 1000000)))"
printf %s "$KEY" | pbcopy
sentinel d
check "d  AWS access key is not recorded" eval '! has_text "$KEY"'

# e) image
"$HELPER" image
image_recorded() {
  for _ in $(seq 50); do cmd dump; items | cut -f1 | grep -qx image && return 0; sleep 0.1; done
  return 1
}
check "e  PNG is recorded as Images" image_recorded

# f) panel + search through Accessibility on Stash's own window, selection back to row 0.
# "stash" matches the URL and the text from (a), so a cursor left on row 2 would
# clamp to row 1: only the reset itself lands on row 0.
cmd toggle-panel
cmd select 2
QUERY="stash"
ax_search() {
  # A `whose` filter over `entire contents`, or looping over it unevaluated, is
  # rejected (-1700); the list has to be fetched into a variable first.
  osascript >/dev/null 2>>"$WORK/ax.log" <<EOF
tell application "System Events" to tell (first process whose unix id is $APP_PID)
  set elements to entire contents of window 1
  repeat with candidate in elements
    if class of candidate is text field then
      set focused of candidate to true
      set value of candidate to "$QUERY"
      exit repeat
    end if
  end repeat
end tell
EOF
}
SEARCH_VIA="Accessibility"
ax_search || cat "$WORK/ax.log" >&2
sleep 0.3
cmd dump
if [[ "$(state searchText)" != "$QUERY" ]]; then
  SEARCH_VIA="e2e hook (AX value did not reach the binding)"
  cmd search "$QUERY"
fi
search_ok() {
  # The view applies the search on its next update, so allow it a moment.
  for _ in $(seq 30); do
    cmd dump
    [[ "$(state panelVisible)" == true ]] &&
    [[ "$(state selectedIndex)" == 0 ]] &&
    [[ "$(state itemCount)" == 2 ]] &&
    ! items | cut -f4 | grep -viqF -- "$QUERY" && return 0
    sleep 0.1
  done
  return 1
}
check "f  panel opens, search filters, selection is row 0 (search via $SEARCH_VIA)" search_ok

# g) choose the selected row: without Accessibility it is copied, not typed
cmd paste-selected
check "g  chosen item is back on the clipboard" eval '[[ "$(pbpaste)" == "$URL" ]] && [[ "$(state panelVisible)" == false ]]'

# h) pin one row, delete a multi-selection that includes it
cmd toggle-panel
cmd pin 2
PINNED="$(items | awk -F'\t' '$2 == 1 { print $4; exit }')"
cmd select 0
cmd toggle 2   # row 1 is the image, which has no text to match on
cmd toggle 3
DOOMED="$(items | awk -F'\t' '$3 == 1 && $2 == 0 { print $4 }')"
BEFORE="$(state totalCount)"
cmd delete-selected
cmd toggle-panel
pinned_survives() {
  [[ -n "$PINNED" ]] && [[ "$(echo "$DOOMED" | grep -c .)" == 2 ]] &&
  items | awk -F'\t' '$2 == 1' | cut -f4 | grep -qxF -- "$PINNED" &&
  ! items | cut -f4 | grep -qxF -f <(echo "$DOOMED") &&
  [[ "$(state totalCount)" == $((BEFORE - 2)) ]]
}
check "h  multi-delete keeps the pinned item" pinned_survives

# i) relaunch: history persists, the clipboard at launch is not recorded
COUNT="$(state totalCount)"
stop_app
AT_LAUNCH="on the clipboard at launch $RUN"
printf %s "$AT_LAUNCH" | pbcopy
launch_app "$DIR"
sentinel i
persists() {
  cmd dump
  [[ "$(state totalCount)" == $((COUNT + 1)) ]] &&   # + the sentinel
  items | cut -f4 | grep -qxF -- "$PINNED" &&
  ! items | cut -f4 | grep -qxF -- "$AT_LAUNCH"
}
check "i  history persists across relaunch; launch clipboard not recorded" persists

# j) permissions
perms() {
  [[ "$(stat -f %Lp "$DIR")" == 700 ]] && [[ "$(stat -f %Lp "$DIR/images")" == 700 ]] || return 1
  local file
  for file in "$DIR"/Stash.store* "$DIR"/images/*.png; do
    [[ "$(stat -f %Lp "$file")" == 600 ]] || { echo "  $file is $(stat -f %Lp "$file")" >&2; return 1; }
  done
}
check "j  support dir 0700, store and image files 0600" perms

echo
if [[ "$FAILURES" == 0 ]]; then echo "e2e: all scenarios passed"; else echo "e2e: $FAILURES failed"; exit 1; fi
