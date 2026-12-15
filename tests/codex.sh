#!/bin/bash
# The Codex adapter (lib/agents/codex.sh) and its wiring (hooks/codex-hooks.json).
#
#   tests/codex.sh                 all three parts
#   tests/codex.sh <trace.jsonl>   one trace, with its full timeline
#
# 1. The wiring is frozen. Codex runs a hook only after the user has reviewed
#    it, and remembers the review as a hash over the entry's event, matcher,
#    command, timeout, async flag and status message. Any change to one of
#    them makes every user review the hook again, so the hashes of the
#    repo's entries, computed as Codex 0.175.0 does (sha256 over the entry as
#    compact JSON with sorted keys; SessionEnd and Interrupt with a timeout of
#    at most 3), must equal the ones written down here. The recipe was
#    checked against hashes Codex itself stored.
# 2. Recorded traces of real Codex sessions (tests/fixtures/codex/, see
#    tests/fixtures/README.md) replayed through the helper as wired, with
#    the invariants of tests/replay.sh checked after every event:
#      A  no stale yellow    B  not finished while a subagent runs
#      C  no lost yellow     D  not white while nothing runs
#      E  one record per Codex process
#    Ground truth: an approval prompt is pending from PermissionRequest until
#    the same thread's PostToolUse of that tool, the user's next prompt, the
#    end of the thread's turn (Stop, Interrupt, SubagentStop), or an Esc (a
#    {"key":"esc"} line; no hook has seen it until Interrupt, so A waits). A
#    question is pending from the main thread's PreToolUse of
#    request_user_input until the main thread's next event: outside plan mode
#    Codex refuses the tool and no payload says so, a known limit.
# 3. Crafted payloads for what no trace holds.
#
#   WSDOTS_HELPER   helper under test (default: the checkout's)
set -u
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
need jq sha256sum
[ -x "$WSDOTS_HELPER" ] || fail "helper not found: $WSDOTS_HELPER"
REPO=${WSDOTS_REPO:-$(cd "$WSDOTS_TESTS_DIR/.." && pwd)}
HELPER=$WSDOTS_HELPER
WIRING=$REPO/hooks/codex-hooks.json

W=$(mktemp -d "${TMPDIR:-/tmp}/wsdots-codex.XXXXXX")
trap 'rm -rf "$W"' EXIT
STATE="$W/state/omarchy/agent-alerts.json"
# hook <second> <subcommand> <payload>: one hook call of one Codex process
hook() {
  printf '%s' "$3" | AGENT_ALERT_NOW=$1 XDG_STATE_HOME="$W/state" \
    AGENT_ALERT_CLIENT_MAP="$$ 2 abc" AGENT_ALERT_AGENT_PID=$$ "$HELPER" --agent codex "$2"
}

