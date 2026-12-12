#!/bin/bash
# Read the dot colour of a workspace pill from a screenshot of the bar.
#
#   tests/bar-dots.sh <ws>        prints: none | running | input | done | error
#   tests/bar-dots.sh calibrate [monitor]   (re)measures where the dots are
#   tests/bar-dots.sh dump        prints every dot-coloured blob in the bar strip
#
# Every monitor has a bar of its own showing its own block of workspaces
# (Omarchy 4.5: 1-10 on the first monitor, 11-20 on the second, ...; each bar
# labels them 1-10). Calibration reads the bar of the given monitor (default:
# the focused one) and measures the first five workspaces of that monitor's
# block; every later read takes the bar of that same monitor, wherever the
# monitor sits in the layout. <ws> is Hyprland's id, e.g. 12 for pill "2" on
# the second monitor (`dump` reads the focused monitor's bar).
#
# Exit 0 with the classification on stdout, 2 with "cannot-assert" when a
# fullscreen window hides the bar (grim returns black then), 1 on error.
#
# Calibration seeds a green (done) record from a scratch window that opens
# directly on a workspace off screen, walks the window across the workspaces
# and records where the green dot that comes and goes with the window shows
# up for each pill, as "ws x y" lines in
# $XDG_RUNTIME_DIR/wsdots-test/calibration below a first line
# "monitor <name>".
set -u
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

CALIB="$WSDOTS_RUN/calibration"
STRIP_W=600
STRIP_H=24
TOL=40 # max per-channel distance to still count as "that colour"

# Read the bar of monitor $1, whose top-left corner is its position in the
# layout (negative left of or above the layout origin). Sets MON and ORIGIN.
use_monitor() {
  MON=$1
  ORIGIN=$(hyprctl -j monitors | jq -r --arg m "$MON" '.[] | select(.name == $m) | "\(.x),\(.y)"')
  [ -n "$ORIGIN" ] || fail "monitor '$MON' is not connected; run: tests/bar-dots.sh calibrate"
}

shot() { grim -s 1 -g "$ORIGIN ${STRIP_W}x${STRIP_H}" -t ppm - 2>/dev/null; }

# Pixels of the strip as "x y r g b" lines.
pixels() { magick ppm:- -depth 8 txt:- 2>/dev/null | awk -F'[,: ()]+' 'NR > 1 { print $1, $2, $3, $4, $5 }'; }

hex_rgb() { printf '%d %d %d\n' "0x${1:1:2}" "0x${1:3:2}" "0x${1:5:2}"; }

# Blobs of colour #rrggbb in a pixel dump on stdin: "minx miny maxx maxy count"
# per blob, clustering by x gaps of more than 3 px. A pill showing done/input/
# error colours its number label too, so a blob is the dot plus the glyph; the
# dot is the blob's top-left corner (2 px in from the pill's edge, 4 px wide).
blobs() {
  local rgb
  rgb=$(hex_rgb "$1")
  awk -v tol="$TOL" -v want="$rgb" '
    BEGIN { split(want, w, " ") }
    function near(r, g, b) { return (r - w[1])^2 <= tol^2 && (g - w[2])^2 <= tol^2 && (b - w[3])^2 <= tol^2 }
    function flush() { if (c >= 4) printf "%d %d %d %d %d\n", minx, miny, maxx, maxy, c }
    near($3, $4, $5) { xs[n] = $1; ys[n] = $2; n++ }
    END {
      if (n == 0) exit
      for (i = 0; i < n; i++) for (j = i + 1; j < n; j++) if (xs[j] < xs[i]) { t = xs[i]; xs[i] = xs[j]; xs[j] = t; t = ys[i]; ys[i] = ys[j]; ys[j] = t }
      minx = maxx = xs[0]; miny = maxy = ys[0]; c = 1
      for (i = 1; i < n; i++) {
        if (xs[i] - maxx > 3) { flush(); minx = xs[i]; miny = maxy = ys[i]; c = 0 }
        if (xs[i] > maxx) maxx = xs[i]
        if (ys[i] < miny) miny = ys[i]
        if (ys[i] > maxy) maxy = ys[i]
        c++
      }
      flush()
    }'
}

# The scratch window's dot among the green blobs of three shots in a row:
# $1 before the window came to the pill, $2 with the window on it, $3 after
# the window left again. The dot is in $2 only. A pill that turned green by
# itself in the meantime (a session of the user's finished) is new in $2 as
# well, but it stays in $3, so it is not taken for the dot. Prints "x y" of
# the dot or nothing.
moved_dot() {
  local new minx miny
  new=$(comm -23 <(sort <<<"$2") <(printf '%s\n%s\n' "$1" "$3" | sort))
  [ -n "$new" ] || return 1
  # The dot is the leftmost such blob; the pill's green label may follow as a
  # second one when the glyph sits more than 3 px away from the dot.
  read -r minx miny _ <<<"$(sort -n <<<"$new" | head -1)"
  # The dot is 4 px with antialiased edges; its solid core is 1 px in.
  echo "$((minx + 1)) $((miny + 1))"
}

# "ws x y" lines on stdin: the first x that two pills share, or nothing.
shared_x() { awk 'seen[$2]++ { print $2; exit }'; }

