#!/bin/bash
# Helper state machine, exercised with crafted hook payloads.
#
# Runs against a scratch XDG_STATE_HOME, so the real bar never sees a thing.
# Window resolution goes through the helper's AGENT_ALERT_CLIENT_MAP seam
# (lines "pid ws addr"): the map lists this shell, which the helper reaches
# by walking up its own process tree, so the test runs from any terminal.
# "Not fresh" records are produced by ageing the stored timestamp, never by
# sleeping. Sound goes to a fake player (a stub paplay, first on PATH) that
# logs the file it was handed; the speakers stay silent. Exit 0 when every assertion
# holds, 1 with the first failure.
#
#   WSDOTS_HELPER=~/.config/omarchy/plugins/dabu333.workspace-dots/bin/omarchy-agent-alert tests/helper.sh   # test the installed copy
set -u
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
claude_host "$@"
need jq sha1sum
[ -x "$WSDOTS_HELPER" ] || fail "helper not found: $WSDOTS_HELPER"

scratch_state
HD=""; HSRV=""; HCLI="" # the fake herdr of case 12b
HOSTD=$(mktemp -d "${TMPDIR:-/tmp}/wsdots-hosts.XXXXXX") # the hosts of `under`
cleanup() {
  rm -rf "$HOSTD"
  [ -z "$HSRV" ] || kill "$HSRV" 2>/dev/null
  [ -z "$HCLI" ] || kill "$HCLI" 2>/dev/null
  [ -z "$HD" ] || rm -rf "$HD"
  scratch_state_cleanup
}
trap cleanup EXIT
export AGENT_ALERT_CLIENT_MAP="$$ 2 abc"
S=unit-test

# hook <subcommand> <json-payload>  (session_id is added)
hook() {
  local sub=$1 json=$2 rc
  jq -c --arg s "$S" '. + {session_id: $s}' <<<"$json" | "$WSDOTS_HELPER" "$sub"
  rc=$?
  [ "$rc" -eq 0 ] || fail "helper exited $rc for '$sub' $json"
}
fp() { printf '%s\n' "$(jq -c '[.tool_name, .tool_input]' <<<"$1")" | sha1sum | cut -c1-16; }

# Sound (cases 12b and 14b). lib.sh mutes the helper; `loud <command...>` runs
# a command with the sound on, the repo's sounds and the fake player: a stub
# paplay in a folder put first on PATH (paplay is the first player the helper
# tries), which logs the name of the file it was handed (after $SND_SLEEP
# seconds) and exits 0, so no real player is tried after it.
SOUNDS="$(cd "$WSDOTS_TESTS_DIR/.." && pwd)/assets/sounds"
SND_LOG="$XDG_STATE_HOME/player.log"
SND_BIN="$XDG_STATE_HOME/players"
mkdir -p "$SND_BIN"
cat >"$SND_BIN/paplay" <<PLAYER
#!/bin/bash
sleep "\${SND_SLEEP:-0}"
printf '%s\n' "\${1##*/}" >>'$SND_LOG'
PLAYER
chmod +x "$SND_BIN/paplay"
loud() { AGENT_ALERT_SOUND='' PATH="$SND_BIN:$PATH" AGENT_ALERT_SOUND_DIR=$SOUNDS "$@"; }
heard() { # heard <file>|"" <what>: the one file the player was handed since the last call, or none
  local got
  [ -z "$1" ] || wait_for 5 "$2" test -s "$SND_LOG" || true
  sleep 0.3 # time for a player that should not have run to show up
  got=$(paste -sd' ' "$SND_LOG" 2>/dev/null)
  : >"$SND_LOG"
  [ "$got" = "$1" ] || fail "$2: expected the player to get '${1:-nothing}', got '${got:-nothing}'"
  ok "$2 -> ${1:-silent}"
}
state_is() { [ "$(jq -r .state <<<"$(record "$S")")" = "$1" ]; }

# Process chains. `under <host>... -- <command>` runs <command> (the helper)
# detached from this test (setsid: none of its ancestors is above it), as
# the child of a chain of hosts, outermost first. A host is bash run under
# the name <host> (a symlink; a name with a slash is a path below $HOSTD, so
# argv0 holds it), so its process name (comm) is the last part of <host>.
# The payload is $HOSTD/payload; the innermost host leaves its pid in
# $HOSTD/pid and the command's exit code in $HOSTD/done. The client map
# is UNDER_MAP; without one the outermost host owns window abc on
# workspace 2.
cat >"$HOSTD/run.sh" <<'RUN'
d=$1; shift
[ -n "${AGENT_ALERT_CLIENT_MAP:-}" ] || export AGENT_ALERT_CLIENT_MAP="$$ 2 abc"
if [ "$1" != -- ]; then "$d/$1" "$d/run.sh" "$d" "${@:2}"; exit 0; fi
shift
echo $$ >"$d/pid"
"$@" <"$d/payload"
echo $? >"$d/done"
RUN
under() {
  local h
  for h in "$@"; do
    [ "$h" != -- ] || break
    mkdir -p "$HOSTD/$(dirname "$h")" && ln -sfn "$BASH" "$HOSTD/$h"
  done
  rm -f "$HOSTD/pid" "$HOSTD/done"
  AGENT_ALERT_CLIENT_MAP=${UNDER_MAP:-} setsid -f "$HOSTD/$1" "$HOSTD/run.sh" "$HOSTD" "${@:2}" </dev/null >/dev/null 2>&1
  wait_for 5 "the command under $*" test -s "$HOSTD/done" || fail "the command under $* did not finish within 5 s"
  HOSTPID=$(cat "$HOSTD/pid")
}

# Tool payloads. X is the prompted tool, Y a sibling, Q a question. QA is Q
# answered: Claude Code adds answers and annotations to tool_input before the
# tool runs, so PostToolUse carries QA (captured with Claude Code 2.1.284).
X='{"tool_name":"Read","tool_input":{"file_path":"/tmp/wsdots-ask/a.txt"},"tool_use_id":"toolu_x"}'
Y='{"tool_name":"Grep","tool_input":{"pattern":"x","path":"/tmp/wsdots-free"},"tool_use_id":"toolu_y"}'
Z='{"tool_name":"Bash","tool_input":{"command":"ls"},"tool_use_id":"toolu_z"}'
Q='{"tool_name":"AskUserQuestion","tool_input":{"questions":[{"question":"Which?","header":"Colour","options":[{"label":"Red","description":"red"},{"label":"Blue","description":"blue"}],"multiSelect":false}]},"tool_use_id":"toolu_q"}'
QA=$(jq -c '.tool_input += {answers: {"Which?": "Red"}, annotations: {}}' <<<"$Q")
ev() { jq -c --arg e "$1" '. + {hook_event_name: $e}' <<<"${2:-{\}}"; }          # ev <event> [json]
sub() { jq -c '. + {agent_id: "agent-1", agent_type: "general-purpose"}' <<<"$1"; }   # mark as subagent

