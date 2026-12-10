# shellcheck shell=bash disable=SC2034  # a sourced library; the helper reads IN_HERDR and RESOLVED_*
# lib/herdr.sh — herdr support for omarchy-agent-alert. Sourced by the helper
# only when herdr may be involved (a "herdr" ancestor, or $HERDR_SOCKET_PATH
# set); a session without herdr never reads this file. Uses the helper's
# walk_up and its WALK_* results. The helper finds it relative to itself
# (../lib/herdr.sh).
#
# herdr is a client/server multiplexer: every pane is a child of "herdr
# server", which itself is a child of whichever terminal first launched it.
# The tree walk therefore always lands on that first terminal's workspace.
# The windows that actually show the pane are the attached herdr *clients*;
# find them through their unix-socket connections to the server and walk
# each one up to its terminal window.

# The windows showing the session, when it runs in a herdr pane. Call right
# after the helper's own `walk_up $$`, with its return status as $1. Sets
# IN_HERDR=1 for a session in herdr (herdr plays its own sound, see the
# helper's sound_on), and RESOLVED_WS / RESOLVED_WIN to the attached
# clients' windows; returns 0 when it set them, 1 when the helper should use
# its own walk.
herdr_resolve() {
  local walked=$1 server="" i pairs
  # A "herdr server" passed on the way up, below the window.
  for i in "${!WALK_PIDS[@]}"; do
    [ "${WALK_COMMS[$i]}" = herdr ] &&
      tr '\0' ' ' <"/proc/${WALK_PIDS[$i]}/cmdline" 2>/dev/null | grep -qw server &&
      { server=${WALK_PIDS[$i]}; break; }
  done
  # Neither a herdr server nor a window on the way up (walk_up returned 1):
  # look the server up by the socket herdr names in its panes' environment.
  # Not once the walk met a window: every process started from a herdr pane
  # inherits $HERDR_SOCKET_PATH, a terminal started there included, and a
  # session in that terminal is not in herdr.
  if [ -z "$server" ] && [ "$walked" = 1 ] && [ -n "${HERDR_SOCKET_PATH:-}" ] && command -v ss >/dev/null 2>&1; then
    server=$(ss -xlpH 2>/dev/null | awk -v p="$HERDR_SOCKET_PATH" '$5 == p' |
      grep -o 'pid=[0-9]*' | head -1 | cut -d= -f2)
  fi
  [ -n "$server" ] || return 1
  IN_HERDR=1
  pairs=$(herdr_client_windows "$server")
  [ -n "$pairs" ] || return 1
  RESOLVED_WS=$(awk '{ print $1 }' <<<"$pairs" | sort -un)
  RESOLVED_WIN=$(awk '{ print $2 }' <<<"$pairs" | sort -u)
  return 0
}

# The windows of the herdr clients attached to server $1: "ws addr" pairs,
# one per line.
herdr_client_windows() {
  local server=$1 ss_out inodes peers pid w
  command -v ss >/dev/null 2>&1 || return 1
  ss_out=$(ss -xpH 2>/dev/null) || return 1
  # ss -x columns: Netid State Recv-Q Send-Q LocalPath LocalInode PeerPath PeerInode users:(...)
  inodes=$(awk -v s="pid=$server," '$9 ~ s { print $6 }' <<<"$ss_out")
  [ -n "$inodes" ] || return 1
  peers=$(awk -v s="pid=$server," -v inodes="$inodes" '
    BEGIN { n = split(inodes, a, "\n"); for (i = 1; i <= n; i++) want[a[i]] = 1 }
    ($8 in want) && $9 !~ s {
      while (match($9, /pid=[0-9]+/)) {
        print substr($9, RSTART + 4, RLENGTH - 4)
        $9 = substr($9, RSTART + RLENGTH)
      }
    }' <<<"$ss_out" | sort -u)
  [ -n "$peers" ] || return 1
  for pid in $peers; do
    [ "$(cat "/proc/$pid/comm" 2>/dev/null)" = "herdr" ] || continue
    walk_up "$pid" && [ -n "$WALK_WS" ] || continue
    for w in $WALK_WIN; do echo "$WALK_WS $w"; done
  done | sort -u
}
