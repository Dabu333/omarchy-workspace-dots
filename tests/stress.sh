#!/bin/bash
# Several sessions hammering the state file at once.
#
# Three fake sessions each send thirty crafted hook events from their own
# background loop, interleaved, into a scratch XDG_STATE_HOME, while a reader
# checks the file every few milliseconds. The compositor is a fake `hyprctl`
# on PATH that counts its calls and answers with one window owned by this
# script, so the helper resolves every event to the same window and the test
# runs from any terminal. Asserts: the reader never sees invalid JSON, the
# final records are exactly the expected three, the compositor was asked
# only when a record actually changed (the fast path), no temp files remain,
# and locking creates no file anywhere. Prints the wall time of the
# ninety events as the performance baseline. Exit 0 when everything holds.
#
#   WSDOTS_HELPER=~/.config/omarchy/plugins/dabu333.workspace-dots/bin/omarchy-agent-alert tests/stress.sh   # test the installed copy
set -u
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
claude_host "$@"
need jq flock sha1sum
[ -x "$WSDOTS_HELPER" ] || fail "helper not found: $WSDOTS_HELPER"
HELPER=$(readlink -f "$WSDOTS_HELPER")

scratch_state
FAKE=$(mktemp -d "${TMPDIR:-/tmp}/wsdots-fake.XXXXXX")
cleanup() { scratch_state_cleanup; rm -rf "$FAKE"; }
trap cleanup EXIT
# A runtime dir of its own, to show that the helper leaves it empty.
export XDG_RUNTIME_DIR="$FAKE/run"; mkdir -p "$XDG_RUNTIME_DIR"

# The fake compositor: every call appends one byte to a counter file.
COUNT="$FAKE/hyprctl.calls"; : >"$COUNT"
cat >"$FAKE/hyprctl" <<FAKE
#!/bin/bash
printf . >>'$COUNT'
printf '[{"pid":$$,"workspace":{"id":2},"address":"0xabc"}]\n'
FAKE
chmod +x "$FAKE/hyprctl"
export PATH="$FAKE:$PATH"
unset AGENT_ALERT_CLIENT_MAP
hyprctl_calls() { stat -c %s "$COUNT"; }

X='{"tool_name":"Read","tool_input":{"file_path":"/tmp/wsdots-ask/a.txt"},"tool_use_id":"toolu_x"}'
Z='{"tool_name":"Bash","tool_input":{"command":"ls"},"tool_use_id":"toolu_z"}'
fp() { printf '%s\n' "$(jq -c '[.tool_name, .tool_input]' <<<"$1")" | sha1sum | cut -c1-16; }
FPX=$(fp "$X")

# emit <sid> <subcommand> <event> [json] [sub]
emit() {
  local sid=$1 sub=$2 event=$3 json=${4:-{\}} agent=${5:-}
  jq -c --arg s "$sid" --arg e "$event" --arg a "$agent" \
    '. + {session_id: $s, hook_event_name: $e} | if $a != "" then . + {agent_id: $a, agent_type: "general-purpose"} else . end' <<<"$json" |
    "$HELPER" "$sub"
}

# One session's thirty events: three turns of ten. A turn is prompt, two
# tool round trips, a permission prompt that is answered, one more round
# trip and Stop. The last turn ends as $2 asks: done (Stop), error
# (StopFailure) or input (the prompt stays open while a subagent works).
# Record changes per turn: 4, so 12 compositor queries per session; the
# "input" ending's last turn changes the record twice (prompt, permission
# prompt): the subagent's events and the repeated PermissionRequest leave
# the open prompt as it is and stop at the fast path. 12 + 10 + 12 = 34.
session() {
  local sid=$1 ending=$2 turn
  for turn in 1 2 3; do
    emit "$sid" running UserPromptSubmit
    emit "$sid" running PreToolUse "$Z"; emit "$sid" running PostToolUse "$Z"
    emit "$sid" running PreToolUse "$Z"; emit "$sid" running PostToolUse "$Z"
    emit "$sid" input PermissionRequest "$X"
    if [ "$turn" = 3 ] && [ "$ending" = input ]; then
      emit "$sid" running PostToolUse "$Z" '{}' agent-1
      emit "$sid" running PreToolUse "$Z" '{}' agent-1
      emit "$sid" input PermissionRequest "$X"
      emit "$sid" input PermissionRequest "$X"
      continue
    fi
    emit "$sid" running PostToolUse "$X"
    emit "$sid" running PreToolUse "$Z"; emit "$sid" running PostToolUse "$Z"
    if [ "$turn" = 3 ] && [ "$ending" = error ]; then
      emit "$sid" error StopFailure
    else
      emit "$sid" done Stop
    fi
  done
}