# --- 2. one trace -------------------------------------------------------------
replay() {
  local cap=$1 quiet=$2 line t_ns sec t0="" t=0 key ev payload sid="" tool agent who sub ran k
  local state np na nd nrec tags n=0 viol=0 main_busy=0
  local -A pending=() agents=() denied=()
  rm -rf "$W/state"
  while IFS= read -r line; do
    t_ns=$(jq -r '.t_ns' <<<"$line")
    sec=$((t_ns / 1000000000))
    [ -n "$t0" ] || t0=$sec
    t=$((sec - t0))
    key=$(jq -r '.key // ""' <<<"$line")
    if [ -n "$key" ]; then
      ev="key $key" tool="" agent="" ran=""
      if [ "$key" = esc ]; then
        # the dialog on screen is declined (one at a time in these traces)
        for k in "${!pending[@]}"; do denied[${k%%|*}]=1; unset "pending[$k]"; done
      fi
    else
      payload=$(jq -c '.payload' <<<"$line")
      IFS=$'\t' read -r ev sid tool agent < <(jq -r '[.hook_event_name, .session_id, (.tool_name // "-"), (.agent_id // "-")] | @tsv' <<<"$payload")
      [ "$agent" != - ] || agent=""
      who=${agent:-main}
      ran=""
      while IFS= read -r sub; do
        [ -n "$sub" ] || continue
        # shellcheck disable=SC2086 # the subcommand's words
        printf '%s' "$payload" | AGENT_ALERT_NOW=$sec XDG_STATE_HOME="$W/state" \
          AGENT_ALERT_CLIENT_MAP="$$ 2 abc" AGENT_ALERT_AGENT_PID=$$ "$HELPER" $sub
        ran=${sub##* }
      done < <(jq -r --arg e "$ev" "$WSDOTS_HELPER_SUB"'(.[$e] // [])[] | .hooks[].command | helper_sub' "$WIRING")

      # ground truth
      unset "denied[$who]"
      [ -n "$agent" ] || unset "pending[main|?]"
      case $ev in
      UserPromptSubmit) pending=(); denied=(); main_busy=1 ;;
      PreToolUse)
        [ -n "$agent" ] || main_busy=1
        [ -n "$agent" ] || [ "$tool" != request_user_input ] || pending["main|?"]=1 ;;
      PermissionRequest) pending["$who|$tool"]=1; [ -n "$agent" ] || main_busy=1 ;;
      PostToolUse) unset "pending[$who|$tool]"; [ -n "$agent" ] || main_busy=1 ;;
      SubagentStart) agents[$agent]=1 ;;
      SubagentStop | Stop | Interrupt)
        if [ "$ev" = SubagentStop ]; then unset "agents[$agent]"; else main_busy=0; fi
        for k in "${!pending[@]}"; do [ "${k%%|*}" != "$who" ] || unset "pending[$k]"; done ;;
      SessionEnd) pending=(); denied=(); agents=(); main_busy=0 ;;
      esac
      n=$((n + 1))
    fi

    state=$(jq -r --arg s "$sid" '.sessions["codex:" + $s].state // "none"' "$STATE" 2>/dev/null) || state=none
    nrec=$(jq '.sessions | length' "$STATE" 2>/dev/null) || nrec=0
    np=${#pending[@]} na=${#agents[@]} nd=${#denied[@]}
    tags=""
    [ "$np" -eq 0 ] && [ "$nd" -eq 0 ] && [ "$state" = input ] && tags+=" A:stale-yellow"
    [ "$na" -gt 0 ] && { [ "$state" = done ] || [ "$state" = none ]; } && tags+=" B:finished-while-agent-runs"
    [ "$np" -gt 0 ] && [ "$state" != input ] && tags+=" C:prompt-pending-but-not-yellow"
    [ "$state" = running ] && [ "$main_busy" = 0 ] && [ "$na" -eq 0 ] && [ "$np" -eq 0 ] && tags+=" D:white-while-nothing-runs"
    [ "$nrec" -gt 1 ] && tags+=" E:$nrec-records-for-one-process"
    [ -z "$tags" ] || viol=1
    if [ "$quiet" != 1 ] || [ -n "$tags" ]; then
      printf '%5ss  %-18s %-24s %-9s %-8s -> %-7s pending=%s agents=%s main=%s%s\n' "$t" "$ev" "${tool:--}" "${agent:0:8}" \
        "${ran:+[$ran]}" "$state" "$np" "$na" "$([ "$main_busy" = 1 ] && echo busy || echo idle)" "${tags:+  <==$tags}"
    fi
  done < <(jq -c 'select(.payload.hook_event_name != null or .key != null)' "$cap")
  REPLAYED=$n
  [ "$n" -gt 0 ] && [ "$viol" = 0 ]
}

if [ "$#" -gt 0 ]; then
  [ -r "$1" ] || fail "cannot read trace: $1"
  if replay "$1" 0; then echo "GREEN: $1 ($REPLAYED events)"; exit 0; fi
  echo "RED: $1"
  exit 1
fi

