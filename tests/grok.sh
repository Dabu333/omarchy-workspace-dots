#!/bin/bash
# The Grok Build adapter (lib/agents/grok.sh) and its wiring
# (hooks/grok/hooks/ai-dots.json, installed as ~/.grok/hooks/ai-dots.json).
#
#   tests/grok.sh                 all four parts
#   tests/grok.sh <trace.jsonl>   one trace, with its full timeline
#
# 1. The wiring: exactly the seven events below, each one group with one
#    hook, no matcher, an explicit timeout (Grok gives SessionEnd 1.5 s by
#    default), and the guarded command form of the other agents' wiring.
# 2. Recorded traces of real Grok Build 2.0.21 sessions (tests/fixtures/grok/,
#    trimmed to the fields the adapter reads plus some context) replayed
#    through the helper as wired, with these invariants after every event:
#      A  no stale yellow     C  no lost yellow
#      D  not white while nothing runs
#      E  one record per Grok process
#      S  no record under a subagent's session id
#      Z  no record once the session has ended (at the end of the trace)
#    Ground truth: a permission prompt is pending from its Notification
#    until the next PostToolUse (allow), StopCancelled (deny, Ctrl+C), Stop,
#    UserPromptSubmit or SessionEnd; the main session works from
#    UserPromptSubmit, PreToolUse or PostToolUse until Stop with reason
#    end_turn, StopCancelled or SessionEnd. A payload with subagentType is
#    the subagent's (or the parent's SubagentStart) and changes neither.
# 3. Crafted payloads for what no trace holds, and the sound.
# 4. Cross-fire: Grok also runs the hooks it finds in ~/.claude/settings.json.
#    Under a process chain like Grok's (grok, sh, node), a call in Claude
#    Code's form writes nothing; a call with --agent grok writes with grok's
#    pid; SessionEnd clears without a grok process above (Grok may already
#    be gone from the chain at exit).
#
#   WSDOTS_HELPER   helper under test (default: the checkout's)
set -u
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
need jq setsid
[ -x "$WSDOTS_HELPER" ] || fail "helper not found: $WSDOTS_HELPER"
REPO=${WSDOTS_REPO:-$(cd "$WSDOTS_TESTS_DIR/.." && pwd)}
HELPER=$WSDOTS_HELPER
WIRING=$REPO/hooks/grok/hooks/ai-dots.json

W=$(mktemp -d "${TMPDIR:-/tmp}/wsdots-grok.XXXXXX")
trap 'rm -rf "$W"' EXIT
STATE="$W/state/omarchy/agent-alerts.json"
# hook <second> <subcommand> <payload>: one hook call of one Grok process
hook() {
  printf '%s' "$3" | AGENT_ALERT_NOW=$1 XDG_STATE_HOME="$W/state" \
    AGENT_ALERT_CLIENT_MAP="$$ 2 abc" AGENT_ALERT_AGENT_PID=$$ "$HELPER" --agent grok "$2"
}