# The reader: every 5 ms, is the file (when present) valid JSON of our shape?
READS="$FAKE/reads"; BAD="$FAKE/bad"; STOP="$FAKE/stop"
reader() {
  local n=0 bad=0 text
  while [ ! -e "$STOP" ]; do
    if text=$(cat "$WSDOTS_STATE" 2>/dev/null) && [ -n "$text" ]; then
      n=$((n + 1))
      jq -e 'type == "object" and (.sessions | type == "object")' <<<"$text" >/dev/null 2>&1 ||
        { bad=$((bad + 1)); printf '%s\n' "$text" >>"$FAKE/torn"; }
    fi
    sleep 0.005
  done
  echo "$n" >"$READS"; echo "$bad" >"$BAD"
}

reader &
RPID=$!
start=$(date +%s%N)
session stress-a done &
session stress-b input &
session stress-c error &
wait %2 %3 %4 2>/dev/null || wait
end=$(date +%s%N)
sleep 0.05
: >"$STOP"
wait "$RPID"
WALL=$(((end - start) / 1000000))

echo "baseline: 3 sessions x 30 events in ${WALL} ms ($(hyprctl_calls) compositor queries, $(cat "$READS") reads, load $(cut -d' ' -f1 /proc/loadavg))"

# 1. never torn
[ "$(cat "$BAD")" = 0 ] || fail "the reader saw $(cat "$BAD") invalid file(s) in $(cat "$READS") reads; first: $(head -c 200 "$FAKE/torn")"
[ "$(cat "$READS")" -gt 0 ] || fail "the reader never saw the file"
ok "reader: $(cat "$READS") reads, none torn"

# 2. final states
final=$(jq -c '.sessions | to_entries | map({key, state: .value.state, open: [.value.open[]? | {by, tool}], win: .value.win}) | sort_by(.key)' "$WSDOTS_STATE")
want=$(jq -c --arg fp "$FPX" -n '[
  {key: "claude:stress-a", state: "done", open: [], win: ["abc"]},
  {key: "claude:stress-b", state: "input", open: [{by: "", tool: $fp}], win: ["abc"]},
  {key: "claude:stress-c", state: "error", open: [], win: ["abc"]}]')
[ "$final" = "$want" ] || fail "final records: $final (wanted $want)"
ok "final records: a done, b input, c error, all on one window"

# 3. fast path: only record changes reached the compositor
calls=$(hyprctl_calls)
[ "$calls" = 34 ] || fail "$calls compositor queries for 90 events (expected 34: only the events that change a record)"
ok "compositor asked $calls times for 90 events"

# 4. housekeeping
[ -z "$(ls "$XDG_STATE_HOME"/omarchy/.agent-alerts.* 2>/dev/null)" ] || fail "temp files left behind: $(ls "$XDG_STATE_HOME"/omarchy/.agent-alerts.*)"
[ -z "$(find "$XDG_STATE_HOME" -name '*lock*' 2>/dev/null)" ] || fail "a lock file inside the state directory: $(find "$XDG_STATE_HOME" -name '*lock*')"
# The lock is a flock on the state directory itself: no file, here or in /tmp
# (-newer: a file another user planted before this run is not ours to judge).
made=$(find "$XDG_RUNTIME_DIR" /tmp -maxdepth 1 -name 'omarchy-agent-alert*' -newer "$COUNT" 2>/dev/null)
[ -z "$made" ] || fail "the helper created a lock file: $made"
ok "no temp files; no lock file in the state directory, the runtime directory or /tmp"

echo "PASS: tests/stress.sh (${WALL} ms)"