# --- 1. the wiring is frozen ----------------------------------------------------
# <event> <subcommand> <sha256 of the entry as Codex hashes it>
FROZEN='UserPromptSubmit running ed8efc51198fb0ae24b21edb84c3beaa7bec1f2dca928157aee863d542d107d9
PreToolUse running 9483bf8d6ecaff57f709661252d1f39ccf90d394268527118e5f0c91aa1c27d8
PostToolUse running 8a3ac335ddca2c035b8e3b0e3f075f5e815808c5a3724b67ff23f2f6bd56b180
SubagentStart running ba35d65e7b1d1315ad6305232b0945e76f75f41ea8fcba1f6182404386fda4ee
PermissionRequest input bcfa58914f6321e87a1aeb0afd2d4b22902fc7a536b7849f5c1fefc7d110a7fb
Stop done a226e21c32798ef5f6b1c75534b6332a961243fe9c7b572b6b10fbef1478798e
SubagentStop done 8b01a4b9ed87904ec030d08a3b208dc161b1cbc200ad7daeced7ecf41eb117b0
Interrupt done 3bf599bae598042995e7ce383193c0936913a6fb9f7865d247b05f63e7f13b74
SessionEnd clear be81b27bfe6dc62d408be93c3491a0d0f9f8dd264b8270b87c611a1bcb6294cd'
snake() { sed -E 's/([a-z])([A-Z])/\1_\2/g' <<<"$1" | tr '[:upper:]' '[:lower:]'; }
[ "$(jq -r 'keys | join(" ")' "$WIRING")" = "$(awk '{ print $1 }' <<<"$FROZEN" | sort | xargs)" ] ||
  fail "hooks/codex-hooks.json wires other events than the frozen list: $(jq -c keys "$WIRING")"