# words in jq's sort order, space separated (the order of `open` is not part of the contract)
sorted() { jq -rn --arg w "$1" '$w | split(" ") | map(select(. != "")) | sort | join(" ")'; }
expect() { # expect <state> [tools] <what>   tools: fingerprints of the open prompts, any order
  local state=$1 tool="" what
  if [ $# -eq 3 ]; then tool=$2; what=$3; else what=$2; fi
  local rec
  rec=$(record "$S")
  [ -n "$rec" ] || fail "$what: no record"
  [ "$(jq -r .state <<<"$rec")" = "$state" ] || fail "$what: expected state $state, got $rec"
  if [ $# -eq 3 ]; then
    [ "$(jq -r '[.open[]?.tool] | sort | join(" ")' <<<"$rec")" = "$(sorted "$tool")" ] ||
      fail "$what: expected open prompts '$tool', got $rec"
  fi
  ok "$what -> $state${tool:+/$tool}"
}
expect_open() { # expect_open "<by>:<fp> ..." <what>   the open prompts and who asked ("" = main thread)
  local rec
  rec=$(record "$S")
  [ "$(jq -r '[.open[]? | "\(.by):\(.tool)"] | sort | join(" ")' <<<"$rec")" = "$(sorted "$1")" ] ||
    fail "$2: expected open prompts '$1', got $rec"
  ok "$2 -> open [$1]"
}
expect_gone() { no_record "$S" || fail "$1: record should be gone: $(record "$S")"; ok "$1 -> gone"; }
reset() { rm -f "$WSDOTS_STATE"; }

# 1. prompt submit; the fast path: the same state again leaves the file alone
hook running "$(ev UserPromptSubmit)"
expect running "" "UserPromptSubmit"
[ "$(jq -c '.sessions[.sessions|keys[0]] | [.ws, .win]' "$WSDOTS_STATE")" = '[[2],["abc"]]' ] || fail "seam resolve: $(record "$S")"
m1=$(file_mtime "$WSDOTS_STATE")
hook running "$(ev UserPromptSubmit)"
hook running "$(ev PreToolUse "$Z")"
hook running "$(ev PostToolUse "$Z")"
[ "$(file_mtime "$WSDOTS_STATE")" = "$m1" ] || fail "repeating the stored state rewrote the file"
expect running "" "the same state three more times (mtime unchanged)"

# 2. the batch race: PermissionRequest(X), sibling Y runs, subagent ends X, main ends X
hook input "$(ev PermissionRequest "$X")"
expect input "$(fp "$X")" "PermissionRequest(X)"
hook running "$(ev PreToolUse "$Y")"
expect input "$(fp "$X")" "main PreToolUse(Y) while fresh input"
hook running "$(ev PostToolUse "$Y")"
expect input "$(fp "$X")" "main PostToolUse(Y) with other fingerprint"
hook running "$(sub "$(ev PostToolUse "$X")")"
expect input "$(fp "$X")" "subagent PostToolUse(X)"
hook running "$(sub "$(ev PreToolUse "$Z")")"
expect input "$(fp "$X")" "subagent PreToolUse(Z)"
m1=$(file_mtime "$WSDOTS_STATE")
hook running "$(ev PostToolUse "$Y")"
[ "$(file_mtime "$WSDOTS_STATE")" = "$m1" ] || fail "a kept decision rewrote the file"
ok "kept decisions leave the file untouched"
hook running "$(ev PostToolUse "$X")"
expect running "" "main PostToolUse(X) matching fingerprint"

# 3. PostToolUseFailure clears like PostToolUse
hook input "$(ev PermissionRequest "$X")"
expect input "$(fp "$X")" "PermissionRequest(X) again"
hook running "$(ev PostToolUseFailure "$Y")"
expect input "$(fp "$X")" "PostToolUseFailure(Y) keeps input"
hook running "$(ev PostToolUseFailure "$X")"
expect running "" "PostToolUseFailure(X) clears input"

# 4. Notification without fingerprint (elicitation), on a record that is not fresh
age "$S" 5
hook input "$(ev Notification '{"notification_type":"elicitation_dialog"}')"
expect input "" "elicitation_dialog on an old running record"
hook running "$(sub "$(ev PostToolUse "$Y")")"
expect input "" "subagent PostToolUse never downgrades input"
hook running "$(ev PostToolUse "$Y")"
expect running "" "main PostToolUse clears an unfingerprinted input"

# 5. AskUserQuestion round trip; a subagent's AskUserQuestion is an ordinary tool
hook running "$(ev PreToolUse "$Q")"
expect input "$(fp "$Q")" "PreToolUse AskUserQuestion"
hook input "$(ev PermissionRequest "$Q")"
expect input "$(fp "$Q")" "PermissionRequest AskUserQuestion"
hook running "$(ev PostToolUse "$QA")"
expect running "" "PostToolUse AskUserQuestion answered (answers in tool_input)"
hook running "$(ev PreToolUse "$Q")"
hook input "$(ev PermissionRequest "$X")"
hook running "$(ev PostToolUse "$QA")"
expect input "$(fp "$X")" "answered question keeps input for a prompt opened after it"
hook running "$(ev PostToolUse "$X")"
expect running "" "PostToolUse(X) then clears"
hook running "$(sub "$(ev PreToolUse "$Q")")"
expect running "" "subagent AskUserQuestion is not a prompt"
hook running "$(ev PreToolUse '{"tool_name":"ExitPlanMode","tool_input":{},"tool_use_id":"toolu_p"}')"
expect input "$(fp '{"tool_name":"ExitPlanMode","tool_input":{}}')" "PreToolUse ExitPlanMode"
hook running "$(ev PostToolUse '{"tool_name":"ExitPlanMode","tool_input":{},"tool_use_id":"toolu_p"}')"
expect running "" "plan approved"

# 6. deny with a message: Claude's next tool comes >= 2 s after the prompt opened
hook input "$(ev PermissionRequest "$X")"
age "$S" 5
hook running "$(ev PreToolUse "$Z")"
expect running "" "main PreToolUse on an old input (dialog resolved)"

# 7. the 6-second-late notification cannot re-open a prompt that was just answered
m1=$(file_mtime "$WSDOTS_STATE")
hook input "$(ev Notification '{"notification_type":"permission_prompt"}')"
expect running "" "permission_prompt on a fresh record is ignored"
[ "$(file_mtime "$WSDOTS_STATE")" = "$m1" ] || fail "ignored notification rewrote the file"
age "$S" 5
hook input "$(ev Notification '{"notification_type":"permission_prompt"}')"
expect input "" "permission_prompt on an old record"
hook input "$(ev Notification '{"notification_type":"auth_success"}')"
expect input "" "unwanted notification type is a no-op"
# The type is one exact word of the list, never a pattern.
reset
hook running "$(ev UserPromptSubmit)"
age "$S" 5
for t in 'permission.prompt' 'permission_.*' 'prompt' 'permission_prompt agent_needs_input'; do
  hook input "$(ev Notification "$(jq -nc --arg t "$t" '{notification_type: $t}')")"
  state_is running || fail "notification_type '$t' was taken for a wanted one"
done
ok "a notification_type that only matches as a pattern or substring is a no-op"

# 8. idle_prompt corrects running/input to done and leaves done alone
age "$S" 5
hook input "$(ev Notification '{"notification_type":"idle_prompt"}')"
expect done "" "idle_prompt on an old input"
at1=$(jq -r .at <<<"$(record "$S")"); m1=$(file_mtime "$WSDOTS_STATE")
age "$S" 5
hook input "$(ev Notification '{"notification_type":"idle_prompt"}')"
expect done "" "idle_prompt on done"
[ "$(jq -r .at <<<"$(record "$S")")" = "$((at1 - 5))" ] || fail "idle_prompt on done changed at"
ok "idle_prompt on done leaves at untouched"
hook running "$(ev UserPromptSubmit)"
hook input "$(ev Notification '{"notification_type":"idle_prompt"}')"
expect running "" "idle_prompt on a fresh running record is ignored"
age "$S" 5
hook input "$(ev Notification '{"notification_type":"idle_prompt"}')"
expect done "" "idle_prompt on an old running record"
reset
hook input "$(ev Notification '{"notification_type":"idle_prompt"}')"
expect_gone "idle_prompt with no record"

# 9. Stop / StopFailure
hook running "$(ev UserPromptSubmit)"
hook done "$(ev Stop '{"stop_hook_active":true}')"
expect running "" "Stop with stop_hook_active is ignored"
hook done "$(ev Stop)"
expect done "" "Stop"
hook error "$(ev StopFailure '{"error":"rate_limit"}')"
expect error "" "StopFailure"

# 9b. background tasks: Stop lists what the turn left running
# (background_tasks; subagents and shells both count). While anything runs
# the session is working: white, kept through other writes, and idle_prompt
# (sent 60 s after that Stop even while they run) must not turn it green
BA='{"id":"a1","type":"subagent","status":"running","description":"Agent A","agent_type":"general-purpose"}'
BB='{"id":"a2","type":"subagent","status":"running","description":"Agent B","agent_type":"general-purpose"}'
BS='{"id":"b1","type":"shell","status":"running","description":"Wait 300 seconds","command":"sleep 300","agent_type":null}'
stop_bg() { jq -nc '{stop_hook_active: false, background_tasks: $ARGS.positional}' --jsonargs "$@"; }   # stop_bg [task...]
expect_bg() { # expect_bg <json> <what>
  local rec
  rec=$(record "$S")
  [ "$(jq -c .bg <<<"$rec")" = "$1" ] || fail "$2: expected bg $1, got $rec"
  ok "$2 -> bg $1"
}
reset
hook running "$(ev UserPromptSubmit)"
hook done "$(ev Stop "$(stop_bg "$BA" "$BB")")"
expect running "" "Stop while two background subagents run"
expect_bg '["a1","a2"]' "Stop on a running record stores the ids (past the fast path)"
age "$S" 60
hook input "$(ev Notification '{"notification_type":"idle_prompt"}')"
expect running "" "idle_prompt while they run"
"$WSDOTS_HELPER" clear --sid "claude:$S" --at "$(jq -r .at <<<"$(record "$S")")" </dev/null
expect running "" "the bar's acknowledgement while they run"
hook input "$(ev PermissionRequest "$X")"
hook running "$(ev UserPromptSubmit '{"prompt":"<task-notification>\n<task-id>a1</task-id>"}')"
expect_bg '["a1","a2"]' "writes other than Stop keep the ids"
hook done "$(ev Stop "$(stop_bg "$BB")")"
expect running "" "A's hand-back turn ends while B runs"
expect_bg '["a2"]' "the hand-back Stop replaces the ids"
age "$S" 60
hook input "$(ev Notification '{"notification_type":"idle_prompt"}')"
expect running "" "idle_prompt while B runs"
hook running "$(ev UserPromptSubmit '{"prompt":"<task-notification>\n<task-id>a2</task-id>"}')"
hook done "$(ev Stop "$(stop_bg)")"
expect done "" "the last hand-back turn ends"
expect_bg '[]' "nothing runs"
hook running "$(ev UserPromptSubmit)"
hook done "$(ev Stop "$(stop_bg "$BS")")"
expect running "" "Stop while a background shell runs"
expect_bg '["b1"]' "a shell counts"
hook done "$(ev Stop "$(stop_bg "$(jq -c '.status = "completed"' <<<"$BA")")")"
expect done "" "Stop listing only a task that no longer runs"
hook running "$(ev UserPromptSubmit)"
hook done "$(ev Stop '{"background_tasks":"garbage"}')"
expect done "" "Stop with a malformed background_tasks"

# 9c. prompts of background subagents. Every open prompt is an entry of
# `open` (by: the agent_id that asked, "" for the main thread; tool: fp; at:
# when it opened); the record is input while any is open. An entry closes
# only on its owner's own signals: its PostToolUse/PostToolUseFailure with
# that fingerprint (approved), its next PreToolUse >= 2 s after it asked
# (denied: no hook fires), its hand-back, a Stop that no longer lists it
# running; a prompt the user typed closes all. A hand-back prompt is not the
# user. A main-thread dialog is shown before an agent's that is already open
# (captured with Claude Code 2.1.284), so prompts close in any order.
as() { jq -c --arg a "$1" '. + {agent_id: $a, agent_type: "general-purpose"}' <<<"$2"; }   # as <agent_id> <json>
internal() { jq -c --arg a "$1" '. + {agent_id: $a}' <<<"$2"; }   # Claude Code's own agent: an agent_id, no agent_type
handback() { jq -nc --arg id "$1" '{prompt: ("<task-notification>\n<task-id>" + $id + "</task-id>\n<status>completed</status>\n</task-notification>")}'; }
A1='{"id":"agent-1","type":"subagent","status":"running","description":"B","agent_type":"general-purpose"}'
A2='{"id":"agent-2","type":"subagent","status":"running","description":"A","agent_type":"general-purpose"}'
FX=$(fp "$X") FY=$(fp "$Y")
reset
hook running "$(ev UserPromptSubmit)"
hook done "$(ev Stop "$(stop_bg "$A1" "$A2")")"
hook running "$(as agent-1 "$(ev PreToolUse "$X")")"
hook input "$(as agent-1 "$(ev PermissionRequest "$X")")"
expect input "$FX" "agent-1 asks for X"
expect_open "agent-1:$FX" "the prompt is agent-1's"
hook running "$(as agent-1 "$(ev PreToolUse "$Y")")"
expect input "agent-1's sibling PreToolUse within 2 s"
hook running "$(as agent-2 "$(ev PostToolUse "$Z")")"
hook running "$(ev UserPromptSubmit "$(handback agent-2)")"
expect input "agent-2 hands back while agent-1 waits"
age "$S" 5
hook input "$(ev Notification '{"notification_type":"permission_prompt"}')"
expect_open "agent-1:$FX" "aged 5 s, the permission_prompt keeps agent-1's prompt"
hook done "$(ev Stop "$(stop_bg "$A1")")"
expect input "the hand-back turn ends while agent-1 waits"
expect_bg '["agent-1"]' "that Stop still stores the new list"
m1=$(file_mtime "$WSDOTS_STATE")
hook running "$(internal fork-1 "$(ev PreToolUse "$Z")")"
hook running "$(as agent-3 "$(ev PostToolUse "$X")")"
hook running "$(ev PostToolUse "$Z")"
expect input "$FX" "Claude Code's own agent, another agent finishing the same X, the main thread"
[ "$(file_mtime "$WSDOTS_STATE")" = "$m1" ] || fail "other owners' events rewrote the file"
ok "other owners' events leave the file untouched"
hook running "$(as agent-1 "$(ev PostToolUse "$X")")"
expect running "" "agent-1's approved X finishes"

# denied: agent-1 carries on with another tool
hook input "$(as agent-1 "$(ev PermissionRequest "$X")")"
age "$S" 5
hook running "$(ev PreToolUse "$Z")"
hook running "$(as agent-2 "$(ev PreToolUse "$Z")")"
expect input "$FX" "PreToolUse of the main thread or another agent"
hook running "$(as agent-1 "$(ev PreToolUse "$Z")")"
expect running "" "agent-1's next PreToolUse >= 2 s after it asked (deny)"

# a main-thread dialog is shown before agent-1's and answered first
hook input "$(as agent-1 "$(ev PermissionRequest "$X")")"
hook running "$(ev PreToolUse "$Y")"
hook input "$(ev PermissionRequest "$Y")"
expect_open ":$FY agent-1:$FX" "the main thread asks while agent-1 waits"
hook running "$(ev PostToolUse "$Y")"
expect input "$FX" "the main thread's Y approved; agent-1's dialog is on screen now"
hook done "$(ev Stop "$(stop_bg "$A1")")"
expect input "$FX" "the main turn ends while agent-1 waits"
hook running "$(as agent-1 "$(ev PostToolUse "$X")")"
expect running "" "agent-1's X approved"

# two agents, answered in the other order; the same tool from two owners
hook input "$(as agent-1 "$(ev PermissionRequest "$X")")"
hook input "$(as agent-2 "$(ev PermissionRequest "$Y")")"
hook running "$(as agent-2 "$(ev PostToolUse "$Y")")"
expect_open "agent-1:$FX" "agent-2 answered before agent-1"
hook input "$(ev PermissionRequest "$X")"
expect_open ":$FX agent-1:$FX" "the main thread asks for the same X: a second prompt"
hook running "$(ev PostToolUse "$X")"
expect_open "agent-1:$FX" "the main thread's X finishes, agent-1's stays"
hook running "$(as agent-1 "$(ev PostToolUseFailure "$X")")"
expect running "" "agent-1's approved X fails: closed as well"

# the owner gone: its own hand-back, or a Stop that no longer lists it
hook input "$(as agent-1 "$(ev PermissionRequest "$X")")"
hook running "$(ev UserPromptSubmit "$(handback agent-1)")"
expect running "" "agent-1's own hand-back (it ended or was stopped)"
hook input "$(as agent-2 "$(ev PermissionRequest "$Y")")"
hook done "$(ev Stop "$(stop_bg "$A1")")"
expect running "" "a Stop that lists agent-1 but not agent-2"
expect_bg '["agent-1"]' "  and stores the new list"

# hand-backs that are not the user; a prompt the user typed
hook input "$(as agent-1 "$(ev PermissionRequest "$X")")"
hook running "$(ev UserPromptSubmit '{"prompt":"Another Claude session sent a message: <agent-message from=\"s2\">hi</agent-message>"}')"
expect input "$FX" "a message from another session"
hook input "$(ev PermissionRequest "$Y")"
hook running "$(ev UserPromptSubmit '{"prompt":"carry on"}')"
expect running "" "a prompt the user typed closes every prompt"

# no background list: idle_prompt closes only the main thread's prompt (Esc)
reset
hook input "$(as agent-1 "$(ev PermissionRequest "$X")")"
hook input "$(ev PermissionRequest "$Y")"
age "$S" 70
hook input "$(ev Notification '{"notification_type":"idle_prompt"}')"
expect input "$FX" "idle_prompt keeps agent-1's prompt"
hook running "$(ev PostCompact '{"trigger":"auto"}')"
expect input "$FX" "an auto-compact keeps it"
hook error "$(ev StopFailure '{"error":"rate_limit"}')"
expect input "$FX" "a failed main turn keeps it (yellow outranks red)"

# a record written before `open` existed: its tool is one main-thread prompt
reset
mkdir -p "$(dirname "$WSDOTS_STATE")"
jq -nc --arg s "$S" --arg fp "$FX" --argjson at "$(date +%s)" \
  '{sessions: {($s): {state: "input", at: $at, pid: null, ws: [2], win: ["abc"], tool: $fp, bg: []}}}' >"$WSDOTS_STATE"
hook running "$(as agent-1 "$(ev PostToolUse "$X")")"
expect_open ":$FX" "an old input record, a subagent's PostToolUse(X)"
hook running "$(ev PostToolUse "$X")"
expect running "" "an old input record, the main thread's PostToolUse(X)"

# 9d. Claude Code's own agents. The prompt suggestion is a fork Claude Code
# starts right after a main-thread Stop; its payloads carry an agent_id but
# no agent_type (a subagent's carry both), and every tool it tries is
# denied, so only its PreToolUse fires (captured with Claude Code 2.1.284).
# Such an agent never turns a finished, failed or acknowledged session white
# again; on a running or input record it acts like any agent.
reset
hook running "$(ev UserPromptSubmit)"
hook done "$(ev Stop "$(stop_bg)")"
m1=$(file_mtime "$WSDOTS_STATE")
hook running "$(internal fork-1 "$(ev PreToolUse "$Z")")"
expect done "" "the prompt suggestion's PreToolUse after the last Stop"
hook running "$(internal fork-1 "$(ev PostToolUse "$Z")")"
hook running "$(internal fork-1 "$(ev PostToolUseFailure "$Z")")"
expect done "" "  its PostToolUse and PostToolUseFailure"
hook running "$(jq -c '. + {agent_type: ""}' <<<"$(internal fork-1 "$(ev PreToolUse "$Z")")")"
expect done "" "  with an empty agent_type"
[ "$(file_mtime "$WSDOTS_STATE")" = "$m1" ] || fail "Claude Code's own agent rewrote a done record"
ok "  the done record is untouched"
hook error "$(ev StopFailure '{"error":"rate_limit"}')"
hook running "$(internal fork-1 "$(ev PreToolUse "$Z")")"
expect error "" "  after a failed turn"
"$WSDOTS_HELPER" clear --sid "claude:$S" --at "$(jq -r .at <<<"$(record "$S")")" </dev/null
hook running "$(internal fork-1 "$(ev PreToolUse "$Z")")"
expect_gone "  after the bar acknowledged the record"
# the same events from a subagent or the main thread are still work: an
# agent no Stop listed (Esc ended the turn that launched it), a Stop hook
# that keeps the turn going
hook running "$(ev UserPromptSubmit)"
hook done "$(ev Stop "$(stop_bg)")"
hook running "$(as agent-1 "$(ev PreToolUse "$Z")")"
expect running "" "a subagent's PreToolUse on a done record"
hook done "$(ev Stop "$(stop_bg)")"
hook running "$(ev PreToolUse "$Z")"
expect running "" "the main thread's PreToolUse on a done record"
# on a running or input record, like any agent
hook running "$(internal fork-1 "$(ev PreToolUse "$Z")")"
expect running "" "Claude Code's own agent on a running record"
hook input "$(internal fork-1 "$(ev PermissionRequest "$X")")"
expect_open "fork-1:$FX" "its dialog (none captured) is a prompt like any other"
hook running "$(internal fork-1 "$(ev PostToolUse "$X")")"
expect running "" "  and closes on its own PostToolUse"

# 10. PostCompact
hook running "$(ev PostCompact '{"trigger":"auto"}')"
expect running "" "PostCompact auto"
hook running "$(ev PostCompact '{"trigger":"manual"}')"
expect_gone "PostCompact manual"

# 11. a second PermissionRequest opens a second prompt; each closes on its
# own, in whichever order the dialogs are answered
hook input "$(ev PermissionRequest "$X")"
hook input "$(ev PermissionRequest "$Y")"
expect input "$(fp "$X") $(fp "$Y")" "second PermissionRequest(Y): both open"
hook running "$(ev PostToolUse "$X")"
expect input "$(fp "$Y")" "PostToolUse(X) keeps input for Y"
hook running "$(ev PostToolUse "$Y")"
expect running "" "PostToolUse(Y) clears"
hook input "$(ev PermissionRequest "$X")"
hook input "$(ev PermissionRequest "$Y")"
hook running "$(ev PostToolUse "$Y")"
expect input "$(fp "$X")" "Y answered first keeps input for X"
hook running "$(ev PostToolUse "$X")"
expect running "" "then X clears"
hook clear "$(ev SessionEnd)"
expect_gone "SessionEnd"

# 11b. the bar's acknowledgement: clear --sid K --at T deletes exactly that record
hook running "$(ev UserPromptSubmit)"
hook done "$(ev Stop)"
at1=$(jq -r .at <<<"$(record "$S")")
"$WSDOTS_HELPER" clear --sid "claude:$S" --at "$((at1 - 1))" </dev/null
expect done "" "clear --sid with another at keeps the record"
"$WSDOTS_HELPER" clear --sid claude:other-session --at "$at1" </dev/null
expect done "" "clear --sid of another session keeps the record"
hook running "$(ev UserPromptSubmit)"
"$WSDOTS_HELPER" clear --sid "claude:$S" --at "$(jq -r .at <<<"$(record "$S")")" </dev/null
expect running "" "clear --sid never deletes a running record"
hook input "$(ev PermissionRequest "$X")"
"$WSDOTS_HELPER" clear --sid "claude:$S" --at "$(jq -r .at <<<"$(record "$S")")" </dev/null
expect input "$(fp "$X")" "clear --sid never deletes an input record"
hook done "$(ev Stop)"
"$WSDOTS_HELPER" clear --sid "claude:$S" --at "$(jq -r .at <<<"$(record "$S")")" </dev/null
expect_gone "clear --sid --at on the matching done record"
hook error "$(ev StopFailure)"
"$WSDOTS_HELPER" clear --sid "claude:$S" --at "$(jq -r .at <<<"$(record "$S")")" </dev/null
expect_gone "clear --sid --at on the matching error record"
hook done "$(ev Stop)"
"$WSDOTS_HELPER" clear --sid "claude:$S" --at "x$(jq -r .at <<<"$(record "$S")")" </dev/null
expect done "" "clear --sid with a malformed at is a no-op"
"$WSDOTS_HELPER" clear --sid "$S" </dev/null
expect done "" "clear --sid without --at is a no-op (no session id on stdin)"
reset

# 12. multi-window resolve (bug 12)
AGENT_ALERT_CLIENT_MAP=$'9999999 1 zzz\n'"$$ 2 a"$'\n'"$$ 2 b" hook running "$(ev UserPromptSubmit)"
[ "$(jq -c '[.ws, .win]' <<<"$(record "$S")")" = '[[2],["a","b"]]' ] || fail "two windows on one workspace: $(record "$S")"
ok "two windows on one workspace -> ws [2], win [a,b]"
reset
AGENT_ALERT_CLIENT_MAP="$$ 2 a"$'\n'"$$ 3 b" hook running "$(ev UserPromptSubmit)"
expect_gone "two windows on different workspaces -> no record"

# 12b. herdr's socket. herdr sets $HERDR_SOCKET_PATH in its panes, and every
# process started from a pane inherits it, a terminal started there included.
# The helper looks the server up by it only when the walk meets neither a
# herdr server nor a window. A fake herdr (python3 under the name herdr)
# listens on a socket; a fake herdr client, window hhh on workspace 7, is
# attached to it.
if command -v python3 >/dev/null 2>&1 && command -v ss >/dev/null 2>&1 && command -v setsid >/dev/null 2>&1; then
  HD=$(mktemp -d "${TMPDIR:-/tmp}/wsdots-herdr.XXXXXX")
  HSOCK="$HD/herdr.sock"
  ln -s "$(command -v python3)" "$HD/herdr" # comm "herdr", which the helper requires of a herdr client
  "$HD/herdr" -c 'import socket, sys, time; p = sys.argv[1]; s = socket.socket(socket.AF_UNIX); s.bind(p); s.listen(); open(p + ".ready", "w").close(); c = s.accept(); time.sleep(60)' "$HSOCK" &
  HSRV=$!
  wait_for 5 "fake herdr server" test -e "$HSOCK.ready" || fail "the fake herdr server did not listen within 5 s"
  "$HD/herdr" -c 'import socket, sys, time; s = socket.socket(socket.AF_UNIX); s.connect(sys.argv[1]); time.sleep(60)' "$HSOCK" &
  HCLI=$!
  wait_for 5 "fake herdr client" sh -c 'ss -xpH | grep -q "pid=$1,"' _ "$HSRV" || fail "the fake herdr client did not attach within 5 s"
  reset
  HERDR_SOCKET_PATH=$HSOCK AGENT_ALERT_CLIENT_MAP="$$ 2 abc"$'\n'"$HCLI 7 hhh" hook running "$(ev UserPromptSubmit)"
  [ "$(jq -c '[.ws, .win]' <<<"$(record "$S")")" = '[[2],["abc"]]' ] ||
    fail "an inherited HERDR_SOCKET_PATH should not outrank the window the walk found: $(record "$S")"
  ok "inherited HERDR_SOCKET_PATH, the walk finds a window -> ws [2], win [abc]"
  HERDR_SOCKET_PATH=$HSOCK AGENT_ALERT_CLIENT_MAP="$$ 2 abc"$'\n'"$HCLI 7 hhh" loud hook input "$(ev PermissionRequest "$X")"
  heard request.mp3 "  a prompt there rings: the session is not in herdr"
  reset
  HERDR_SOCKET_PATH=$HSOCK AGENT_ALERT_CLIENT_MAP="$$ 2 a"$'\n'"$$ 3 b"$'\n'"$HCLI 7 hhh" hook running "$(ev UserPromptSubmit)"
  expect_gone "inherited HERDR_SOCKET_PATH, the walk finds windows on two workspaces"
  # Detached, the helper has neither a window nor a herdr server above it,
  # wherever this test runs: only its claude (`under`).
  reset
  jq -c --arg s "$S" '. + {session_id: $s}' <<<"$(ev UserPromptSubmit)" >"$HOSTD/payload"
  HERDR_SOCKET_PATH=$HSOCK UNDER_MAP="$HCLI 7 hhh" under claude -- "$WSDOTS_HELPER" running
  wait_for 5 "detached helper" has_record "$S" ||
    fail "HERDR_SOCKET_PATH, no window on the way up: no record within 5 s"
  [ "$(jq -c '[.ws, .win]' <<<"$(record "$S")")" = '[[7],["hhh"]]' ] ||
    fail "HERDR_SOCKET_PATH, no window on the way up: expected the herdr client's window, got $(record "$S")"
  ok "HERDR_SOCKET_PATH, no window on the way up -> the herdr client's window: ws [7], win [hhh]"
  # In herdr, herdr plays its own sound; the helper plays none.
  jq -c --arg s "$S" '. + {session_id: $s}' <<<"$(ev PermissionRequest "$X")" >"$HOSTD/payload"
  HERDR_SOCKET_PATH=$HSOCK UNDER_MAP="$HCLI 7 hhh" loud under claude -- "$WSDOTS_HELPER" input
  wait_for 5 "detached helper" state_is input || fail "HERDR_SOCKET_PATH, a prompt: not input within 5 s: $(record "$S")"
  heard "" "  a prompt of that herdr session (running -> input)"
  reset
else
  note "(no python3, ss or setsid; herdr's socket skipped)"
fi

# 13. a dead pid is pruned on the next write; a record that is not an object
# is neither pruned nor allowed to reset the file (an earlier version lost every record)
mkdir -p "$(dirname "$WSDOTS_STATE")"
echo '{"sessions":{"dead":{"state":"running","at":'"$(date +%s)"',"pid":4194304,"ws":[1],"win":[],"tool":""},"junk":5,"live":{"state":"done","at":'"$(date +%s)"',"pid":null,"ws":[1],"win":[],"tool":""}}}' >"$WSDOTS_STATE"
hook running "$(ev UserPromptSubmit)"
[ -z "$(record dead)" ] || fail "dead pid not pruned"
[ "$(jq -c '.sessions.junk' "$WSDOTS_STATE")" = 5 ] || fail "the record that is not an object is gone: $(jq -c . "$WSDOTS_STATE")"
has_record live || fail "a record that is not an object cost the live one its record: $(jq -c . "$WSDOTS_STATE")"
state_is running || fail "no write next to a record that is not an object: $(jq -c . "$WSDOTS_STATE")"
ok "dead pid pruned on the next write; a record that is not an object and the live one stay"

# 14. real window resolution (no seam), when this shell sits in a Hyprland window
reset
if command -v hyprctl >/dev/null 2>&1 && hyprctl -j clients >/dev/null 2>&1; then
  AGENT_ALERT_CLIENT_MAP='' hook running "$(ev UserPromptSubmit)"
  rec=$(record "$S")
  if [ -n "$rec" ]; then
    w=$(jq -r '.win[0]' <<<"$rec")
    [ -n "$(client_ws "0x$w")" ] || fail "win $w is not a hyprctl client address: $rec"
    ok "real resolve: win $w is a live window"
  else
    note "(no window in this shell's ancestry; real resolve skipped)"
  fi
else
  note "(no hyprctl; real resolve skipped)"
fi

# 14b. sound: one per change of the record's state into done, error or input.
# Green and red play done.mp3, yellow request.mp3 (herdr's two sounds), also
# when the session's workspace is on screen. Under herdr: case 12b.
reset
loud hook running "$(ev UserPromptSubmit)"
heard "" "UserPromptSubmit (none -> running)"
loud hook done "$(ev Stop)"
heard done.mp3 "Stop (running -> done)"
loud hook done "$(ev Stop)"
heard "" "Stop again (done -> done, fast path)"
age "$S" 3700
loud hook done "$(ev Stop)"
heard "" "Stop an hour later (done -> done, written)"
loud hook running "$(ev UserPromptSubmit)"
loud hook input "$(ev PermissionRequest "$X")"
heard request.mp3 "PermissionRequest (running -> input)"
loud hook input "$(ev PermissionRequest "$Y")"
heard "" "a second prompt (input -> input)"
loud hook running "$(ev PostToolUse "$X")"
loud hook running "$(ev PostToolUse "$Y")"
heard "" "both answered (input -> running)"
loud hook error "$(ev StopFailure '{"error":"rate_limit"}')"
heard done.mp3 "StopFailure (running -> error)"
loud hook input "$(ev PermissionRequest "$X")"
heard request.mp3 "a prompt after a failed turn (error -> input)"
loud hook done "$(ev Stop)"
heard done.mp3 "Stop closes it (input -> done)"
loud hook running "$(ev PreToolUse "$Q")"
heard request.mp3 "AskUserQuestion (done -> input)"
loud hook running "$(ev PostToolUse "$QA")"
age "$S" 70
loud hook input "$(ev Notification '{"notification_type":"idle_prompt"}')"
heard done.mp3 "idle_prompt after Esc (running -> done)"
loud hook running "$(ev UserPromptSubmit)"
loud hook input "$(as agent-1 "$(ev PermissionRequest "$X")")"
heard request.mp3 "a background agent's prompt (running -> input)"
loud hook done "$(ev Stop "$(stop_bg "$A1")")"
heard "" "the turn ends while agent-1 waits (input -> input)"
loud hook running "$(as agent-1 "$(ev PostToolUse "$X")")"
heard "" "agent-1 approved (input -> running)"
loud hook running "$(ev UserPromptSubmit "$(handback agent-1)")"
loud hook done "$(ev Stop "$(stop_bg)")"
heard done.mp3 "the last hand-back turn ends (running -> done)"
loud hook clear "$(ev SessionEnd)"
heard "" "SessionEnd (done -> none)"
loud hook done "$(ev Stop)"
heard done.mp3 "Stop with no record (none -> done)"
# off, or the sound file missing: silent
reset
hook running "$(ev UserPromptSubmit)"
PATH="$SND_BIN:$PATH" AGENT_ALERT_SOUND_DIR=$SOUNDS hook done "$(ev Stop)"
expect done "" "AGENT_ALERT_SOUND=off"
heard "" "  silent"
hook running "$(ev UserPromptSubmit)"
AGENT_ALERT_SOUND='' PATH="$SND_BIN:$PATH" AGENT_ALERT_SOUND_DIR="$XDG_STATE_HOME/no-sounds" hook done "$(ev Stop)"
expect done "" "no sound file"
heard "" "  silent"
# The helper starts no program the environment names: AGENT_ALERT_PLAYER,
# a test seam of earlier versions, is not read. The player list plays as ever.
hook running "$(ev UserPromptSubmit)"
printf '#!/bin/bash\necho seam >>%q\n' "$SND_LOG" >"$XDG_STATE_HOME/seam"
chmod +x "$XDG_STATE_HOME/seam"
AGENT_ALERT_PLAYER="$XDG_STATE_HOME/seam" loud hook done "$(ev Stop)"
heard done.mp3 "AGENT_ALERT_PLAYER names a program: not run"
# Detached: the hook returns at once, and its pipes and the lock are free
# while the sound plays (here: a player that takes 3 s). The command
# substitution waits for stdout to close, as Claude Code does.
hook running "$(ev UserPromptSubmit)"
t0=$(date +%s%N)
out=$(SND_SLEEP=3 loud hook done "$(ev Stop)" 2>&1) || fail "the hook failed: $out"
ms=$((($(date +%s%N) - t0) / 1000000))
[ "$ms" -lt 1000 ] || fail "the hook took $ms ms while its 3 s sound played"
ok "the hook returns in $ms ms while a 3 s sound plays"
t0=$(date +%s%N)
S=unit-test-2 hook running "$(ev UserPromptSubmit)"
ms=$((($(date +%s%N) - t0) / 1000000))
has_record unit-test-2 || fail "another session could not write while the sound played: the player holds the lock"
ok "another session writes in $ms ms meanwhile (the lock is free)"
heard done.mp3 "  and the sound plays"

# 15. every path exits 0
reset
printf 'garbage' | "$WSDOTS_HELPER" running || fail "garbage stdin exited non-zero"
printf '{}' | "$WSDOTS_HELPER" bogus || fail "unknown subcommand exited non-zero"
"$WSDOTS_HELPER" done </dev/null || fail "empty stdin exited non-zero"
[ -z "$(ls "$(dirname "$WSDOTS_STATE")"/.agent-alerts.* 2>/dev/null)" ] || fail "temp files left behind"
ok "garbage, unknown subcommand, empty stdin all exit 0; no temp files"

# 16. a prompt starts few programs: a hook's time is almost all process
# starts (SKILL.md, "Every process start counts"). Logging wrappers in front
# of PATH count the starts of the programs in the list below, which are all
# that a PermissionRequest turning a running record yellow calls with the
# sound off and the client-map seam (no hyprctl); a program the helper
# starts that is not on the list goes uncounted, so add new ones to it.
reset
hook running "$(ev UserPromptSubmit)"
CW=$(mktemp -d "${TMPDIR:-/tmp}/wsdots-count.XXXXXX")
for c in awk cat cmp cut date flock grep jq mkdir mktemp mv rm sha1sum sort ss tr; do
  real=$(command -v "$c") || continue
  printf '#!/bin/sh\necho %s >>"%s/log"\nexec "%s" "$@"\n' "$c" "$CW" "$real" >"$CW/$c"
  chmod +x "$CW/$c"
done
jq -c --arg s "$S" '. + {session_id: $s}' <<<"$(ev PermissionRequest "$X")" | PATH="$CW:$PATH" "$WSDOTS_HELPER" input
n=$(wc -l <"$CW/log")
used=$(sort "$CW/log" | uniq -c | awk '{ printf "%s%s x%s", (NR > 1 ? ", " : ""), $2, $1 }')
rm -rf "$CW"
state_is input || fail "the counted PermissionRequest did not turn the record yellow: $(record "$S")"
[ "$n" -le 8 ] || fail "a PermissionRequest started $n programs ($used); at most 8 expected"
ok "a PermissionRequest starts $n programs ($used)"

# 17. a large payload, under the usual umask. Splitting the payload's fields
# with ${fields#*$US} grew with the square of the payload: a 100 KB Write
# took 17 s, past the hooks' 10 s timeout, and yellow was never written
# (an earlier version). The helper runs under the hooks' 10 s, killed with SIGKILL
# (bash holds a SIGTERM back until such a string operation ends), so such a
# helper fails here after 10 s; the 3 s limit is generous for load. The
# state file keeps mode 600, as install.sh writes it.
reset
umask 022
hook running "$(ev UserPromptSubmit)"
BIG=$(jq -nc --rawfile c <(yes 'lorem ipsum dolor sit amet, äöü' | head -c 786432) \
  '{tool_name: "Write", tool_input: {file_path: "/tmp/wsdots-big.txt", content: $c}, tool_use_id: "toolu_big"}')
kb=$(( ${#BIG} / 1024 ))
t0=$EPOCHREALTIME
jq -c --arg s "$S" '. + {session_id: $s, hook_event_name: "PermissionRequest"}' <<<"$BIG" |
  timeout -s KILL 10 "$WSDOTS_HELPER" input
rc=$?
ms=$(( (${EPOCHREALTIME/./} - ${t0/./}) / 1000 ))
[ "$rc" -eq 0 ] || fail "a PermissionRequest for a Write of $kb KB: the helper exited $rc after $ms ms (137: killed after 10 s, the hooks' timeout)"
expect input "$(fp "$BIG")" "a PermissionRequest for a Write of $kb KB"
[ "$ms" -lt 3000 ] || fail "the $kb KB PermissionRequest took $ms ms; under 3000 expected"
ok "  in $ms ms"
[ "$(stat -c %a "$WSDOTS_STATE")" = 600 ] ||
  fail "the state file is mode $(stat -c %a "$WSDOTS_STATE") after a write under umask 022; 600 expected"
ok "the state file stays mode 600"

# 18. one record per claude process. /clear, /resume or a
# continued session switch the session id inside the same process; the old
# record must not outlive the switch, whether SessionEnd came or not. And
# /clear carries running background tasks over: the old record keeps the dot
# until the new session's first write replaces it.
reset
S=old-sid AGENT_ALERT_AGENT_PID=$$ hook running "$(ev UserPromptSubmit)"
S=old-sid AGENT_ALERT_AGENT_PID=$$ hook done "$(ev Stop "$(stop_bg "$BA")")"
S=new-sid AGENT_ALERT_AGENT_PID=$$ hook running "$(ev PostToolUse "$(sub "$Z")")"
[ -z "$(record old-sid)" ] || fail "the old session's record outlived the new session's first write: $(jq -c . "$WSDOTS_STATE")"
has_record new-sid || fail "no record for the new session id: $(jq -c . "$WSDOTS_STATE")"
ok "a write of a new session id drops the old id's record of the same process"
S=other AGENT_ALERT_AGENT_PID=$PPID hook running "$(ev UserPromptSubmit)"
has_record new-sid || fail "a write of another process dropped this one's record"
S=nopid hook running "$(ev UserPromptSubmit)"
has_record other || fail "a write without a pid dropped another record"
ok "records of other processes, and writes without a pid, are left alone"
reset
hook running "$(ev UserPromptSubmit)"
hook done "$(ev Stop "$(stop_bg "$BA")")"
hook clear "$(ev SessionEnd '{"reason":"clear"}')"
state_is running || fail "/clear with a background agent running removed the record: $(jq -c . "$WSDOTS_STATE")"
ok "/clear with background tasks keeps the record running"
hook clear "$(ev SessionEnd '{"reason":"prompt_input_exit"}')"
has_record "$S" && fail "SessionEnd on exit kept a record with background tasks"
ok "SessionEnd on exit removes it"
reset
hook running "$(ev UserPromptSubmit)"
hook done "$(ev Stop)"
hook clear "$(ev SessionEnd '{"reason":"clear"}')"
has_record "$S" && fail "/clear without background tasks kept the record"
ok "/clear without background tasks removes the record"

# 19. a busy lock is waited for up to 5 s, then the drop is logged, never
# silent (a 1 s wait lost a SessionEnd)
reset
# The lock is a flock on the state directory itself; this one is the scratch
# directory, so the real one stays free for live sessions.
LOCKD=$(dirname "$WSDOTS_STATE")
ALOG="$LOCKD/agent-alert.log"
rm -f "$ALOG"
flock "$LOCKD" sleep 2 & HOLD=$!
sleep 0.3
hook running "$(ev UserPromptSubmit)"
wait "$HOLD"
state_is running || fail "a lock held for 2 s lost the write"
[ ! -e "$ALOG" ] || fail "a write that waited 2 s was logged as a drop: $(cat "$ALOG")"
ok "a lock held for 2 s is waited for"
( flock 9; exec sleep 7 ) 9<"$LOCKD" & HOLD=$!   # exec: killing it frees the lock
sleep 0.3
t0=$EPOCHREALTIME
hook done "$(ev Stop)"
ms=$(( (${EPOCHREALTIME/./} - ${t0/./}) / 1000 ))
kill "$HOLD" 2>/dev/null; wait "$HOLD" 2>/dev/null
state_is running || fail "the Stop was written although the lock was busy"
grep -q "Stop done sid=$S: lock busy for 5 s" "$ALOG" || fail "the dropped Stop is not in the log: $(cat "$ALOG" 2>/dev/null)"
[ "$(stat -c %a "$ALOG")" = 600 ] || fail "the log is mode $(stat -c %a "$ALOG"); 600 expected"
[ "$ms" -lt 8000 ] || fail "the dropped Stop took $ms ms"
ok "a lock busy for 5 s: the Stop is dropped after $ms ms and logged (mode 600)"
# The log is cut only under the lock: a drop that finds the lock busy appends
# to a log past 64 KB and replaces nothing; the next locked write cuts it to
# its newest half. (A drop that finds the lock free cuts it itself: 21g.)
head -c 70000 /dev/zero | tr '\0' 'x' >"$ALOG"; echo >>"$ALOG"
ino=$(stat -c %i "$ALOG")
( flock 9; exec sleep 7 ) 9<"$LOCKD" & HOLD=$!
sleep 0.3
hook done "$(ev Stop)"
kill "$HOLD" 2>/dev/null; wait "$HOLD" 2>/dev/null
[ "$(stat -c %i "$ALOG")" = "$ino" ] && [ "$(stat -c %s "$ALOG")" -gt 70000 ] ||
  fail "a drop without the lock replaced the log (inode $(stat -c %i "$ALOG"), was $ino; $(stat -c %s "$ALOG") bytes)"
[ -z "$(find "$LOCKD" -name 'agent-alert.log.*')" ] || fail "a drop left a staged log file"
hook done "$(ev Stop)"
state_is done || fail "the write after the drop did not land"
[ "$(stat -c %s "$ALOG")" -le 32768 ] || fail "a locked write left the log at $(stat -c %s "$ALOG") bytes"
tail -n 1 "$ALOG" | grep -q "Stop done sid=$S: lock busy for 5 s" || fail "the cut lost the newest line: $(tail -c 200 "$ALOG")"
[ "$(stat -c %a "$ALOG")" = 600 ] || fail "the cut log is mode $(stat -c %a "$ALOG")"
ok "a log past 64 KB: a drop only appends; the next locked write cuts it to its newest half"
rm -f "$ALOG"
[ -z "$(find "$LOCKD" -name '*lock*')" ] || fail "a lock file inside the state directory: $(find "$LOCKD" -name '*lock*')"
ok "locking leaves no file in the state directory"

# 19b. text from the state file is never evaluated: bash arithmetic would run
# a command substitution hidden in an array subscript of "at"
reset
PWNED="$XDG_STATE_HOME/PWNED"
jq -n --arg at "x[\$(touch $PWNED)]" '{sessions: {evil: {state: "done", ws: 2, at: $at}}}' >"$WSDOTS_STATE"
hook running "$(ev UserPromptSubmit)"
[ ! -e "$PWNED" ] || fail "a command hidden in a record's \"at\" was run"
state_is running || fail "a record with a crafted \"at\" lost the write of another session"
ok "a command hidden in a record's \"at\" is not run; the write lands"

# 19c. a record whose "at" is not a plain decimal number counts as expired:
# without a pid nothing else would ever prune it. Text, a leading zero (bash
# would read it as octal), a number too long for bash arithmetic and an empty
# string all go on the next write of another session; a current one stays.
# So does a digit that is not ASCII ("１", U+FF11): the regex of v1.6.2 took
# it for one in a UTF-8 locale, bash arithmetic did not, and the error ended
# every call that listed the record, without a write and without a log line.
reset
jq -n --argjson now "$(date +%s)" '{sessions: {
  text:  {state: "done", ws: [2], at: "abc", pid: null},
  octal: {state: "done", ws: [2], at: "08", pid: null},
  huge:  {state: "done", ws: [2], at: "99999999999999999999999999", pid: null},
  empty: {state: "done", ws: [2], at: "", pid: null},
  wide:  {state: "done", ws: [2], at: "１", pid: null},
  fresh: {state: "done", ws: [2], at: $now, pid: null}}}' >"$WSDOTS_STATE"
hook running "$(ev UserPromptSubmit)"
for r in text octal huge empty wide; do
  [ -z "$(record "$r")" ] || fail "a record whose \"at\" is not a plain number ($r) was not pruned: $(record "$r")"
done
has_record fresh || fail "a record with a current \"at\" was pruned: $(jq -c . "$WSDOTS_STATE")"
state_is running || fail "records with a bad \"at\" lost the write of another session"
ok "a record whose \"at\" is not a plain number is pruned on the next write; a current one stays"

# 19d. the session's own record with such an "at": the fast path must not
# hand it to bash arithmetic ("08" is an octal error that ends the helper);
# the identical event writes the record anew
reset
hook running "$(ev UserPromptSubmit)"
for bad in '"08"' '"abc"' '99999999999999999999999999'; do
  jq --arg s "$S" --argjson at "$bad" '.sessions["claude:" + $s].at = $at' "$WSDOTS_STATE" >"$WSDOTS_STATE.t" && mv "$WSDOTS_STATE.t" "$WSDOTS_STATE"
  hook running "$(ev UserPromptSubmit)"
  [ "$(jq -r '.at | type' <<<"$(record "$S")")" = number ] && [ $(( $(date +%s) - $(jq -r .at <<<"$(record "$S")") )) -le 2 ] ||
    fail "an identical event on a record with \"at\" $bad did not write it anew: $(record "$S")"
done
ok "the session's own record with a bad \"at\": the helper survives and writes it anew"

# 19e. AGENT_ALERT_NOW, the replay's clock, is taken as a plain number only:
# anything else is ignored (the real clock stays) and never evaluated
for bad in "x[\$(touch $PWNED)]" 08 abc 99999999999999999999999999; do
  reset
  AGENT_ALERT_NOW=$bad hook running "$(ev UserPromptSubmit)"
  [ ! -e "$PWNED" ] || fail "a command hidden in AGENT_ALERT_NOW was run"
  [ $(( $(date +%s) - $(jq -r .at <<<"$(record "$S")") )) -le 2 ] || fail "AGENT_ALERT_NOW='$bad' became the record's at: $(record "$S")"
done
reset
AGENT_ALERT_NOW=1700000000 hook running "$(ev UserPromptSubmit)"
[ "$(jq -r .at <<<"$(record "$S")")" = 1700000000 ] || fail "AGENT_ALERT_NOW=1700000000 is not the record's at: $(record "$S")"
ok "AGENT_ALERT_NOW sets the clock as a plain number only; anything else is ignored, never run"

# 20. REFRESH stays under the bar's 60 min running ceiling: an identical
# event on a record 1100 s old leaves the file alone, on one 1300 s old it
# moves at to now (running ceiling 60 min; REFRESH 20 min)
reset
hook running "$(ev UserPromptSubmit)"
age "$S" 1100
at0=$(jq -r .at <<<"$(record "$S")")
hook running "$(ev PreToolUse "$Z")"
[ "$(jq -r .at <<<"$(record "$S")")" = "$at0" ] || fail "an identical event 1100 s after the last write moved at"
age "$S" 200
hook running "$(ev PreToolUse "$Z")"
[ $(( $(date +%s) - $(jq -r .at <<<"$(record "$S")") )) -le 2 ] || fail "an identical event 1300 s after the last write left at: $(record "$S")"
ok "an identical event refreshes at after 20 min, not before"

# 20. the window is resolved once per claude process: a
# later write of the same process keeps its record's ws and win without
# asking the compositor, across /clear too; a session that may be in herdr,
# another process, or a record older than the process resolve anew.
reset
wins() { jq -c '[.ws, .win, .pid]' <<<"$(record "$1")"; }
S=first AGENT_ALERT_AGENT_PID=$$ hook running "$(ev UserPromptSubmit)"
[ "$(wins first)" = "[[2],[\"abc\"],$$]" ] || fail "first write: $(record first)"
S=first AGENT_ALERT_AGENT_PID=$$ AGENT_ALERT_CLIENT_MAP="$$ 5 moved" hook done "$(ev Stop)"
[ "$(wins first)" = "[[2],[\"abc\"],$$]" ] || fail "a later write of the same process asked the compositor again: $(record first)"
S=first state_is done || fail "the reused write did not land: $(record first)"
ok "a later write of the same process reuses ws [2], win [abc]"
S=second AGENT_ALERT_AGENT_PID=$$ AGENT_ALERT_CLIENT_MAP='' hook running "$(ev UserPromptSubmit)"
[ "$(wins second)" = "[[2],[\"abc\"],$$]" ] || fail "the next session id of the same process (/clear) did not reuse the window: $(jq -c . "$WSDOTS_STATE")"
ok "the next session id of the same process reuses it too, with no client list at all"
S=second HERDR_SOCKET_PATH=/nonexistent AGENT_ALERT_AGENT_PID=$$ AGENT_ALERT_CLIENT_MAP="$$ 5 moved" hook done "$(ev Stop)"
[ "$(wins second)" = "[[5],[\"moved\"],$$]" ] || fail "a session that may be in herdr kept its old window: $(record second)"
ok "with \$HERDR_SOCKET_PATH set the window is resolved every time"
S=third AGENT_ALERT_AGENT_PID=$PPID AGENT_ALERT_CLIENT_MAP="$$ 6 other" hook running "$(ev UserPromptSubmit)"
[ "$(wins third)" = "[[6],[\"other\"],$PPID]" ] || fail "another process took this one's window: $(record third)"
ok "another process resolves its own window"
reset
mkdir -p "$(dirname "$WSDOTS_STATE")"
echo '{"sessions":{"stale":{"state":"done","at":1000,"pid":'"$$"',"ws":[9],"win":["gone"],"open":[],"bg":[]}}}' >"$WSDOTS_STATE"
S=fresh AGENT_ALERT_AGENT_PID=$$ hook running "$(ev UserPromptSubmit)"
[ "$(wins fresh)" = "[[2],[\"abc\"],$$]" ] || fail "a record from before the process started lent it its window: $(record fresh)"
ok "a record older than the process (its pid reused) is not reused"
reset

# 21. agents. The record's key is "<agent>:<session id>" and the record names
# its agent; a call without --agent is Claude Code's, as the hooks installed
# up to v1.6.2 call the helper.
S=unit-test
ALOG="$(dirname "$WSDOTS_STATE")/agent-alert.log"
keys() { jq -c '.sessions | keys' "$WSDOTS_STATE" 2>/dev/null; }
loglines() { wc -l <"$ALOG" 2>/dev/null || echo 0; }
hook running "$(ev UserPromptSubmit)"
[ "$(keys)" = '["claude:unit-test"]' ] || fail "a call without --agent: keys $(keys)"
[ "$(jq -r .agent <<<"$(record "$S")")" = claude ] || fail "the record does not name its agent: $(record "$S")"
ok "a call without --agent writes the record claude:<sid>, \"agent\": \"claude\""
reset
jq -c --arg s "$S" '. + {session_id: $s}' <<<"$(ev UserPromptSubmit)" | "$WSDOTS_HELPER" --agent claude running ||
  fail "--agent claude exited non-zero"
{ [ "$(keys)" = '["claude:unit-test"]' ] && state_is running; } || fail "--agent claude running: $(cat "$WSDOTS_STATE" 2>/dev/null)"
ok "--agent claude writes the same record"

# 21b. an agent that is not on the helper's list: nothing is written but one
# log line, and the name never reaches a path or the log as it came.
PWNED="$XDG_STATE_HOME/pwned"
before=$(cat "$WSDOTS_STATE")
for name in gemini ../../tests/lib "claude/../claude" 'x$(touch '"$PWNED"')' $'claude\nrunning' "" "Claude"; do
  rm -f "$ALOG"
  jq -c --arg s "$S" '. + {session_id: $s}' <<<"$(ev Stop)" | "$WSDOTS_HELPER" --agent "$name" done ||
    fail "unknown agent '$name' exited non-zero"
  [ "$(cat "$WSDOTS_STATE")" = "$before" ] || fail "unknown agent '$name' changed the state file: $(cat "$WSDOTS_STATE")"
  { [ "$(loglines)" = 1 ] && grep -q 'unknown agent' "$ALOG"; } || fail "unknown agent '$name': log is '$(cat "$ALOG" 2>/dev/null)'"
  ! grep -q '[/$()]' "$ALOG" || fail "unknown agent '$name' reached the log as it came: $(cat "$ALOG")"
done
"$WSDOTS_HELPER" --agent </dev/null || fail "--agent without a name exited non-zero"
[ ! -e "$PWNED" ] || fail "an agent name was evaluated"
[ "$(stat -c %a "$ALOG")" = 600 ] || fail "the log is mode $(stat -c %a "$ALOG")"
ok "an unknown agent (a path, a command substitution, a newline, none) writes one log line and nothing else"

# 21c. a session id is letters, digits, ".", "_" and "-", 1 to 128 of them.
# Anything else writes no record and one log line that does not hold it.
long128=$(printf 'a%.0s' {1..128})
for bad in ../x 'a"b' "a'b" $'a\nb' "${long128}a" "" "a b" 'a:b' 'ä' 'a/b' '$(id)'; do
  rm -f "$ALOG"
  jq -nc --arg s "$bad" '{session_id: $s, hook_event_name: "UserPromptSubmit"}' | "$WSDOTS_HELPER" running ||
    fail "session id '$bad' exited non-zero"
  [ "$(cat "$WSDOTS_STATE")" = "$before" ] || fail "session id '$bad' changed the state file: $(cat "$WSDOTS_STATE")"
  { [ "$(loglines)" = 1 ] && grep -q 'sid=?: no session id' "$ALOG"; } || fail "session id '$bad': log is '$(cat "$ALOG" 2>/dev/null)'"
done
jq -nc '{session_id: {"a": 1}, hook_event_name: "Stop"}' | "$WSDOTS_HELPER" done || fail "an object as session id exited non-zero"
[ "$(cat "$WSDOTS_STATE")" = "$before" ] || fail "an object as session id changed the state file"
# The event's name is the payload's too: the log takes its first 32 bytes, plain.
rm -f "$ALOG"
jq -nc '{session_id: "", hook_event_name: "Stop\n2026-01-01 00:00:00 Stop done sid=forged: x"}' | "$WSDOTS_HELPER" done
[ "$(loglines)" = 1 ] || fail "an event name with a newline wrote $(loglines) log lines: $(cat "$ALOG")"
ok "bad session ids (../x, quotes, newline, 129 characters, empty, space, colon, non-ASCII) are dropped with one log line"
reset
for good in "$long128" A.b_c-1 0; do
  S=$good hook running "$(ev UserPromptSubmit)"
  S=$good state_is running || fail "session id '$good' was not accepted"
done
ok "128 characters, and every allowed character, are accepted"
S=unit-test

# 21d. the bar hands a record's key back: the same check, for both key forms.
reset
hook done "$(ev Stop)"
before=$(cat "$WSDOTS_STATE")
at1=$(jq -r .at <<<"$(record "$S")")
for bad in "../$S" "gemini:$S" "claude:../$S" "claude:" ":$S" "claude:$S:x" $'claude:a\nb' "claude:${long128}a"; do
  rm -f "$ALOG"
  "$WSDOTS_HELPER" clear --sid "$bad" --at "$at1" </dev/null || fail "clear --sid '$bad' exited non-zero"
  [ "$(cat "$WSDOTS_STATE")" = "$before" ] || fail "clear --sid '$bad' changed the state file"
  { [ "$(loglines)" = 1 ] && grep -q 'not a record key' "$ALOG"; } || fail "clear --sid '$bad': log is '$(cat "$ALOG" 2>/dev/null)'"
done
rm -f "$ALOG"
"$WSDOTS_HELPER" --agent claude clear --sid "claude:$S" --at "$at1" </dev/null
expect_gone "clear --sid claude:<sid> --at"
ok "clear --sid takes a key of a known agent or a bare session id, nothing else"

# 21e. a state file as v1.6.2 left it: bare session ids as keys, no "agent".
# Its records are pruned and cleared as before, and the session that wrote
# one carries on with it under its new key.
old() { jq -nc --arg st "$1" --argjson at "$2" --argjson pid "$3" '{state: $st, at: $at, pid: $pid, ws: [2], win: ["abc"], open: [], bg: []}'; }
seed() { mkdir -p "$(dirname "$WSDOTS_STATE")"; jq -nc '{sessions: $ARGS.named}' "$@" >"$WSDOTS_STATE"; }
now=$(date +%s)
seed --argjson "$S" "$(old done "$now" null)" --argjson dead "$(old running "$now" 4194304)" \
  --argjson expired "$(old done $((now - 50000)) null)" --argjson other "$(old done "$now" null)"
"$WSDOTS_HELPER" clear --sid "$S" --at "$now" </dev/null
[ "$(keys)" = '["other"]' ] || fail "v1.6.2 file, the bar's clear --sid <bare id>: keys $(keys)"
ok "a v1.6.2 record is cleared by the bar's acknowledgement; a dead and an expired one are pruned"
# the session's own record: the fast path reads it, the next write moves it
seed --argjson "$S" "$(old running "$now" null)" --argjson other "$(old done "$now" null)"
m=$(file_mtime "$WSDOTS_STATE")
hook running "$(ev PreToolUse "$Y")"
[ "$(file_mtime "$WSDOTS_STATE")" = "$m" ] || fail "v1.6.2 file: an event that changes nothing rewrote it: $(cat "$WSDOTS_STATE")"
hook input "$(ev PermissionRequest "$X")"
[ "$(keys)" = '["claude:unit-test","other"]' ] || fail "v1.6.2 file, the session's next write: keys $(keys)"
expect input "$(fp "$X")" "v1.6.2 file: the session's next write moves its record to claude:<sid>"
# its sound: the old state is the bare record's, so a repeated done is silent
seed --argjson "$S" "$(old done "$((now - 1300))" null)"
: >"$SND_LOG"
loud hook done "$(ev Stop)"
[ "$(keys)" = '["claude:unit-test"]' ] || fail "v1.6.2 file, a refreshed done: keys $(keys)"
heard "" "v1.6.2 file: done again, under the new key"
# SessionEnd clears it; /clear keeps one with background tasks
seed --argjson "$S" "$(old done "$now" null)" --argjson other "$(old done "$now" null)"
hook clear "$(ev SessionEnd '{"reason":"logout"}')"
[ "$(keys)" = '["other"]' ] || fail "v1.6.2 file, SessionEnd: keys $(keys)"
seed --argjson "$S" "$(old running "$now" null | jq -c '.bg = ["task-1"]')"
hook clear "$(ev SessionEnd '{"reason":"clear"}')"
[ "$(keys)" = '["unit-test"]' ] || fail "v1.6.2 file, /clear with a background task: keys $(keys)"
ok "a v1.6.2 record is cleared by SessionEnd, and kept by /clear while a background task runs"
reset
# an entry under the session's key that is no record (a hand-edited file) is
# not read as one: the session's next write replaces it
mkdir -p "$(dirname "$WSDOTS_STATE")"
echo '{"sessions":{"claude:unit-test":5}}' >"$WSDOTS_STATE"
hook running "$(ev UserPromptSubmit)"
state_is running || fail "a number under the session's key kept its writes away: $(cat "$WSDOTS_STATE")"
ok "an entry under the session's key that is not a record is replaced by its next write"
reset

# 21f. an adapter is definitions only: it reaches the state file through the
# core's write_state and clear_record, and neither evaluates nor sources.
ADAPTERS=$(dirname "$(readlink -f "$WSDOTS_HELPER")")/../lib/agents
[ -f "$ADAPTERS/claude.sh" ] || fail "no adapter at $ADAPTERS/claude.sh"
for f in "$ADAPTERS"/*.sh; do
  # comments out, and what stands in single quotes on one line (jq text, in
  # which ">" compares) and the one redirection an adapter needs, 2>/dev/null;
  # the line numbers stay the file's
  code=$(sed -e 's/^[[:space:]]*#.*//' -e "s/'[^']*'//g" -e 's|2>/dev/null||g' "$f")
  bad=$(grep -nE '(^|[^[:alnum:]_])(eval|source|exec|mutate|flock|trap|curl|wget|nc|sudo|mv|rm|cp|tee|chmod|setsid|nohup)([^[:alnum:]_]|$)|(^|[;&|[:space:]])\.[[:space:]]|\$(FILE|STATE_DIR|LOG)|>|&[[:space:]]*$' <<<"$code" || true)
  [ -z "$bad" ] || fail "$(basename "$f") does more than an adapter may: $bad"
done
ok "the adapters only define: no eval, no source, no file of their own, no background process"
reset

# 21g. the log's 64 KB limit holds where no write follows the drop: a call
# that ends at the dispatch (an unknown agent, a bad session id, a bad key
# from the bar) cuts the log itself, the lock being free.
mkdir -p "$(dirname "$ALOG")"
for call in "--agent gemini done" "done" "clear --sid ../x --at 1"; do
  head -c 70000 /dev/zero | tr '\0' 'x' >"$ALOG"; echo >>"$ALOG"
  # shellcheck disable=SC2086 # $call is the helper's argument list
  jq -nc '{session_id: "", hook_event_name: "Stop"}' | "$WSDOTS_HELPER" $call || fail "'$call' exited non-zero"
  [ "$(stat -c %s "$ALOG")" -le 33000 ] || fail "'$call' left the log at $(stat -c %s "$ALOG") bytes"
  [ "$(tail -n 1 "$ALOG" | wc -c)" -lt 200 ] || fail "'$call': the cut lost the newest line"
  [ "$(stat -c %a "$ALOG")" = 600 ] || fail "'$call': the cut log is mode $(stat -c %a "$ALOG")"
  [ -z "$(find "$(dirname "$ALOG")" -name 'agent-alert.log.*')" ] || fail "'$call' left a staged log file"
done
ok "a log past 64 KB is cut by a call that ends at the dispatch (unknown agent, bad session id, bad key)"
rm -f "$ALOG"
reset

# 21h. the helper takes its adapter from its own place: through a symlink to
# it the real plugin folder's, and never one lying next to the symlink or in
# the working directory.
LINKD=$(mktemp -d)
REAL=$(readlink -f "$WSDOTS_HELPER")
mkdir -p "$LINKD/bin" "$LINKD/lib/agents" "$LINKD/cwd/lib/agents"
echo "touch '$PWNED'" | tee "$LINKD/lib/agents/claude.sh" >"$LINKD/cwd/lib/agents/claude.sh"
ln -s "$REAL" "$LINKD/bin/helper"
jq -c --arg s "$S" '. + {session_id: $s}' <<<"$(ev UserPromptSubmit)" | "$LINKD/bin/helper" running
state_is running || fail "called through a symlink: $(cat "$WSDOTS_STATE" 2>/dev/null) $(cat "$ALOG" 2>/dev/null)"
[ ! -e "$PWNED" ] || fail "called through a symlink, the helper sourced the adapter next to the symlink"
reset
# by its bare name, found through PATH: nothing in the working directory
# counts, neither a lib/ there nor a symlink of the helper's name (dangling,
# pointing at a planted folder), nor a folder of that name
mkdir -p "$LINKD/evil/bin" "$LINKD/evil/lib/agents" "$LINKD/cwd2/omarchy-agent-alert" "$LINKD/cwd2/lib/agents"
echo "touch '$PWNED'" | tee "$LINKD/evil/lib/agents/claude.sh" >"$LINKD/cwd2/lib/agents/claude.sh"
ln -s "$LINKD/evil/bin/x" "$LINKD/cwd/omarchy-agent-alert"
for d in cwd cwd2; do
  jq -c --arg s "$S" '. + {session_id: $s}' <<<"$(ev UserPromptSubmit)" |
    (cd "$LINKD/$d" && PATH="$(dirname "$REAL"):$PATH" bash omarchy-agent-alert running) 2>/dev/null || true
  [ ! -e "$PWNED" ] || fail "called by its bare name in $d, the helper sourced an adapter from the working directory"
  [ ! -e "$WSDOTS_STATE" ] || fail "called by its bare name in $d, the helper wrote: $(cat "$WSDOTS_STATE")"
done
rm -rf "$LINKD" "$ALOG"
ok "through a symlink the helper uses its own plugin folder; by its bare name it sources nothing"
reset

# 21i. what an adapter hands to write_state for jq is `--arg name value` or
# `--argjson name value` under names of its own: another jq option, a name
# the core's programs use, or an option cut short writes one log line and no
# record. An agent whose registry row names no process (comm "-") has no
# whole adapter. Run with a copy of the plugin folder whose adapter passes
# on what STUB_OPTS holds.
STUBD=$(mktemp -d)
cp -r "$(dirname "$REAL")/../bin" "$(dirname "$REAL")/../lib" "$STUBD/"
cat >"$STUBD/lib/agents/claude.sh" <<'STUB'
agent_read() { SID=unit-test EVENT=Stop; }
# shellcheck disable=SC2086 # the options, one word each
agent_event() { write_state done '' '' '' $STUB_OPTS; }
STUB
stub() { STUB_OPTS=$1 "$STUBD/bin/omarchy-agent-alert" done </dev/null || fail "the stub adapter exited non-zero for '$1'"; }
for bad in "--arg key evil" "--arg sid evil" "--argjson legacy true" "--arg agent evil" "--argjson at 1" "--argjson pid 1" \
  "--arg r x" "--rawfile mine /etc/hostname" "--slurpfile mine /etc/hostname" "-f /etc/hostname x" "--arg mine" "--arg mine 1 --arg"; do
  rm -f "$ALOG"
  stub "$bad"
  [ ! -e "$WSDOTS_STATE" ] || fail "an adapter passing '$bad' wrote: $(cat "$WSDOTS_STATE")"
  { [ "$(loglines)" = 1 ] && grep -q 'Stop done sid=unit-test: adapter: a jq ' "$ALOG"; } || fail "an adapter passing '$bad': log is '$(cat "$ALOG" 2>/dev/null)'"
done
rm -f "$ALOG"
stub "--arg mine 1 --argjson more [2]"
{ state_is done && [ ! -e "$ALOG" ]; } || fail "an adapter's own two variables: $(cat "$WSDOTS_STATE" 2>/dev/null) $(cat "$ALOG" 2>/dev/null)"
reset
sed -i 's/^claude\( *[a-z-]* *[^ ]* *\)[^ ]*/claude\1-/' "$STUBD/lib/agents/registry"
stub ""
{ [ ! -e "$WSDOTS_STATE" ] && grep -q 'not a whole one' "$ALOG"; } || fail "a row without a process name: $(cat "$WSDOTS_STATE" 2>/dev/null) $(cat "$ALOG" 2>/dev/null)"
rm -rf "$STUBD" "$ALOG"
ok "write_state passes on an adapter's own --arg/--argjson variables only; a row without a process name has no whole adapter"
reset

# 21j. the registry (lib/agents/registry) names the agents. The helper
# checks the columns it uses as lib/registry.sh does (docs/design.md, "The
# registry"; the other columns: tests/install.sh): a row without eight
# columns, with a name or process names off their patterns, or with a name
# or a process name an earlier row has is ignored as a whole; the rows after
# it still count, and nothing of it is left behind (IFS). A row without an
# adapter file is one log line. Run with a copy of the plugin folder in
# which every bad row's name has a whole adapter.
REGD=$(mktemp -d)
cp -r "$(dirname "$REAL")/../bin" "$(dirname "$REAL")/../lib" "$REGD/"
REGF=$REGD/lib/agents/registry
cp "$REGF" "$REGD/registry.shipped"
cp "$REGD/lib/agents/claude.sh" "$REGD/lib/agents/goodz.sh"
BADROWS=(
  'badc events - badc ~/.c - f'
  'badn events - badn ~/.n - f - extra'
  'bado events - bad* ~/.o - f -'
  'badq events - badq,b$(id) ~/.q - f -'
  'Badr events - badr ~/.r - f -'
  'bad-s events - bads ~/.s - f -'
  'badtabcdefghijklm events - badt ~/.t - f -'
  'bade events - ,bade ~/.e - f -'
  'badf events - badf,,x ~/.f - f -'
  'badg events - badg, ~/.g - f -'
  'badl events - abcdefghijklmnop ~/.l - f -'
  'badu events - badu,claude ~/.u - f -'
  'claude events - other ~/.y - f -'
)
hostrun() { # hostrun <helper args…>: a UserPromptSubmit for session $S
  jq -c --arg s "$S" '. + {session_id: $s}' <<<"$(ev UserPromptSubmit)" | AGENT_ALERT_AGENT_PID=$$ "$REGD/bin/omarchy-agent-alert" "$@" ||
    fail "the registry row '$row': the helper exited non-zero"
}
for row in "${BADROWS[@]}"; do
  name=${row%% *}
  [ "$name" = claude ] || cp "$REGD/lib/agents/claude.sh" "$REGD/lib/agents/$name.sh" 2>/dev/null || true
  # the bad row, then a good one
  { cat "$REGD/registry.shipped"; printf '%s\n' "$row" 'goodz events - goodz ~/.goodz - settings.json - # after the bad one'; } >"$REGF"
  if [ "$name" != claude ]; then
    rm -f "$ALOG"
    hostrun --agent "$name" running
    [ ! -e "$WSDOTS_STATE" ] || fail "the registry row '$row' was taken: $(cat "$WSDOTS_STATE")"
    { [ "$(loglines)" = 1 ] && grep -q 'unknown agent' "$ALOG"; } || fail "the registry row '$row': log is '$(cat "$ALOG" 2>/dev/null)'"
  fi
  hostrun --agent goodz running
  [ "$(keys)" = '["goodz:unit-test"]' ] || fail "the row after '$row': $(cat "$WSDOTS_STATE" 2>/dev/null) $(cat "$ALOG" 2>/dev/null)"
  reset
  # the bad row last: a Claude event after it still writes its record
  { cat "$REGD/registry.shipped"; printf '%s\n' "$row"; } >"$REGF"
  hostrun running
  [ "$(keys)" = '["claude:unit-test"]' ] || fail "claude, with '$row' as the last row: $(cat "$WSDOTS_STATE" 2>/dev/null) $(cat "$ALOG" 2>/dev/null)"
  reset
done
cp "$REGD/registry.shipped" "$REGF"
printf '%s\n' 'gemini events - gemini ~/.gemini - settings.json -' >>"$REGF"
rm -f "$ALOG"
jq -c --arg s "$S" '. + {session_id: $s}' <<<"$(ev Stop)" | AGENT_ALERT_AGENT_PID=$$ "$REGD/bin/omarchy-agent-alert" --agent gemini done
{ [ ! -e "$WSDOTS_STATE" ] && [ "$(loglines)" = 1 ] && grep -q 'no adapter lib/agents/gemini.sh' "$ALOG"; } ||
  fail "a registered agent without an adapter: $(cat "$WSDOTS_STATE" 2>/dev/null) log '$(cat "$ALOG" 2>/dev/null)'"
rm -rf "$REGD" "$ALOG"
ok "registry: ${#BADROWS[@]} rows that fail a check of the helper's (columns, name, process names: an empty or long one, one another row has) are ignored; the row after each still counts, and a Claude event after each, as the last row, writes its record; a registered agent without an adapter is one log line"
reset

# 21k. which agent a hook runs under: the nearest ancestor whose process name
# (comm) is in a registry row's comm column decides, and names further up
# count no more. A Claude Code started under a version number (a launcher
# that execs ~/.local/share/claude/versions/<version>) is told by argv0
# (AGENT_ARGV0 of lib/agents/claude.sh). The chains run detached (`under`),
# so no agent this test itself runs under is above them.
S=unit-test
reset
jq -c --arg s "$S" '. + {session_id: $s}' <<<"$(ev UserPromptSubmit)" >"$HOSTD/payload"
pid_of() { jq -r --arg k "$1" '.sessions[$k] | if . == null then "none" else .pid end' "$WSDOTS_STATE" 2>/dev/null || echo none; }
under claude.exe -- "$WSDOTS_HELPER" running
[ "$(pid_of "claude:$S")" = "$HOSTPID" ] || fail "under a process named claude.exe: $(cat "$WSDOTS_STATE" 2>/dev/null)"
ok "a process named by the row's second name (claude.exe) is the agent: the record holds its pid"
# AGENT_ALERT_AGENT_PID, a test seam, is read only as a process id: anything
# else is not read at all, and the record holds the agent process found.
for bad in '"x"' '012' '7 | halt' '[1]' '-3' '1e3'; do
  reset
  under claude.exe -- env AGENT_ALERT_AGENT_PID="$bad" "$WSDOTS_HELPER" running
  [ "$(pid_of "claude:$S")" = "$HOSTPID" ] || fail "AGENT_ALERT_AGENT_PID=$bad: expected the pid $HOSTPID of the agent process, got $(cat "$WSDOTS_STATE" 2>/dev/null)"
done
ok "AGENT_ALERT_AGENT_PID that is no process id is not read"
reset
under v/claude/versions/2.1.341 -- "$WSDOTS_HELPER" running
[ "$(pid_of "claude:$S")" = "$HOSTPID" ] || fail "under 2.1.341 started as .../claude/versions/2.1.341: $(cat "$WSDOTS_STATE" 2>/dev/null)"
ok "a process named 2.1.341 whose argv0 is .../claude/versions/2.1.341 is Claude Code"
reset
no_agent() { # no_agent <agent> <what>: no state file, one log line naming the missing agent
  { [ ! -e "$WSDOTS_STATE" ] && [ "$(loglines)" = 1 ] && grep -q "no $1 process above the hook" "$ALOG"; } ||
    fail "$2: $(cat "$WSDOTS_STATE" 2>/dev/null) log '$(cat "$ALOG" 2>/dev/null)'"
  rm -f "$ALOG"
}
rm -f "$ALOG"
under v/other/2.1.341 -- "$WSDOTS_HELPER" running
no_agent claude "under 2.1.341 started as .../other/2.1.341"
under claude codex -- "$WSDOTS_HELPER" running
no_agent claude "a Claude hook under codex under claude"
under claude codex -- "$WSDOTS_HELPER" --agent codex running
[ "$(pid_of "codex:$S")" = "$HOSTPID" ] || fail "a Codex hook under codex under claude: $(cat "$WSDOTS_STATE" 2>/dev/null)"
ok "under codex under claude, codex is the agent: a Codex hook gets codex's pid, a Claude hook writes nothing; a 2.1.341 started from elsewhere is no agent"
reset

# 21l. the identity guard: a hook writes only below a process of its agent.
# Another harness that runs the hooks it finds in ~/.claude/settings.json
# (a node process, say) writes nothing; the drop is one log line. Clearing
# needs no agent above: a clear removes only the session's own record.
for agent in claude codex; do
  under node -- "$WSDOTS_HELPER" --agent "$agent" running
  no_agent "$agent" "a $agent hook under node"
  under "$agent" -- "$WSDOTS_HELPER" --agent "$agent" running
  [ "$(pid_of "$agent:$S")" = "$HOSTPID" ] || fail "a $agent hook under $agent: $(cat "$WSDOTS_STATE" 2>/dev/null)"
  jq -c --arg s "$S" '. + {session_id: $s}' <<<"$(ev SessionEnd)" >"$HOSTD/payload"
  under node -- "$WSDOTS_HELPER" --agent "$agent" clear
  [ "$(keys)" = "[]" ] || fail "a $agent SessionEnd under node: $(cat "$WSDOTS_STATE" 2>/dev/null)"
  jq -c --arg s "$S" '. + {session_id: $s}' <<<"$(ev UserPromptSubmit)" >"$HOSTD/payload"
  reset
done
ok "under node a Claude or Codex hook writes nothing and logs one line; under its own agent it writes with that pid; a clear needs no agent above"


# 21m. sub-agents and sessions sharing a process, the core's opt-ins, with
# stub adapters in a copy of the plugin folder. A stub reads session_id,
# event, child (its CHILD), add (a task its running adds to "bg") and new
# (an event only a new session fires) from the payload; its input opens a
# prompt by $child. AGENT_CHILDREN=bg: a session id that no record has but
# a record of the same agent lists in "bg" is that record's child; the
# event goes to the parent's record with $child set. The stub for it keeps
# that opt-in's duty (docs/design.md): only an event a child cannot fire
# creates a record, all others carry the guard $r != null. With $child set
# (so, or by the adapter's CHILD) a write never creates a record and keeps
# the parent's pid, ws and win; a clear takes only the child out of "bg"
# and "open" (an "input" record left without a prompt becomes what a write
# of done makes of it), and the pid rule keeps the parent. A CHILD without
# a parent record leaves after one jq. AGENT_PID_SESSIONS=many: sessions of
# one process do not drop each other's records.
STB=$(mktemp -d)
cp -r "$(dirname "$REAL")/../bin" "$(dirname "$REAL")/../lib" "$STB/"
cat >"$STB/stub.sh" <<'STUB'
agent_read() {
  local f
  f=$(jq -r '[.session_id // "", .event // "x", .child // "", .add // "", .new == true] | join("\u001f")' <<<"$payload" 2>/dev/null)
  IFS=$US read -r SID EVENT CHILD ADD NEW <<<"$f"
}
agent_event() {
  case $1 in
  running) write_state running '$open' "$GUARD" null '($tasks + (if $add == "" then [] else [$add] end) | unique)' --arg add "$ADD" --argjson new "$NEW" ;;
  input) write_state input '$open + [{by: $child, tool: "t", at: $at}]' "$GUARD" null '$tasks' --arg add "$ADD" --argjson new "$NEW" ;;
  clear) clear_record ;;
  esac
}
STUB
for a in stubbg stubchild stubmany stubodd stubodd2; do
  printf '%s events - %s ~/.%s - f -\n' "$a" "$a" "$a" >>"$STB/lib/agents/registry"
  cp "$STB/stub.sh" "$STB/lib/agents/$a.sh"
