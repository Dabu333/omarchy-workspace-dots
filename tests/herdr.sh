#!/bin/bash
# A Claude session inside the herdr multiplexer lights the pill of the window
# that shows herdr, not only the pill of the window that started herdr's
# server.
#
# Runs against the real bar, in a herdr session of its own (wsdots-herdr;
# yours are not touched) whose working directory is a scratch project. Two
# `foot -e herdr --session wsdots-herdr` windows open directly on two
# workspaces X and N that no monitor shows, so they never show on your screen
# and never take the focus; only the calibration's scratch window shows on
# the focused workspace for a moment, as in tests/move.sh. An interactive
# `claude` (WSDOTS_MODEL, default sonnet) runs in herdr's pane and is
# prompted through herdr's own CLI; its hooks are the ones installed in
# ~/.claude/settings.json (the installed helper). Each turn runs `sleep 6`,
# long enough to read the white dot.
#   (a) Window A on X starts herdr's server as a child of its herdr client, so
#       the session's process tree leads to A alone; window B on N attaches
#       to the same server. A turn records both windows, and both pills turn
#       white, then green: each herdr window has a view of its own, and herdr
#       does not say which of them shows the pane.
#   (b) Window A closes: the server moves to systemd and keeps the session.
#       The next turn records B alone: pill N white, then green; pill X shows
#       no dot.
#   (c) /exit: the record is gone, no dot.
# Exit 0 when everything holds, 1 with the failing assertion printed.
#
#   WSDOTS_MODEL=haiku tests/herdr.sh   # another model for the session
set -u
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
need hyprctl jq grim magick foot herdr ss claude uuidgen
BAR="$WSDOTS_TESTS_DIR/bar-dots.sh"
MODEL=${WSDOTS_MODEL:-sonnet}
HS=wsdots-herdr                 # the herdr session
AGENT=wsdots                    # herdr's name for the claude in its pane
PROJ="$WSDOTS_RUN/herdr-proj"   # the session's working directory
SID=$(uuidgen)
PROMPT="Run this shell command: sleep 6 && echo ok. Then reply with the single word: done."
HSOCK=""; CSOCK=""; TRUSTED=0

[ -x "$WSDOTS_HELPER" ] || fail "helper not found: $WSDOTS_HELPER"
pgrep -x quickshell >/dev/null || fail "the Omarchy shell (quickshell) is not running"
fullscreen_active && fail "cannot assert: a fullscreen window hides the bar"
cmp -s "$WSDOTS_HELPER" /usr/local/bin/omarchy-agent-alert ||
  note "the session's hooks call the installed helper, not $WSDOTS_HELPER; run ./install.sh to test that one"

session_json() { herdr session list --json 2>/dev/null | jq -c --arg n "$HS" '.sessions[] | select(.name == $n)'; }
server_up() { [ "$(session_json | jq -r .running)" = true ]; }
hd() { HERDR_SOCKET_PATH=$HSOCK herdr "$@"; } # herdr's CLI, aimed at the test session
# herdr clients attached to the server: its accepted connections on the client socket.
attached() { [ "$(ss -xH 2>/dev/null | awk -v p="$CSOCK" '$5 == p' | wc -l)" -ge "$1" ]; }
window_of() { hyprctl -j clients | jq -r --arg c "$1" '.[] | select(.class == $c) | .address' | head -1; }
window_open() { [ -n "$(window_of "$1")" ]; }
window_pid() { hyprctl -j clients | jq -r --arg a "$1" '.[] | select(.address == $a) | .pid'; }
ppid_of() { awk '/^PPid:/ { print $2 }' "/proc/$1/status" 2>/dev/null; }
server_moved() { [ "$(ppid_of "$SRV")" != "$ACLIENT" ]; }

[ "$(session_json | jq -r .running)" != true ] ||
  fail "the herdr session $HS is running, left by an earlier run? herdr session stop $HS && herdr session delete $HS"