# --- 2. one trace -------------------------------------------------------------
replay() {
  local cap=$1 quiet=$2 line sec t0="" t=0 ev payload sid tool subt why ran s
  local main="" state nrec subrec tags n=0 viol=0 busy=0 pending=0
  local -A subs=()
  rm -rf "$W/state"
  while IFS= read -r line; do
    sec=$(($(jq -r '.t_ns' <<<"$line") / 1000000000))
    [ -n "$t0" ] || t0=$sec
    t=$((sec - t0))
    payload=$(jq -c '.payload' <<<"$line")
    IFS=$'\t' read -r ev sid tool subt why < <(jq -r '[.hook_event_name, .session_id, (.tool_name // "-"),
      (.subagentType // "-"), (.reason // .notification_type // "-")] | @tsv' <<<"$payload")
    ran=""
    while IFS= read -r s; do
      [ -n "$s" ] || continue
      # shellcheck disable=SC2086 # the subcommand's words
      printf '%s' "$payload" | AGENT_ALERT_NOW=$sec XDG_STATE_HOME="$W/state" \
        AGENT_ALERT_CLIENT_MAP="$$ 2 abc" AGENT_ALERT_AGENT_PID=$$ "$HELPER" $s
      ran=${s##* }
    done < <(jq -r --arg e "$ev" "$WSDOTS_HELPER_SUB"'(.hooks[$e] // [])[] | .hooks[].command | helper_sub' "$WIRING")

    # ground truth
    if [ "$subt" != - ]; then
      [ "$ev" = SubagentStart ] || subs[$sid]=1
    else
      case $ev in
      UserPromptSubmit) busy=1 pending=0 ;;
      PreToolUse) busy=1 ;;
      PostToolUse) busy=1 pending=0 ;;
      Notification) [ "$why" != permission_prompt ] || pending=1 ;;
      Stop) [ "$why" != end_turn ] || busy=0 pending=0 ;;
      StopCancelled | SessionEnd) busy=0 pending=0 ;;
      esac
      main=$sid
    fi
    n=$((n + 1))

    state=$(jq -r --arg s "${main:-}" '.sessions["grok:" + $s].state // "none"' "$STATE" 2>/dev/null) || state=none
    nrec=$(jq '.sessions | length' "$STATE" 2>/dev/null) || nrec=0
    subrec=0
    for s in "${!subs[@]}"; do
      [ "$(jq --arg s "$s" '.sessions | has("grok:" + $s)' "$STATE" 2>/dev/null)" != true ] || subrec=1
    done
    tags=""
    [ "$pending" = 0 ] && [ "$state" = input ] && tags+=" A:stale-yellow"
    [ "$pending" = 1 ] && [ "$state" != input ] && tags+=" C:prompt-pending-but-not-yellow"
    [ "$busy" = 0 ] && [ "$pending" = 0 ] && [ "$state" = running ] && tags+=" D:white-while-nothing-runs"
    [ "$nrec" -gt 1 ] && tags+=" E:$nrec-records-for-one-process"
    [ "$subrec" = 1 ] && tags+=" S:a-record-for-a-subagent"
    [ -z "$tags" ] || viol=1
    if [ "$quiet" != 1 ] || [ -n "$tags" ]; then
      printf '%5ss  %-17s %-21s %-8s %-10s %-8s -> %-7s pending=%s %s%s\n' "$t" "$ev" "${tool}" "${sid:0:8}" \
        "${why}" "${ran:+[$ran]}" "$state" "$pending" "$([ "$busy" = 1 ] && echo busy || echo idle)" "${tags:+  <==$tags}"
    fi
  done < <(jq -c 'select(.payload.hook_event_name != null)' "$cap")
  nrec=$(jq '.sessions | length' "$STATE" 2>/dev/null) || nrec=0
  [ "$nrec" = 0 ] || { echo "Z: $nrec record(s) left after the session ended: $(jq -c .sessions "$STATE")"; viol=1; }
  REPLAYED=$n
  [ "$n" -gt 0 ] && [ "$viol" = 0 ]
}

if [ "$#" -gt 0 ]; then
  [ -r "$1" ] || fail "cannot read trace: $1"
  if replay "$1" 0; then echo "GREEN: $1 ($REPLAYED events)"; exit 0; fi
  echo "RED: $1"
  exit 1
fi

# --- 1. the wiring ----------------------------------------------------------------
[ -f "$WIRING" ] || fail "no wiring at ${WIRING#"$REPO"/}"
WANT='Notification input
PostToolUse running
PreToolUse running
SessionEnd clear
Stop done
StopCancelled clear
UserPromptSubmit running'
[ "$(jq -r 'keys | join(" ")' "$WIRING")" = hooks ] || fail "the wiring has other top-level keys than hooks: $(jq -c keys "$WIRING")"
got=$(jq -r "$WSDOTS_HELPER_SUB"'.hooks | to_entries[] | "\(.key) \(.value[0].hooks[0].command | helper_sub | sub("^--agent grok "; ""))"' "$WIRING" | LC_ALL=C sort)
[ "$got" = "$WANT" ] || fail "the wiring's events and states are not the table: $got"
[ "$(jq '[.hooks[] | length == 1 and (.[0].hooks | length) == 1 and (.[0] | has("matcher") | not)] | all' "$WIRING")" = true ] ||
  fail "an event with more than one group or hook, or with a matcher"