done
for a in stubchild stubmany stubodd stubodd2; do echo 'GUARD=true' >>"$STB/lib/agents/$a.sh"; done
printf '%s\n' 'AGENT_CHILDREN=bg' "GUARD='\$new or \$r != null'" >>"$STB/lib/agents/stubbg.sh"
echo 'AGENT_PID_SESSIONS=many' >>"$STB/lib/agents/stubmany.sh"
echo 'AGENT_CHILDREN=yes' >>"$STB/lib/agents/stubodd.sh"
echo 'AGENT_PID_SESSIONS=2' >>"$STB/lib/agents/stubodd2.sh"
stb() { # stb <agent> <subcommand> <payload>
  jq -c . <<<"$3" | AGENT_ALERT_AGENT_PID=${STB_PID:-$$} "$STB/bin/omarchy-agent-alert" --agent "$1" "$2" ||
    fail "the stub $1 $2 exited non-zero"
}
rec() { jq -c --arg k "$1" '.sessions[$k] | if . == null then null else {state, open: [.open[] | {by, tool}], bg} end' "$WSDOTS_STATE" 2>/dev/null; }
place() { jq -c --arg k "$1" '.sessions[$k] | [.pid, .ws, .win]' "$WSDOTS_STATE" 2>/dev/null; }
reset
# AGENT_CHILDREN=bg
stb stubbg running '{"session_id": "P", "add": "C", "new": true}'
P_PLACE=$(place stubbg:P)
stb stubbg running '{"session_id": "D"}'
[ "$(keys)" = '["stubbg:P"]' ] || fail "AGENT_CHILDREN=bg, a child's event before it is in bg: keys $(keys)"
sleep 30 & CPID=$!
seed_more() { jq --arg p "$CPID" '.sessions["stubbg:X"] = {agent: "stubbg", state: "running", at: (now | floor), pid: ($p | tonumber), ws: [7], win: ["xxx"], open: [], bg: []}' "$WSDOTS_STATE" >"$WSDOTS_STATE.t" && mv "$WSDOTS_STATE.t" "$WSDOTS_STATE"; }
seed_more
STB_PID=$CPID stb stubbg input '{"session_id": "C"}'
[ "$(keys)" = '["stubbg:P","stubbg:X"]' ] || fail "AGENT_CHILDREN=bg, the child's event: keys $(keys)"
[ "$(rec stubbg:P)" = '{"state":"input","open":[{"by":"C","tool":"t"}],"bg":["C"]}' ] || fail "AGENT_CHILDREN=bg, the child's prompt: $(rec stubbg:P)"
[ "$(place stubbg:P)" = "$P_PLACE" ] || fail "AGENT_CHILDREN=bg, a child's write from another process changed the parent's pid, ws, win: $(place stubbg:P), was $P_PLACE"
kill "$CPID" 2>/dev/null; wait "$CPID" 2>/dev/null
stb stubchild clear '{"session_id": "Z"}'   # any locked write prunes records of dead processes
[ "$(keys)" = '["stubbg:P"]' ] || fail "AGENT_CHILDREN=bg, after the child's process ended: keys $(keys)"
stb stubbg running '{"session_id": "P", "add": "E"}'
stb stubbg input '{"session_id": "C"}'
AT0=$(jq '.sessions["stubbg:P"].at' "$WSDOTS_STATE")
rm -f "$SND_LOG"
AGENT_ALERT_NOW=$((AT0 + 7)) loud stb stubbg clear '{"session_id": "C"}'
[ "$(rec stubbg:P)" = '{"state":"running","open":[],"bg":["E"]}' ] || fail "AGENT_CHILDREN=bg, the child's clear, other work in bg: $(rec stubbg:P)"
[ "$(jq '.sessions["stubbg:P"].at' "$WSDOTS_STATE")" = $((AT0 + 7)) ] || fail "AGENT_CHILDREN=bg, the child's clear that ends input: at is $(jq '.sessions["stubbg:P"].at' "$WSDOTS_STATE"), not the clear's time $((AT0 + 7))"
sleep 0.3
[ ! -s "$SND_LOG" ] || fail "AGENT_CHILDREN=bg, the child's clear played a sound: $(cat "$SND_LOG")"
stb stubbg input '{"session_id": "E"}'
stb stubbg clear '{"session_id": "E"}'
[ "$(rec stubbg:P)" = '{"state":"done","open":[],"bg":[]}' ] || fail "AGENT_CHILDREN=bg, the last child's clear: $(rec stubbg:P)"
stb stubbg running '{"session_id": "C"}'
[ "$(keys)" = '["stubbg:P"]' ] || fail "AGENT_CHILDREN=bg, a child's event after it left bg: keys $(keys)"
[ "$(rec stubbg:P)" = '{"state":"done","open":[],"bg":[]}' ] || fail "AGENT_CHILDREN=bg, a child's event after it left bg changed the parent: $(rec stubbg:P)"
stb stubbg running '{"session_id": "P2", "new": true}'
[ "$(keys)" = '["stubbg:P2"]' ] || fail "AGENT_CHILDREN=bg, a new session of the same process (the pid rule): keys $(keys)"
reset
# a record of another agent listing the id in its bg is no parent
seed --argjson claude:Q "$(old running "$(date +%s)" null | jq -c '.agent = "claude" | .bg = ["C2"]')"
stb stubbg running '{"session_id": "C2", "new": true}'
[ "$(keys)" = '["claude:Q","stubbg:C2"]' ] || fail "AGENT_CHILDREN=bg, another agent's bg: keys $(keys)"
reset
ok "AGENT_CHILDREN=bg: a child's events go to its parent's record (its prompt opened by the child, its clear takes it out of bg and open, the parent stays, input without a prompt becomes running or done); a child's write keeps the parent's pid, ws, win and drops no record of its own process; with the opt-in's guard a child's event before or after bg creates nothing; a new session still rolls over; another agent's record is no parent"
# CHILD from the adapter
stb stubchild running '{"session_id": "P", "child": "K"}'
[ ! -e "$WSDOTS_STATE" ] || [ "$(keys)" = '[]' ] || fail "CHILD without a record: keys $(keys)"
stb stubchild running '{"session_id": "P"}'
stb stubchild input '{"session_id": "P", "child": "K"}'
[ "$(rec stubchild:P)" = '{"state":"input","open":[{"by":"K","tool":"t"}],"bg":[]}' ] || fail "CHILD, a prompt: $(rec stubchild:P)"
stb stubchild clear '{"session_id": "P", "child": "K"}'
[ "$(rec stubchild:P)" = '{"state":"done","open":[],"bg":[]}' ] || fail "CHILD, a clear: $(rec stubchild:P)"
stb stubchild clear '{"session_id": "P"}'
[ "$(keys)" = '[]' ] || fail "the session's own clear: keys $(keys)"
# a CHILD without its parent's record: one jq (the unlocked read), then out
CW=$(mktemp -d "${TMPDIR:-/tmp}/wsdots-count.XXXXXX")
for c in awk cat cmp cut date flock grep hyprctl jq mkdir mktemp mv rm sha1sum sort ss tr; do
  real=$(command -v "$c") || real=/bin/true
  printf '#!/bin/sh\necho %s >>"%s/log"\nexec "%s" "$@"\n' "$c" "$CW" "$real" >"$CW/$c"
  chmod +x "$CW/$c"
