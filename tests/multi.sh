#!/bin/bash
# Several sessions in one workspace.
#
# Runs against the real bar. Part (c), the dismissal test: two sessions in
# one scratch window on an unfocused workspace N, one finished and one
# running. The test then focuses N and comes straight back (the only test
# that moves your focus, for about a second per round), after which the
# finished session must be gone and the running one still white; a session
# finishing on N later shows green again; a finished session moved off screen
# in the same moment another finishes is acknowledged on its own; opening and
# closing the scratchpad while on N neither dismisses nor swallows anything.
# Parts (a) and (b) belong to ticket #5.
# Exit 0 when everything holds, 1 with the failing assertion printed.
#
#   WSDOTS_HELPER=./bin/omarchy-agent-alert tests/multi.sh   # test the repo copy
#
# The bar itself calls the *installed* helper to delete acknowledged records;
# when that differs from WSDOTS_HELPER the file-level assertions are skipped.
set -u
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
need hyprctl jq grim magick foot
BAR="$WSDOTS_TESTS_DIR/bar-dots.sh"
A=wsdots-multi-a; B=wsdots-multi-b; C=wsdots-multi-c; D=wsdots-multi-d
SIDS="$A $B $C $D"

[ -x "$WSDOTS_HELPER" ] || fail "helper not found: $WSDOTS_HELPER"
pgrep -x quickshell >/dev/null || fail "the Omarchy shell (quickshell) is not running"
fullscreen_active && fail "cannot assert: a fullscreen window hides the bar"
INSTALLED=/usr/local/bin/omarchy-agent-alert
FILE_CHECKS=1
if ! cmp -s "$WSDOTS_HELPER" "$INSTALLED"; then
  FILE_CHECKS=0
  note "installed helper differs from $WSDOTS_HELPER: the bar's own clear goes to the old one; file-level checks skipped (run ./install.sh)"
fi

F=$(focused_ws)
special_open() { [ "$(hyprctl -j monitors | jq -r '[.[] | .specialWorkspace.id] | map(select(. != 0)) | length')" != 0 ]; }
focus() { hyprctl dispatch "hl.dsp.focus({ workspace = \"$1\" })" >/dev/null; }
toggle_special() { hyprctl dispatch 'hl.dsp.workspace.toggle_special("scratchpad")' >/dev/null; }
cleanup() {
  special_open && toggle_special
  [ "$(focused_ws)" = "$F" ] || focus "$F"
  scratch_cleanup $SIDS
}
trap cleanup EXIT

"$BAR" calibrate || fail "calibration failed"
N=""
for ws in $(candidate_workspaces); do
  [ "$("$BAR" "$ws" 2>/dev/null)" = none ] || continue
  N=$ws; break
done
[ -n "$N" ] || fail "need an unfocused workspace (1-5) whose pill shows no dot"
note "using workspace $N (focused: $F)"

expect_pill() { # expect_pill <secs> <state> <what>
  if wait_for "$1" "$3" sh -c '[ "$($0 "$1")" = "$2" ]' "$BAR" "$N" "$2"; then
    ok "$3 (pill $N=$2 after ${WAITED_MS} ms)"
  else
    fail "$3: expected pill $N=$2, got $("$BAR" "$N") after ${WAITED_MS} ms"
  fi
}
expect_record_gone() { # expect_record_gone <sid> <what>
  [ $FILE_CHECKS = 1 ] || { note "(skipped: $2)"; return 0; }
  wait_for 3 "$2" no_record "$1" && ok "$2 (record $1 deleted after ${WAITED_MS} ms)" || fail "$2: record $1 still there: $(record "$1")"
}
expect_record() { has_record "$1" && ok "$2" || fail "$2: no record for $1"; }
# Focus N for a moment, then come back: N leaves the screen.
away_and_back() {
  focus "$N"
  wait_for 3 "focus $N" sh -c '[ "$(hyprctl -j activeworkspace | jq -r .id)" = "$1" ]' _ "$N" || fail "could not focus workspace $N"
  sleep 0.5
  focus "$F"
  wait_for 3 "focus $F" sh -c '[ "$(hyprctl -j activeworkspace | jq -r .id)" = "$1" ]' _ "$F" || fail "could not return to workspace $F"
}

# 1. A done + B running on N
scratch_open
move_window "$SCRATCH_ADDR" "$N"
wait_for 3 "window on $N" sh -c '[ "$(hyprctl -j clients | jq -r --arg a "$1" ".[] | select(.address == \$a) | .workspace.id")" = "$2" ]' _ "$SCRATCH_ADDR" "$N" || fail "could not move the scratch window to $N"
scratch_seed "$A" running; scratch_seed "$A" done
scratch_seed "$B" running
expect_pill 3 done "A done outranks B running"

# 2. leaving N acknowledges A only
away_and_back
expect_pill 3 running "after leaving $N: A gone, B still white"
expect_record_gone "$A" "the bar deleted A's record"
expect_record "$B" "B's running record survived the acknowledgement"

# 3. B finishing later shows green again
scratch_seed "$B" done
expect_pill 3 done "B finishing after A's acknowledgement shows green"

# 4. C finishes in the same moment B is acknowledged: C stays green, B is gone
away_and_back
scratch_seed "$C" running; scratch_seed "$C" done
expect_pill 3 done "C finishing right after the leave shows green"
expect_record_gone "$B" "the bar deleted B's record"
expect_record "$C" "C's record survived"
helper_here "$C" clear
expect_pill 3 none "with C cleared nothing is left: B was acknowledged on its own"

# 5. the scratchpad while on N neither dismisses D nor swallows the next dismissal
scratch_seed "$D" running; scratch_seed "$D" done
expect_pill 3 done "D done on $N"
focus "$N"
wait_for 3 "focus $N" sh -c '[ "$(hyprctl -j activeworkspace | jq -r .id)" = "$1" ]' _ "$N" || fail "could not focus workspace $N"
toggle_special
wait_for 3 "special open" special_open || fail "the scratchpad did not open"
sleep 0.5
expect_pill 2 done "the scratchpad over $N does not acknowledge D"
toggle_special
wait_for 3 "special closed" sh -c '! "$0"' special_open 2>/dev/null || { special_open && fail "the scratchpad did not close"; }
sleep 0.3
expect_pill 2 done "closing the scratchpad does not acknowledge D"
focus "$F"
wait_for 3 "focus $F" sh -c '[ "$(hyprctl -j activeworkspace | jq -r .id)" = "$1" ]' _ "$F" || fail "could not return to workspace $F"
expect_pill 3 none "leaving $N after the scratchpad round still acknowledges D"
expect_record_gone "$D" "the bar deleted D's record"

echo "PASS: tests/multi.sh"