[ "$(jq '[.hooks[][].hooks[] | (.timeout | type) == "number" and .timeout > 1.5 and .timeout <= 10 and .type == "command"] | all' "$WIRING")" = true ] ||
  fail "a hook without type command or without an explicit timeout above Grok's 1.5 s default (at most 10)"
# The command form of the Codex wiring, with grok and the state: the helper
# only when it is there, and never a non-zero exit back to Grok.
form=$(jq -r '.UserPromptSubmit[0].hooks[0].command' "$REPO/hooks/codex-hooks.json")
while read -r event sub; do
  want=${form//--agent codex running/--agent grok $sub}
  [ "$(jq -r --arg e "$event" '.hooks[$e][0].hooks[0].command' "$WIRING")" = "$want" ] ||
    fail "$event: the command is not the guarded form: $want"
done <<<"$WANT"
ok "the wiring: seven events, one hook each, no matcher, explicit timeouts, the guarded helper call with --agent grok"

# --- 2. the recorded traces -------------------------------------------------------
nf=0
for f in "$WSDOTS_TESTS_DIR"/fixtures/grok/*.jsonl; do
  [ -e "$f" ] || fail "no traces in $WSDOTS_TESTS_DIR/fixtures/grok"
  out=$(replay "$f" 1) || { printf '%s\n' "$out"; fail "grok/$(basename "$f") breaks an invariant (above), or holds no event"; }
  ok "grok/$(basename "$f"): replayed $(jq -c 'select(.payload.hook_event_name != null)' "$f" | wc -l) events, A/C/D/E/S/Z hold"
  nf=$((nf + 1))
done
! grep -qE '/home/|/Users/' "$WSDOTS_TESTS_DIR"/fixtures/grok/*.jsonl || fail "a fixture holds a home path"

# --- 3. crafted payloads ----------------------------------------------------------
S=unit-grok
rm -rf "$W/state"
ev() { jq -nc --arg s "$S" --arg e "$1" '{session_id: $s, sessionId: $s, hook_event_name: $e} + ($ARGS.positional[0] // {})' --jsonargs "${2:-{\}}"; }
rec() { jq -c --arg k "grok:$S" '.sessions[$k] | if . == null then "none" else [.state, (.open | length)] end' "$STATE" 2>/dev/null || echo '"none"'; }
is() { [ "$(rec)" = "$1" ] || fail "$2: record is $(rec), expected $1"; }
PROMPT='{"notification_type":"permission_prompt","notificationType":"permission_prompt"}'

# the turn: running, yellow on the prompt, white on allow, green at the end
hook 100 running "$(ev UserPromptSubmit)"
is '["running",0]' "UserPromptSubmit"
hook 101 running "$(ev PreToolUse '{"tool_name":"write"}')"
hook 101 input "$(ev Notification "$PROMPT")"
is '["input",1]' "a permission prompt"
hook 102 input "$(ev Notification "$PROMPT")"
is '["input",1]' "the same prompt notified again"
hook 120 running "$(ev PostToolUse '{"tool_name":"write"}')"
is '["running",0]' "the allowed tool finished"
hook 121 "done" "$(ev Stop '{"reason":"end_turn"}')"
is '["done",0]' "Stop end_turn"
ok "a turn: running, yellow on a permission prompt, white once the allowed tool ran, green at end_turn"

# only permission_prompt lights yellow; the camelCase field alone counts too
hook 130 running "$(ev UserPromptSubmit)"
for t in task_complete agent_error idle_prompt ""; do
  hook 131 input "$(ev Notification "$(jq -nc --arg t "$t" '{notification_type: $t, notificationType: $t}')")"
  is '["running",0]' "a Notification of type '$t'"
done
hook 132 input "$(ev Notification '{"message":"Tool permission requested"}')"
is '["running",0]' "a Notification without a type"
hook 133 input "$(ev Notification '{"notificationType":"permission_prompt"}')"
is '["input",1]' "permission_prompt in notificationType only"
ok "only a permission_prompt Notification lights yellow (either spelling of the field)"

# deny and Ctrl+C: StopCancelled ends the turn without done: no record
hook 140 clear "$(ev StopCancelled '{"reason":"permission_rejected","cancelledBy":"user"}')"
is '"none"' "StopCancelled after a deny"
hook 150 running "$(ev UserPromptSubmit)"
hook 151 running "$(ev PreToolUse '{"tool_name":"run_terminal_command"}')"
hook 155 clear "$(ev StopCancelled '{"reason":"user_interrupt","cancelledBy":"user"}')"
is '"none"' "StopCancelled after Ctrl+C"
ok "StopCancelled (deny, Ctrl+C) leaves the session idle: no record"

# exit: Stop shutdown never writes, in either order with SessionEnd
hook 160 running "$(ev UserPromptSubmit)"
hook 161 "done" "$(ev Stop '{"reason":"shutdown"}')"
is '["running",0]' "Stop shutdown on a running record"
hook 162 clear "$(ev SessionEnd '{"reason":"shutdown"}')"
is '"none"' "SessionEnd"
hook 162 "done" "$(ev Stop '{"reason":"shutdown"}')"
is '"none"' "Stop shutdown after SessionEnd"
for r in "" max_tokens; do
  hook 163 "done" "$(ev Stop "$(jq -nc --arg r "$r" '{reason: $r}')")"
  is '"none"' "Stop with reason '$r'"
done
ok "only Stop end_turn means done: the shutdown Stop that races SessionEnd writes nothing"

# a subagent (own session id, subagentType) writes nothing and drops no record
hook 170 running "$(ev UserPromptSubmit)"
SUBP='{"subagentType":"general-purpose"}'
for e in "UserPromptSubmit running" "PreToolUse running" "PostToolUse running" "Notification input" "Stop done" "StopCancelled clear" "SessionEnd clear"; do
  read -r name st <<<"$e"
  p=$(jq -c --argjson n "$PROMPT" '.session_id = "unit-grok-sub" | .sessionId = .session_id | . + $n + {reason: "end_turn"}' <<<"$(ev "$name" "$SUBP")")
  hook 171 "$st" "$p"
  [ "$(jq -c '.sessions | keys' "$STATE")" = '["grok:unit-grok"]' ] || fail "a subagent's $name changed the records: $(jq -c .sessions "$STATE")"
  p=$(jq -c --argjson n "$PROMPT" '. + $n + {reason: "end_turn"}' <<<"$(ev "$name" "$SUBP")")
  hook 171 "$st" "$p"
  is '["running",0]' "a $name with subagentType under the parent's session id"
done
ok "a payload with subagentType writes nothing: no record of its own, the parent's untouched"

# what is not wired writes nothing: pairs outside the table, other events,
# hookEventName (snake_case) without hook_event_name
hook 180 clear "$(ev SessionEnd)"
hook 181 "done" "$(ev UserPromptSubmit)"
hook 181 running "$(ev Stop '{"reason":"end_turn"}')"
hook 181 input "$(ev PreToolUse)"
hook 181 error "$(ev Stop '{"reason":"end_turn"}')"
hook 181 running "$(ev SessionStart)"
hook 181 running "$(ev SubagentStart "$SUBP")"
hook 181 running "$(ev PermissionDenied)"
hook 181 running "$(jq -nc --arg s "$S" '{session_id: $s, hookEventName: "user_prompt_submit"}')"
hook 181 running "$(jq -nc '{sessionId: "unit-grok", hook_event_name: "UserPromptSubmit"}')"
[ "$(jq -c .sessions "$STATE")" = '{}' ] || fail "an unwired call wrote: $(cat "$STATE")"
ok "a call outside the event table, the snake_case hookEventName, a payload without session_id: nothing written"

# the sound: done at end_turn, request on a prompt; none on cancel or clear
SND=$W/sounds
mkdir -p "$SND"
: >"$SND/done.mp3"
: >"$SND/request.mp3"
# the player: a stub paplay, first on PATH (the first player the helper tries)
mkdir -p "$W/players"
printf '#!/bin/bash\nprintf "%%s\\n" "${1##*/}" >>"%s/player.log"\n' "$W" >"$W/players/paplay"
chmod +x "$W/players/paplay"
loud() { AGENT_ALERT_SOUND='' PATH="$W/players:$PATH" AGENT_ALERT_SOUND_DIR=$SND hook "$@"; }
heard() { # heard <file>|"" <what>
  [ -z "$1" ] || wait_for 5 "$2" test -s "$W/player.log" || true
  sleep 0.3
  [ "$(paste -sd' ' "$W/player.log" 2>/dev/null)" = "$1" ] || fail "$2: the player got '$(paste -sd' ' "$W/player.log" 2>/dev/null)', not '$1'"
  : >"$W/player.log"
}
rm -rf "$W/state"
loud 190 running "$(ev UserPromptSubmit)"
heard "" "UserPromptSubmit"
loud 191 input "$(ev Notification "$PROMPT")"
heard request.mp3 "a permission prompt"
loud 192 clear "$(ev StopCancelled '{"reason":"permission_rejected"}')"
heard "" "StopCancelled"
loud 193 running "$(ev UserPromptSubmit)"
loud 194 "done" "$(ev Stop '{"reason":"end_turn"}')"
heard done.mp3 "Stop end_turn"
loud 195 "done" "$(ev Stop '{"reason":"shutdown"}')"
loud 195 clear "$(ev SessionEnd)"
heard "" "exit"
ok "sound: request on a prompt, done at end_turn; silent on StopCancelled and at exit"