[ -z "$(session_json)" ] || herdr session delete "$HS" >/dev/null 2>&1 # a stopped one: start afresh
if window_open wsdots-herdr-a || window_open wsdots-herdr-b; then fail "a wsdots-herdr window is already open; close it first"; fi

cleanup() {
  local c a
  for c in wsdots-herdr-a wsdots-herdr-b; do
    a=$(window_of "$c")
    [ -z "$a" ] || close_window "$a"
  done
  if [ -n "$(session_json)" ]; then
    herdr session stop "$HS" >/dev/null 2>&1 # ends the claude in its pane
    herdr session delete "$HS" >/dev/null 2>&1
  fi
  helper_here "$SID" clear
  [ "$TRUSTED" = 0 ] || claude_untrust "$PROJ"
  rm -rf "$PROJ"
  scratch_cleanup wsdots-calib
}
trap cleanup EXIT

# Two workspaces off the user's screen whose pills show no dot.
"$BAR" calibrate || fail "calibration failed"
X=""; N=""
for ws in $(candidate_workspaces); do
  [ "$("$BAR" "$ws" 2>/dev/null)" = none ] || continue
  if [ -z "$X" ]; then X=$ws; elif [ -z "$N" ]; then N=$ws; break; fi
done
[ -n "$N" ] || fail "need two workspaces (1-5) that no monitor shows and whose pills show no dot"
note "window A on workspace $X, window B on $N; herdr $(herdr --version | awk '{ print $2 }'), claude $(claude --version | awk '{ print $1 }'), model $MODEL"

expect_pills() { # expect_pills <secs> <wsA> <stateA> <wsB> <stateB> <what>
  local secs=$1 wa=$2 sa=$3 wb=$4 sb=$5 what=$6
  if wait_for "$secs" "$what" sh -c '[ "$($0 "$1")" = "$2" ] && [ "$($0 "$3")" = "$4" ]' "$BAR" "$wa" "$sa" "$wb" "$sb"; then
    ok "$what (pill $wa=$sa, pill $wb=$sb after ${WAITED_MS} ms)"
  else
    fail "$what: expected pill $wa=$sa and pill $wb=$sb, got pill $wa=$("$BAR" "$wa"), pill $wb=$("$BAR" "$wb") after ${WAITED_MS} ms"
  fi
}
# The session's record is in state $1 and names exactly the windows $2.. .
rec_is() {
  local want
  want=$(jq -cn --arg s "$1" '[$s, ($ARGS.positional | sort)]' --args "${@:2}")
  [ "$(jq -c --arg s "$SID" '.sessions[$s] | select(.) | [.state, (.win | sort)]' "$WSDOTS_STATE" 2>/dev/null)" = "$want" ]
}
brief() { record "$SID" | jq -c '{state, ws, win}'; }
turn() {
  local out
  out=$(hd agent prompt "$AGENT" "$PROMPT" 2>&1) || fail "herdr could not prompt the session: $out"
}

mkdir -p "$PROJ"
claude_trust "$PROJ"; TRUSTED=1

# --- (a) window A starts the server, window B attaches ----------------------
exec_on "$X" "foot --app-id wsdots-herdr-a -D $PROJ -e herdr --session $HS"
wait_for 5 "window A" window_open wsdots-herdr-a || fail "window A did not open within 5 s"
A=$(window_of wsdots-herdr-a)
wait_for 10 "herdr server" server_up || fail "herdr's server for session $HS did not start within 10 s"
HSOCK=$(session_json | jq -r .socket_path)
CSOCK="$(session_json | jq -r .session_dir)/herdr-client.sock"
wait_for 5 "window A attached" attached 1 || fail "window A's herdr did not attach to $CSOCK within 5 s"
SRV=$(ss -xlpH 2>/dev/null | awk -v p="$HSOCK" '$5 == p' | grep -o 'pid=[0-9]*' | head -1 | cut -d= -f2)
ACLIENT=$(ppid_of "${SRV:-0}")
[ -n "$SRV" ] && [ "$(ppid_of "$ACLIENT")" = "$(window_pid "$A")" ] ||
  fail "(a) herdr's server should run under window A's herdr client: server ${SRV:-?}, its parent ${ACLIENT:-?}, window A's pid $(window_pid "$A")"
