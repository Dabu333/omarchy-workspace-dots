#!/bin/bash
# The dot follows a moved window and disappears with a closed one.
#
# Runs against the real bar. Opens a silent scratch terminal, seeds a
# finished (green) record from inside it, moves the window between two free
# workspaces with the Hyprland dispatcher (never touching your focus), and
# reads the dot colour of both pills from screenshots after every step.
# Exit 0 when everything holds, 1 with the failing assertion printed.
#
#   WSDOTS_HELPER=./bin/omarchy-agent-alert tests/move.sh   # test the repo copy
set -u
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
need hyprctl jq grim magick foot
SID=wsdots-test
BAR="$WSDOTS_TESTS_DIR/bar-dots.sh"

[ -x "$WSDOTS_HELPER" ] || fail "helper not found: $WSDOTS_HELPER"
pgrep -x quickshell >/dev/null || fail "the Omarchy shell (quickshell) is not running"
fullscreen_active && fail "cannot assert: a fullscreen window hides the bar"

cleanup() { scratch_cleanup "$SID" wsdots-calib; }
trap cleanup EXIT

# Two workspaces off the user's screen whose pills show no dot.
"$BAR" calibrate || fail "calibration failed"
A=""; B=""
for ws in $(candidate_workspaces); do
  [ "$("$BAR" "$ws" 2>/dev/null)" = none ] || continue
  if [ -z "$A" ]; then A=$ws; elif [ -z "$B" ]; then B=$ws; break; fi
done
[ -n "$B" ] || fail "need two workspaces (1-5) that no monitor shows and whose pills show no dot"
note "using workspaces $A and $B"

pill_is() { [ "$("$BAR" "$1")" = "$2" ]; }
expect_pills() { # expect_pills <secs> <wsA> <stateA> <wsB> <stateB> <what>
  local secs=$1 wa=$2 sa=$3 wb=$4 sb=$5 what=$6
  if wait_for "$secs" "$what" sh -c '[ "$($0 "$1")" = "$2" ] && [ "$($0 "$3")" = "$4" ]' "$BAR" "$wa" "$sa" "$wb" "$sb"; then
    ok "$what (pill $wa=$sa, pill $wb=$sb after ${WAITED_MS} ms)"
  else
    fail "$what: expected pill $wa=$sa and pill $wb=$sb, got pill $wa=$("$BAR" "$wa"), pill $wb=$("$BAR" "$wb") after ${WAITED_MS} ms"
  fi
}

# 1. scratch window on A, seeded done
scratch_open
move_window "$SCRATCH_ADDR" "$A"
wait_for 3 "window on $A" sh -c '[ "$(hyprctl -j clients | jq -r --arg a "$1" ".[] | select(.address == \$a) | .workspace.id")" = "$2" ]' _ "$SCRATCH_ADDR" "$A" || fail "could not move the scratch window to $A"
scratch_seed "$SID" running
scratch_seed "$SID" done
rec=$(record "$SID")
[ -n "$rec" ] || fail "no record for $SID in $WSDOTS_STATE"
[ "$(jq -r '.state' <<<"$rec")" = done ] || fail "record state: $rec"
[ "$(jq -c '.win' <<<"$rec")" = "[\"$(qs_addr "$SCRATCH_ADDR")\"]" ] || fail "record win should be [\"$(qs_addr "$SCRATCH_ADDR")\"]: $rec"
[ "$(jq -c '.ws' <<<"$rec")" = "[$A]" ] || fail "record ws should be [$A]: $rec"
[ "$(jq -r --arg s "$SID" '[.sessions | to_entries[] | select(.key == $s or .value.sid == $s)] | length' "$WSDOTS_STATE")" = 1 ] || fail "more than one record for $SID"
ok "one record, keyed by session, win in Quickshell format: $rec"
expect_pills 3 "$A" done "$B" none "dot shows on $A"

# 2. move to B, back to A
move_window "$SCRATCH_ADDR" "$B"
expect_pills 3 "$B" done "$A" none "dot follows the window to $B"
[ "$(jq -c '.ws' <<<"$(record "$SID")")" = "[$A]" ] || fail "the helper rewrote the record on a move (no hook fired): $(record "$SID")"
move_window "$SCRATCH_ADDR" "$A"
expect_pills 3 "$A" done "$B" none "dot follows the window back to $A"

# 3. close
close_window "$SCRATCH_ADDR"
wait_for 3 "window closed" client_gone "$SCRATCH_ADDR" || fail "scratch window did not close"
expect_pills 3 "$A" none "$B" none "closed window has no dot"
has_record "$SID" || note "(record already pruned)"
echo "PASS: tests/move.sh"