done
echo '{"sessions":{}}' >"$WSDOTS_STATE"
jq -c . <<<'{"session_id": "P", "child": "K"}' | env -u AGENT_ALERT_CLIENT_MAP PATH="$CW:$PATH" AGENT_ALERT_AGENT_PID=$$ "$STB/bin/omarchy-agent-alert" --agent stubchild running
used=$(sort "$CW/log" | uniq -c | awk '{ printf "%s%s x%s", (NR > 1 ? ", " : ""), $2, $1 }')
rm -rf "$CW"
[ "$used" = "cat x1, jq x2" ] || fail "CHILD without a parent record started: $used (expected cat x1, jq x2: the payload, agent_read, the unlocked read)"
[ "$(keys)" = '[]' ] || fail "CHILD without a parent record: keys $(keys)"
rm -f "$ALOG"
stb stubchild running '{"session_id": "P", "child": "a b"}'
{ [ "$(keys)" = '[]' ] && [ "$(loglines)" = 1 ] && grep -q 'child id' "$ALOG"; } || fail "CHILD 'a b': keys $(keys), log '$(cat "$ALOG" 2>/dev/null)'"
reset
ok "CHILD: no record is created for a child, its prompt is its own, its clear leaves the record; a child id is checked as a session id is"
# AGENT_PID_SESSIONS
stb stubmany running '{"session_id": "A"}'
stb stubmany running '{"session_id": "B"}'
[ "$(keys)" = '["stubmany:A","stubmany:B"]' ] || fail "AGENT_PID_SESSIONS=many: keys $(keys)"
reset
stb stubchild running '{"session_id": "A"}'
stb stubchild running '{"session_id": "B"}'
[ "$(keys)" = '["stubchild:B"]' ] || fail "AGENT_PID_SESSIONS unset (one): keys $(keys)"
reset
ok "AGENT_PID_SESSIONS=many keeps the sessions of one process; without it the newest drops the others"
for a in stubodd stubodd2; do
  rm -f "$ALOG"
  stb "$a" running '{"session_id": "A"}'
  { [ ! -e "$WSDOTS_STATE" ] && grep -q 'not a whole one' "$ALOG"; } || fail "$a: $(cat "$WSDOTS_STATE" 2>/dev/null) log '$(cat "$ALOG" 2>/dev/null)'"
done
rm -rf "$STB" "$ALOG"
ok "AGENT_CHILDREN other than bg, AGENT_PID_SESSIONS other than one or many: no whole adapter"
reset
echo "PASS: tests/helper.sh"