# --- 4. cross-fire ----------------------------------------------------------------
# A chain of hosts, outermost first, each bash under a name (a symlink), so
# its comm is that name; run detached (setsid), so no process of this test
# (an agent this test runs under, say) is above it. Grok's chain: grok, sh
# (a launcher), node (the hook host), then the hook's sh.
H=$W/hosts
mkdir -p "$H"
cat >"$H/run.sh" <<'RUN'
d=$1; shift
[ -n "${AGENT_ALERT_CLIENT_MAP:-}" ] || export AGENT_ALERT_CLIENT_MAP="$$ 2 abc"
read -r c </proc/$$/comm
echo "$c $$" >>"$d/chain"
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
    ln -sfn "$BASH" "$H/$h"
  done
  rm -f "$H/pid" "$H/done" "$H/chain"
  XDG_STATE_HOME="$W/state" AGENT_ALERT_CLIENT_MAP="" HYPRLAND_INSTANCE_SIGNATURE="" setsid -f "$H/$1" "$H/run.sh" "$H" "${@:2}" </dev/null >/dev/null 2>&1
  wait_for 5 "the helper under $*" test -s "$H/done" || fail "the helper under $* did not finish within 5 s"
}
rm -rf "$W/state"
ev UserPromptSubmit >"$H/payload"
under grok sh node sh -- "$HELPER" running
under grok sh node sh -- "$HELPER" --agent claude running
under claude grok sh node sh -- "$HELPER" running
[ ! -e "$STATE" ] || [ "$(jq -c .sessions "$STATE")" = '{}' ] || fail "a Claude hook under grok wrote: $(cat "$STATE")"
[ "$(grep -c "no claude process above the hook" "$W/state/omarchy/agent-alert.log")" = 3 ] || fail "the three Claude hooks under grok did not log one drop each"
grokpid() { jq -r --arg k "grok:$S" '.sessions[$k].pid // "none"' "$STATE" 2>/dev/null || echo none; }
under grok sh node sh -- "$HELPER" --agent grok running
[ "$(grokpid)" = "$(awk '$1 == "grok" { print $2 }' "$H/chain")" ] ||
  fail "a Grok hook under grok: record $(cat "$STATE" 2>/dev/null), chain $(paste -sd' ' "$H/chain"), log $(cat "$W/state/omarchy/agent-alert.log" 2>/dev/null)"
ev SessionEnd >"$H/payload"
under node sh -- "$HELPER" --agent grok clear
[ "$(jq -c .sessions "$STATE")" = '{}' ] || fail "SessionEnd without grok above did not clear: $(cat "$STATE")"
ok "cross-fire: under grok a Claude hook writes nothing and logs the drop, a Grok hook writes with grok's pid; SessionEnd clears without grok above"

echo "PASS: tests/grok.sh ($nf traces)"