green_blobs() { shot | pixels | blobs "$(theme_color green)"; }

# Measure every pill the scratch window can visit: "ws x y" per line. A
# workspace on any monitor's screen is skipped (nothing may change on the
# user's screen), as is a pill that already shows done/input/error (no new
# blob appears there).
calibrate() {
  local dot ws x i n=0
  local -a seq=() lists=()
  use_monitor "${1:-$(focused_monitor)}"
  fullscreen_active "$MON" && { echo cannot-assert; exit 2; }
  lists[0]=$(green_blobs)
  ws=$(candidate_workspaces "$MON" | head -1)
  [ -n "$ws" ] || fail "calibration: every one of the first five workspaces of $MON's block is on a monitor's screen"
  scratch_open "$ws"
  trap 'scratch_cleanup wsdots-calib' EXIT
  scratch_seed wsdots-calib done
  has_record wsdots-calib || fail "calibration: the helper wrote no record (helper: $WSDOTS_HELPER)"
  # One shot per pill with the window on it, then one with the window gone.
  for ws in $(candidate_workspaces "$MON" | sort -n); do
    move_window "$SCRATCH_ADDR" "$ws"
    sleep 1.2
    seq+=("$ws")
    lists+=("$(green_blobs)")
  done
  scratch_cleanup wsdots-calib
  sleep 1.2
  lists+=("$(green_blobs)")
  mkdir -p "$WSDOTS_RUN"
  echo "monitor $MON" >"$CALIB.tmp"
  for i in "${!seq[@]}"; do
    ws=${seq[i]}
    dot=$(moved_dot "${lists[i]}" "${lists[i + 1]}" "${lists[i + 2]}") || { note "pill $ws: no new green dot (already coloured?)"; continue; }
    echo "$ws $dot" >>"$CALIB.tmp"
    n=$((n + 1))
  done
  [ "$n" -gt 0 ] || fail "calibration: no new green dot appeared on any pill of the bar on $MON at $ORIGIN"
  x=$(sed 1d "$CALIB.tmp" | shared_x)
  [ -z "$x" ] || fail "calibration: two pills measured at the same x=$x ($(sed 1d "$CALIB.tmp" | tr '\n' ';')); the bar changed during the run, run it again"
  mv -f "$CALIB.tmp" "$CALIB"
  echo "calibrated $n pills on $MON at $ORIGIN (ws x y): $(sed 1d "$CALIB" | tr '\n' ';')"
}

# Classify the 3x3 box around the calibrated dot centre of pill $1: a theme
# colour anywhere in the box wins, anything else that is not the bar
# background is the pulsing foreground-coloured running dot.
classify() {
  local ws=$1 mon x y r g b name cr cg cb d best_d
  mon=$(awk '$1 == "monitor" { print $2; exit }' "$CALIB" 2>/dev/null)
  [ -n "$mon" ] || fail "not calibrated; run: tests/bar-dots.sh calibrate"
  use_monitor "$mon"
  fullscreen_active "$MON" && { echo cannot-assert; exit 2; }
  read -r x y <<<"$(awk -v w="$ws" '$1 == w { print $2, $3 }' "$CALIB")"
  [ -n "$x" ] || fail "pill $ws is not calibrated (on screen or already coloured during calibration)"
  local -A theme
  for name in green yellow red background; do theme[$name]=$(hex_rgb "$(theme_color "$name")"); done
  local hit_done=0 hit_input=0 hit_error=0 hit_other=0
  while read -r _ _ r g b; do
    best_d=999999; name=other
    for c in green yellow red background; do
      read -r cr cg cb <<<"${theme[$c]}"
      d=$(((r - cr) * (r - cr) + (g - cg) * (g - cg) + (b - cb) * (b - cb)))
      [ $d -lt $best_d ] && { best_d=$d; name=$c; }
    done
    [ $best_d -le $((TOL * TOL)) ] || name=other
    case $name in
    green) hit_done=1 ;; yellow) hit_input=1 ;; red) hit_error=1 ;;
    background) ;; *) hit_other=1 ;;
    esac
  done < <(shot | pixels | awk -v x="$x" -v y="$y" '$1 >= x - 1 && $1 <= x + 1 && $2 >= y - 1 && $2 <= y + 1')
  if [ $hit_input = 1 ]; then echo input
  elif [ $hit_error = 1 ]; then echo error
  elif [ $hit_done = 1 ]; then echo done
  elif [ $hit_other = 1 ]; then echo running
  else echo none; fi
}

# Sourced (tests/calibration.sh): the functions only.
[ "${BASH_SOURCE[0]}" = "$0" ] || return 0
need grim magick jq hyprctl

case ${1:-} in
calibrate) calibrate "${2:-}" ;;
dump)
  use_monitor "$(focused_monitor)"
  for name in green yellow red foreground; do
    printf '%s: ' "$name"
    shot | pixels | blobs "$(theme_color "$name")" | tr '\n' ';'
    echo
  done
  ;;
'' | *[!0-9]*) echo "usage: $0 <ws> | calibrate [monitor] | dump" >&2; exit 1 ;;
*) classify "$1" ;;
esac
