#!/bin/bash
# Several sessions in one workspace.
#
# Runs against the real bar, with one scratch window opened directly on a
# workspace N that no monitor shows (nothing on your screen changes until
# part c).
#   (a) Mixed states seeded on that window: three records on the same window
#       address, the pill shows the most pressing one (input > error > done >
#       running) and reveals the next as records are answered or cleared.
#   (b) Three real headless `claude -p` sessions launched from the window:
#       three records on that window while they run, none once they exit
#       (Stop -> done, SessionEnd -> clear), pill back to no dot. Their hooks
#       are the ones installed in ~/.claude/settings.json (the installed
#       helper); WSDOTS_MODEL picks the model (default sonnet).
#   (c) The dismissal test: two sessions, one finished and one running. The
#       test then focuses N and puts the screen straight back, every monitor
#       on the workspace it showed and the focus on yours (the only test that
#       moves your focus, for about a second per round), after which the finished
#       session must be gone and the running one still white; a session
#       finishing on N later shows green again; a finished session moved off
#       screen in the same moment another finishes is acknowledged on its
#       own; opening and closing the scratchpad while on N neither dismisses
#       nor swallows anything.
# Exit 0 when everything holds, 1 with the failing assertion printed.
#
#   WSDOTS_HELPER=~/.config/omarchy/plugins/dabu333.workspace-dots/bin/omarchy-agent-alert tests/multi.sh   # test the installed copy
#
# The bar itself calls the *installed* helper to delete acknowledged records;
# when that differs from WSDOTS_HELPER the file-level assertions are skipped.
set -u
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
need hyprctl jq grim magick foot claude uuidgen
BAR="$WSDOTS_TESTS_DIR/bar-dots.sh"
MODEL=${WSDOTS_MODEL:-sonnet}
A=wsdots-multi-a; B=wsdots-multi-b; C=wsdots-multi-c; D=wsdots-multi-d
S1=$(uuidgen); S2=$(uuidgen); S3=$(uuidgen)
SIDS="$A $B $C $D $S1 $S2 $S3"

[ -x "$WSDOTS_HELPER" ] || fail "helper not found: $WSDOTS_HELPER"
pgrep -x quickshell >/dev/null || fail "the Omarchy shell (quickshell) is not running"
fullscreen_active && fail "cannot assert: a fullscreen window hides the bar"
INSTALLED="$HOME/.config/omarchy/plugins/dabu333.workspace-dots/bin/omarchy-agent-alert"
FILE_CHECKS=1
if ! cmp -s "$WSDOTS_HELPER" "$INSTALLED"; then
  FILE_CHECKS=0
  note "installed helper differs from $WSDOTS_HELPER: the bar's own clear goes to the old one; file-level checks skipped (update the plugin folder)"
fi

F=$(focused_ws)
SCREEN=$(monitor_workspaces) # what every monitor shows; each focus round puts it back
# The scratchpad toggles on the focused monitor; another monitor's is the user's.
# Hyprland 0.57 dropped .specialWorkspace.id; the name is "" in every version while none is open.
special_open() { [ -n "$(hyprctl -j monitors | jq -r '.[] | select(.focused) | .specialWorkspace.name // ""')" ]; }
special_closed() { ! special_open; }
focus() { hyprctl dispatch "hl.dsp.focus({ workspace = \"$1\" })" >/dev/null; }
toggle_special() { hyprctl dispatch 'hl.dsp.workspace.toggle_special("scratchpad")' >/dev/null; }
# Every monitor back on the workspace it showed at the start, the focus back
# on F. Focusing N shows N on the monitor N belongs to; when that is not F's,
# that monitor goes on showing N (and nothing on N is acknowledged) until
# its own workspace is focused again.
restore_screen() {
  local mon ws
  while read -r mon ws; do
    [ "$ws" = "$F" ] || grep -qx "$mon $ws" <<<"$(monitor_workspaces)" || focus "$ws"
  done <<<"$SCREEN"
  [ "$(focused_ws)" = "$F" ] || focus "$F"
}
screen_restored() { [ "$(monitor_workspaces)" = "$SCREEN" ] && [ "$(focused_ws)" = "$F" ]; }
back_to_start() {
  restore_screen
  wait_for 3 "screen restored" screen_restored ||
    fail "could not put the screen back: want $(tr '\n' ' ' <<<"$SCREEN")focus $F, got $(monitor_workspaces | tr '\n' ' ')focus $(focused_ws)"
}
cleanup() {
  special_open && toggle_special
  restore_screen
  # shellcheck disable=SC2086  # unquoted on purpose: one argument per session
  scratch_cleanup $SIDS
}
trap cleanup EXIT

"$BAR" calibrate || fail "calibration failed"
N=""
for ws in $(candidate_workspaces); do
  [ "$("$BAR" "$ws" 2>/dev/null)" = none ] || continue
  N=$ws; break