while read -r event sub want; do
  [ "$(jq -r --arg e "$event" '.[$e] | length, (.[0].hooks | length)' "$WIRING" | xargs)" = "1 1" ] ||
    fail "$event: not exactly one group with one hook"
  [ "$(jq -r --arg e "$event" "$WSDOTS_HELPER_SUB"'.[$e][0].hooks[0].command | helper_sub' "$WIRING")" = "--agent codex $sub" ] ||
    fail "$event does not call the helper with '--agent codex $sub'"
  got=$(jq -cS --arg e "$event" --arg name "$(snake "$event")" '.[$e][0]
      | {event_name: $name, hooks: [.hooks[0] | {async: false} + .
          | if $e == "SessionEnd" or $e == "Interrupt" then .timeout |= ([., 3] | min) else . end]}
        + (if .matcher then {matcher} else {} end)' "$WIRING" | tr -d '\n' | sha256sum)
  [ "${got%% *}" = "$want" ] ||
    fail "$event: the entry's hash is ${got%% *}, not the frozen $want: every user would have to review the hook again"
done <<<"$FROZEN"
ok "the nine Codex hook entries hash to their frozen values (no new trust review on update)"

# --- 2. the recorded traces -------------------------------------------------------
nf=0
for f in "$WSDOTS_TESTS_DIR"/fixtures/codex/*.jsonl; do
  [ -e "$f" ] || fail "no traces in $WSDOTS_TESTS_DIR/fixtures/codex"
  out=$(replay "$f" 1) || { printf '%s\n' "$out"; fail "codex/$(basename "$f") breaks an invariant (above), or holds no event"; }
  # replay ran in a subshell: count the events again for the line
  ok "codex/$(basename "$f"): replayed $(jq -c 'select(.payload.hook_event_name != null)' "$f" | wc -l) events, A/B/C/D/E hold"
  nf=$((nf + 1))
done

# --- 3. crafted payloads ----------------------------------------------------------
S=unit-codex
rm -rf "$W/state"
ev() { jq -nc --arg s "$S" --arg e "$1" '{session_id: $s, hook_event_name: $e} + ($ARGS.positional[0] // {})' --jsonargs "${2:-{\}}"; }
rec() { jq -c '.sessions["codex:unit-codex"] | [.state, (.open | map(.by)), .bg]' "$STATE" 2>/dev/null; }
is() { [ "$(rec)" = "$1" ] || fail "$2: record is $(rec), expected $1"; }
CALL_A='{"tool_name":"Bash","tool_input":{"command":"a"}}'
CALL_B='{"tool_name":"Bash","tool_input":{"command":"b"}}'
ASK_A='{"tool_name":"Bash","tool_input":{"command":"a","description":"why"}}'
sub() { jq -c --arg a "$1" '. + {agent_id: $a, agent_type: "default"}' <<<"$2"; }

# two calls of one batch: the sibling's start and end leave the prompt open
hook 100 running "$(ev UserPromptSubmit)"
hook 101 running "$(ev PreToolUse "$CALL_A")"
hook 101 input "$(ev PermissionRequest "$ASK_A")"
hook 101 running "$(ev PreToolUse "$CALL_B")"
hook 102 running "$(ev PostToolUse "$CALL_B")"
is '["input",[""],[""]]' "a sibling call of the batch started and finished"
hook 103 running "$(ev PostToolUse "$CALL_A")"
is '["running",[],[""]]' "the approved call finished"
# a decline that lets the turn go on fires no hook: the next tool call closes it
hook 110 input "$(ev PermissionRequest "$ASK_A")"
hook 115 running "$(ev PreToolUse "$CALL_B")"
is '["running",[],[""]]' "the next tool call, 5 s after a prompt"
ok "an approval prompt outlives its batch siblings and closes on its own call or the thread's next one"

# two subagents: green only when the last has stopped, in either order
hook 120 running "$(sub a1 "$(ev SubagentStart)")"
hook 120 running "$(sub a2 "$(ev SubagentStart)")"
hook 121 "done" "$(ev Stop)"
is '["running",[],["a1","a2"]]' "Stop while two subagents run"
hook 122 input "$(sub a1 "$(ev PermissionRequest "$ASK_A")")"
is '["input",["a1"],["a1","a2"]]' "a subagent's approval prompt"
hook 123 "done" "$(sub a2 "$(ev SubagentStop)")"
is '["input",["a1"],["a1"]]' "the other subagent stopped"
hook 124 "done" "$(sub a1 "$(ev SubagentStop)")"
is '["done",[],[]]' "the last subagent stopped"
ok "the dot stays white while any subagent works, and a subagent's prompt is its own"

# Interrupt ends the main thread's turn only; a subagent without an end event
# is forgotten at the next prompt and listed again by its next tool event
hook 130 running "$(ev UserPromptSubmit)"
hook 130 running "$(sub a3 "$(ev SubagentStart)")"
hook 131 "done" "$(ev Interrupt)"
is '["running",[],["a3"]]' "Interrupt while a subagent runs"
hook 140 running "$(ev UserPromptSubmit)"
hook 141 "done" "$(ev Stop)"
is '["done",[],[]]' "a turn after a subagent that never reported its end"
hook 142 running "$(sub a3 "$(ev PreToolUse "$CALL_A")")"
is '["running",[],["a3"]]' "that subagent's next tool call"
hook 143 "done" "$(sub a3 "$(ev SubagentStop)")"
is '["done",[],[]]' "and its SubagentStop"
ok "a subagent that reports no end is dropped by the next prompt and comes back with its next tool call"

# what is not wired writes nothing: a pair of subcommand and event outside
# the table, a subagent event without an agent_id, SubagentStop without a record
hook 150 clear "$(ev SessionEnd)"
[ "$(jq -c .sessions "$STATE")" = '{}' ] || fail "SessionEnd left $(cat "$STATE")"
hook 151 "done" "$(sub a4 "$(ev SubagentStop)")"
hook 151 "done" "$(ev UserPromptSubmit)"
hook 151 running "$(ev Stop)"
hook 151 error "$(ev Stop)"
hook 151 running "$(ev SubagentStart)"
hook 151 running "$(ev SessionStart)"
[ "$(jq -c .sessions "$STATE")" = '{}' ] || fail "an unwired call wrote: $(cat "$STATE")"
ok "SessionEnd clears; a call outside the event table writes nothing"

echo "PASS: tests/codex.sh ($nf traces)"