ok "(a) herdr's server ($SRV) runs under window A's herdr client: the session's process tree leads to A alone"

exec_on "$N" "foot --app-id wsdots-herdr-b -D $PROJ -e herdr --session $HS"
wait_for 5 "window B" window_open wsdots-herdr-b || fail "window B did not open within 5 s"
B=$(window_of wsdots-herdr-b)
wait_for 5 "window B attached" attached 2 || fail "window B's herdr did not attach to $CSOCK within 5 s"

PANE=$(hd pane list 2>/dev/null | jq -r '.result.panes[0].pane_id // empty')
[ -n "$PANE" ] || fail "herdr lists no pane in session $HS"
out=$(hd agent start "$AGENT" --kind claude --pane "$PANE" --timeout 60000 -- \
  --model "$MODEL" --permission-mode default --session-id "$SID" --allowedTools 'Bash(sleep:*),Bash(echo:*)' 2>&1) ||
  fail "claude did not start in herdr's pane $PANE: $out"

turn
wait_for 20 "(a) record" rec_is running "$(qs_addr "$A")" "$(qs_addr "$B")" ||
  fail "(a) the turn should record windows A and B: $(brief)"
ok "(a) the turn records both windows: $(brief)"
expect_pills 10 "$X" running "$N" running "(a) both pills white while the turn runs"
wait_for 90 "(a) turn ended" rec_is done "$(qs_addr "$A")" "$(qs_addr "$B")" ||
  fail "(a) the turn should end done on windows A and B: $(brief)"
expect_pills 5 "$X" done "$N" done "(a) both pills green once the turn ended"

# --- (b) window A closes, B alone shows the session --------------------------
CPID=$(record "$SID" | jq -r .pid)
close_window "$A"
wait_for 5 "window A closed" client_gone "$A" || fail "window A did not close"
wait_for 5 "server moved" server_moved || fail "(b) herdr's server still runs under window A's herdr client $ACLIENT"
kill -0 "$SRV" 2>/dev/null || fail "(b) herdr's server ended with window A"
kill -0 "$CPID" 2>/dev/null || fail "(b) the claude session ($CPID) ended with window A"
ok "(b) window A closed: herdr's server now runs under $(cat "/proc/$(ppid_of "$SRV")/comm" 2>/dev/null), the session lives on"
expect_pills 3 "$X" none "$N" done "(b) with window A gone its pill shows no dot"
turn
wait_for 20 "(b) record" rec_is running "$(qs_addr "$B")" ||
  fail "(b) the next turn should record window B alone: $(brief)"
ok "(b) the next turn records window B alone: $(brief)"
expect_pills 10 "$N" running "$X" none "(b) pill $N white while the turn runs"
wait_for 90 "(b) turn ended" rec_is done "$(qs_addr "$B")" || fail "(b) the turn should end done on window B: $(brief)"
expect_pills 5 "$N" done "$X" none "(b) pill $N green once the turn ended"

# --- (c) /exit ---------------------------------------------------------------
hd pane send-text "$PANE" "/exit" >/dev/null || fail "herdr could not type /exit"
sleep 0.5 # the TUI opens its command menu before Enter runs it
hd pane send-keys "$PANE" enter >/dev/null || fail "herdr could not press Enter"
wait_for 20 "record gone" no_record "$SID" || fail "(c) the record is still there after /exit: $(brief)"
ok "(c) /exit: record gone after ${WAITED_MS} ms"
expect_pills 3 "$N" none "$X" none "(c) no dot once the session ended"

echo "PASS: tests/herdr.sh"
