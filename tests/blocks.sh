#!/bin/bash
# Every monitor's bar lights the dots of its own block of workspaces.
#
# Since Omarchy 4.5 the first monitor has workspaces 1-10, the second 11-20,
# and each bar shows its own block as pills 1-10 (issue #12). For every
# connected monitor: calibrate on that monitor's bar, open the scratch window
# on a workspace of its block that no monitor shows, seed a done record from
# it, and read the pill: it must be green. Then close the window: the dot
# must go. With one monitor this covers block 0 only, and says so.
#
# Needs the live bar. Nothing changes on the user's screen. Exit 0 when every
# monitor passes, 2 (cannot-assert) when a fullscreen window hides a bar.
set -u
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
need grim magick jq hyprctl foot
BAR="$WSDOTS_TESTS_DIR/bar-dots.sh"
SID=wsdots-blocks

trap 'scratch_cleanup "$SID"' EXIT

pill_is() { [ "$("$BAR" "$1")" = "$2" ]; }

monitors=$(hyprctl -j monitors | jq -r '.[].name')
[ "$(wc -l <<<"$monitors")" -gt 1 ] || note "one monitor connected: only block 0 is covered"

for mon in $monitors; do
  block=$(monitor_block "$mon")
  out=$("$BAR" calibrate "$mon") || { [ "$out" = cannot-assert ] && exit 2; fail "$mon: calibration failed"; }
  note "$out"
  ws=$(candidate_workspaces "$mon" | head -1)
  [ -n "$ws" ] || fail "$mon: no workspace of block $block is off screen"
  scratch_open "$ws"
  scratch_seed "$SID" done
  wait_for 3 "pill $ws green" pill_is "$ws" done ||
    fail "$mon (block $block): pill $((ws - block * 10)) (ws $ws) is '$("$BAR" "$ws")', not done"
  ok "$mon (block $block): a session on ws $ws lights pill $((ws - block * 10)) green in ${WAITED_MS} ms"
  scratch_close
  wait_for 3 "pill $ws dark" pill_is "$ws" none ||
    fail "$mon (block $block): pill of ws $ws still shows '$("$BAR" "$ws")' after its window closed"
  ok "$mon (block $block): the dot goes with the window"
  helper_here "$SID" clear
done
