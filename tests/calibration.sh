#!/bin/bash
# The calibration of tests/bar-dots.sh picks the scratch window's dot, not a
# pill that turns green by itself while the calibration runs.
#
# Headless: feeds lists of green blobs ("minx miny maxx maxy count" per line,
# as `tests/bar-dots.sh dump` prints them) to the function that picks the dot.
# The lists are from a real bar: a green pill 1 (the workspace on screen) and
# the scratch window's dot on pills 2 to 5.
# Exit 0 when everything holds, 1 with the failing assertion printed.
set -u
# shellcheck source=tests/bar-dots.sh
. "$(dirname "${BASH_SOURCE[0]}")/bar-dots.sh"

PILL1="37 2 50 18 143"
DOT=([2]="58 2 67 16 24" [3]="79 2 88 16 25" [4]="100 2 109 16 25" [5]="121 2 130 16 30")
WANT="2 59 3;3 80 3;4 101 3;5 122 3;"

# run <label> <want> <list>...: the shots of one calibration, first the one
# before the window came, last the one after it left; pills 2.. in between.
run() {
  local label=$1 want=$2 got="" ws=2 dot
  shift 2
  while [ $# -ge 3 ]; do
    dot=$(moved_dot "$1" "$2" "$3") && got+="$ws $dot;"
    ws=$((ws + 1))
    shift
  done
  [ "$got" = "$want" ] || fail "$label: expected '$want', got '$got'"
  ok "$label"
}
with() { printf '%s\n%s\n' "$PILL1" "$1"; }

run "an empty bar" "$WANT" "" "${DOT[2]}" "${DOT[3]}" "${DOT[4]}" "${DOT[5]}" ""
run "pill 1 green all the time" "$WANT" \
  "$PILL1" "$(with "${DOT[2]}")" "$(with "${DOT[3]}")" "$(with "${DOT[4]}")" "$(with "${DOT[5]}")" "$PILL1"
# The run that failed: the session on pill 1 finished after the first shot.
# Every pill came out at pill 1's place, "2 38 3;3 38 3;4 38 3;5 38 3;".
run "pill 1 turns green before the first move" "$WANT" \
  "" "$(with "${DOT[2]}")" "$(with "${DOT[3]}")" "$(with "${DOT[4]}")" "$(with "${DOT[5]}")" "$PILL1"
run "pill 1 turns green in the middle" "$WANT" \
  "" "${DOT[2]}" "$(with "${DOT[3]}")" "$(with "${DOT[4]}")" "$(with "${DOT[5]}")" "$PILL1"
run "pill 1 turns green on the last move" "$WANT" \
  "" "${DOT[2]}" "${DOT[3]}" "${DOT[4]}" "$(with "${DOT[5]}")" "$PILL1"
run "pill 1 green at first, seen and gone in the middle" "$WANT" \
  "$PILL1" "$(with "${DOT[2]}")" "$(with "${DOT[3]}")" "${DOT[4]}" "${DOT[5]}" ""
# Pill 3 shows a finished session of its own: no blob comes and goes there.
PILL3="79 2 92 18 140"
run "a pill that is green already is left out" "2 59 3;4 101 3;5 122 3;" \
  "$PILL3" "$(printf '%s\n%s\n' "${DOT[2]}" "$PILL3")" "$PILL3" "$(printf '%s\n%s\n' "$PILL3" "${DOT[4]}")" "$(printf '%s\n%s\n' "$PILL3" "${DOT[5]}")" "$PILL3"

[ -z "$(printf '2 59 3\n3 80 3\n4 101 3\n' | shared_x)" ] || fail "three pills at three places: a shared x reported"
[ "$(printf '2 38 3\n3 38 3\n4 101 3\n' | shared_x)" = 38 ] || fail "two pills at x=38: not reported"
ok "two pills at the same place are reported"
echo "PASS: tests/calibration.sh"