done
[ -n "$N" ] || fail "need a workspace (1-5) that no monitor shows and whose pill shows no dot"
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
  wait_for 3 "$2" no_record "$1" || fail "$2: record $1 still there: $(record "$1")"
  ok "$2 (record $1 deleted after ${WAITED_MS} ms)"
}
expect_record() { has_record "$1" || fail "$2: no record for $1"; ok "$2"; }
# Every listed session has a record whose win is exactly the scratch window.
all_on_scratch() {
  local sid rec
  for sid in "$@"; do
    rec=$(record "$sid")
    [ -n "$rec" ] || return 1
    [ "$(jq -c .win <<<"$rec")" = "[\"$(qs_addr "$SCRATCH_ADDR")\"]" ] || return 1
  done
}
none_left() { local sid; for sid in "$@"; do no_record "$sid" || return 1; done; }
# Focus N for a moment, then put the screen back: N leaves the screen.
away_and_back() {
  focus "$N"
  wait_for 3 "focus $N" sh -c '[ "$(hyprctl -j activeworkspace | jq -r .id)" = "$1" ]' _ "$N" || fail "could not focus workspace $N"
  sleep 0.5
  back_to_start
}

scratch_open "$N"
note "workspace $N belongs to $(hyprctl -j workspaces | jq -r --argjson n "$N" '.[] | select(.id == $n) | .monitor'), the focus is on $(focused_monitor); screen: $(tr '\n' ' ' <<<"$SCREEN")"

# --- (a) mixed states on one window ----------------------------------------
scratch_seed "$A" running; scratch_seed "$A" done
scratch_seed "$B" running; scratch_seed "$B" input
scratch_seed "$C" running
all_on_scratch "$A" "$B" "$C" || fail "(a) three records on one window: $(jq -c .sessions "$WSDOTS_STATE")"
ok "(a) three records share the window $(qs_addr "$SCRATCH_ADDR")"
expect_pill 3 input "(a) B's open prompt outranks A done and C running"
scratch_seed "$B" running
expect_pill 3 done "(a) B answered: A done shows"
scratch_seed "$C" error
expect_pill 3 error "(a) C failing outranks A done"
helper_here "$C" clear --sid "claude:$C" --at "$(jq -r .at <<<"$(record "$C")")"
expect_pill 3 done "(a) C cleared: A done shows again"
helper_here "$A" clear --sid "claude:$A" --at "$(jq -r .at <<<"$(record "$A")")"
expect_pill 3 running "(a) A cleared: B running is all that is left"
helper_here "$B" clear
expect_pill 3 none "(a) nothing left: no dot"

# --- (b) three real headless sessions -------------------------------------
# One command line, three sessions in the background of the window's shell
# (so they stay its children and the hooks resolve that window).
launch=""
for sid in "$S1" "$S2" "$S3"; do
  launch="$launch claude -p 'run: sleep 2 && echo ok' --model '$MODEL' --session-id '$sid' --allowedTools 'Bash(sleep:*),Bash(echo:*)' </dev/null >/dev/null 2>&1 &"
done
scratch_run "$launch"
if wait_for 90 "three sessions" all_on_scratch "$S1" "$S2" "$S3"; then
  ok "(b) three live sessions on the window after ${WAITED_MS} ms: $(jq -c --arg a "$S1" --arg b "$S2" --arg c "$S3" '[.sessions["claude:" + ($a,$b,$c)].state]' "$WSDOTS_STATE")"
else
  fail "(b) not all three sessions showed a record on the window within ${WAITED_MS} ms: $(jq -c --arg a "$S1" --arg b "$S2" --arg c "$S3" '[.sessions["claude:" + ($a,$b,$c)]]' "$WSDOTS_STATE")"
fi
states=$(jq -r --arg a "$S1" --arg b "$S2" --arg c "$S3" '.sessions["claude:" + ($a,$b,$c)].state' "$WSDOTS_STATE" | sort -u | tr '\n' ' ')
case " $states" in *" input"* | *" error"*) fail "(b) a headless session went $states" ;; esac
[ "$("$BAR" "$N")" != none ] || fail "(b) pill $N shows no dot while three sessions run"
ok "(b) pill $N shows $("$BAR" "$N") while they run"
if wait_for 180 "sessions gone" none_left "$S1" "$S2" "$S3"; then
  ok "(b) all three records gone after the sessions exited (${WAITED_MS} ms)"
else
  fail "(b) records left after the sessions exited: $(jq -c --arg a "$S1" --arg b "$S2" --arg c "$S3" '[.sessions["claude:" + ($a,$b,$c)]]' "$WSDOTS_STATE")"
fi
expect_pill 3 none "(b) no dot once the sessions are gone"

# --- (c) dismissal across sessions -----------------------------------------
# 1. A done + B running on N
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
wait_for 3 "special closed" special_closed || fail "the scratchpad did not close"
sleep 0.3
expect_pill 2 done "closing the scratchpad does not acknowledge D"
back_to_start
expect_pill 3 none "leaving $N after the scratchpad round still acknowledges D"
expect_record_gone "$D" "the bar deleted D's record"

echo "PASS: tests/multi.sh"
