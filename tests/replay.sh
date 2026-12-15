#!/bin/bash
# Real hook traces replayed through the helper, invariants checked per event.
#
#   tests/replay.sh                 every trace in tests/fixtures/, one ok: line
#                                   each; stops at the first that breaks an
#                                   invariant and prints its violations
#   tests/replay.sh <trace.jsonl>   one trace, with its full timeline
#
# Replays a hook trace captured from a real Claude Code session (one line per
# hook event: {"t_ns": <epoch ns>, "payload": {...}}, written by
# tests/capture.sh; tests/fixtures/README.md lists the fixtures) through the
# helper, deterministically and in seconds:
#   - a `date` shim hands the helper the event's own capture second as NOW,
#     so the 2 s freshness rule and the 60 s idle_prompt gap behave as they did
#     live, without sleeping;
#   - the window resolves through the helper's AGENT_ALERT_CLIENT_MAP seam;
#   - state goes to a scratch XDG_STATE_HOME (real bar untouched);
#   - which event calls which subcommand (and the matchers) is read from the
#     repo's hooks/claude-hooks.json, so a fix that wires new events is
#     replayed exactly as wired.
#
# Invariants, checked after every event:
#   A  no stale yellow: when no prompt is pending, the record is not "input"
#   B  no false "finished": while a subagent runs (SubagentStart with an
#      agent_type, no SubagentStop and no task-notification naming it yet)
#      the record is neither "done" nor gone. An agent stopped from /tasks
#      hands back with <status>killed</status> and fires no SubagentStop.
#   C  no lost yellow: while a prompt is pending, the record is "input"
#   D  no false white: while nothing runs, the record is not "running".
#      Nothing runs from a Stop that lists no running background task (or a
#      StopFailure, or idle_prompt) until the next prompt or main-thread
#      tool event, as long as no subagent runs and no prompt is pending.
#      Claude Code's own agents (an agent_id, no agent_type: the prompt
#      suggestion after a Stop) are not work. After an Esc that ended the
#      main turn, D waits for idle_prompt, as the helper must.
#   E  one record per process: all events of a trace come from one claude
#      process (the helper sees it as AGENT_ALERT_AGENT_PID), and a process
#      is in one session at a time, so the state never holds two records.
#      /clear switches the session id; SessionEnd may be lost.
# SessionEnd ends every prompt; with reason "clear" the running background
# agents carry over into the new session id and keep working.
# A prompt is pending from PermissionRequest(tool T, agent X) until X's
# PostToolUse/PostToolUseFailure of T, X's SubagentStop, or (main thread only)
# a prompt the user typed; and from a main-thread PreToolUse of
# AskUserQuestion/ExitPlanMode until the PostToolUse with the same
# tool_use_id. A deny fires no hook. capture.sh writes keystrokes into the
# trace ({"t_ns", "key"}); an Esc denies the dialog on screen: the oldest
# main-thread prompt, else the oldest pending one (a main-thread dialog is
# shown before an agent's). No hook can know of it until X's next PreToolUse
# or SubagentStop (main thread: a typed prompt, Stop, idle_prompt), so A is
# not checked while a denied prompt is still unseen.
#
# Exit 0 when all five hold for the whole trace (for every trace), 1
# otherwise, also for a trace that cannot be read or holds no hook event.
#   WSDOTS_HELPER   helper under test (default: the checkout's)
#   WSDOTS_WIRING   hooks file (default: the repo's hooks/claude-hooks.json)
#   QUIET=1         print only violations and the verdict
#
#   WSDOTS_HELPER=~/.config/omarchy/plugins/dabu333.workspace-dots/bin/omarchy-agent-alert tests/replay.sh   # test the installed copy
set -u
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
need jq
[ -x "$WSDOTS_HELPER" ] || fail "helper not found: $WSDOTS_HELPER"
REPO=${WSDOTS_REPO:-$(cd "$WSDOTS_TESTS_DIR/.." && pwd)}
HELPER=$WSDOTS_HELPER
WIRING=${WSDOTS_WIRING:-$REPO/hooks/claude-hooks.json}

if [ "$#" -eq 0 ]; then
  nf=0
  for f in "$WSDOTS_TESTS_DIR"/fixtures/*.jsonl; do
    [ -e "$f" ] || fail "no traces in $WSDOTS_TESTS_DIR/fixtures"
    out=$(QUIET=1 "$WSDOTS_TESTS_DIR/replay.sh" "$f") ||
      { printf '%s\n' "$out"; fail "$(basename "$f") breaks an invariant (above)"; }
    ok "$(basename "$f"): ${out%%;*}, A/B/C/D/E hold"
    nf=$((nf + 1))
  done
  echo "PASS: tests/replay.sh ($nf traces)"
  exit 0
fi
CAP=$1
QUIET=${QUIET:-0}
[ -r "$CAP" ] || fail "cannot read trace: $CAP"

W=$(mktemp -d "${TMPDIR:-/tmp}/wsdots-replay.XXXXXX")
trap 'rm -rf "$W"' EXIT
mkdir -p "$W/bin" "$W/state"
cat >"$W/bin/date" <<'SHIM'
#!/bin/bash
if [ "$#" -eq 1 ] && [ "$1" = "+%s" ] && [ -n "${REPLAY_NOW:-}" ]; then echo "$REPLAY_NOW"; else exec /usr/bin/date "$@"; fi
SHIM
chmod +x "$W/bin/date"
STATE="$W/state/omarchy/agent-alerts.json"

# subcommands for event $1 and matcher subject $2, one per line
subs_for() {
  jq -r --arg e "$1" --arg s "$2" '
    (.[$e] // [])[]
    | select((.matcher // "") as $m | $m == "" or $m == "*" or (($m | split("|")) | index($s)))
    | .hooks[].command
    | capture("omarchy-agent-alert (?<sub>[a-z-][^|]*?) *\\|\\|").sub' "$WIRING" 2>/dev/null
}

# PENDING["<who>|<tool or tool_use_id>"] = t_ns it opened; DENIED[<who>] = 1
# from an Esc on its dialog until a hook of <who> can show it
declare -A PENDING=() AGENTS=() DENIED=()
# MAIN_BUSY: the main thread's turn is on; BGN: running tasks the last Stop listed
MAIN_BUSY=0 BGN=0
t0="" sid="" n=0 viol=0
declare -A SINCE=() TOTAL=()
open_prompt() { [ -n "${PENDING[$1]:-}" ] || PENDING[$1]=$2; }   # open_prompt <key> <t_ns>
close_who() { # close_who <who>: every prompt of <who>, denied or not
  local k
  for k in "${!PENDING[@]}"; do [ "${k%%|*}" = "$1" ] && unset "PENDING[$k]"; done
  unset "DENIED[$1]"
}
deny_front() { # the dialog on screen: the oldest main-thread prompt, else the oldest
  local k best="" rank brank=""
  for k in "${!PENDING[@]}"; do
    rank="$([ "${k%%|*}" = main ] && echo 0 || echo 1) ${PENDING[$k]}"
    if [ -z "$best" ] || [[ $rank < $brank ]]; then best=$k brank=$rank; fi
  done
  [ -n "$best" ] || return 0
  unset "PENDING[$best]"
  DENIED[${best%%|*}]=1
  DENIED_KEY=$best
}

flag() { # flag <inv> <is_violated 0|1> <t>
  local k=$1 v=$2 t=$3
  if [ "$v" = 1 ]; then
    [ -n "${SINCE[$k]:-}" ] || SINCE[$k]=$t
  elif [ -n "${SINCE[$k]:-}" ]; then
    TOTAL[$k]=$(( ${TOTAL[$k]:-0} + t - SINCE[$k] ))
    printf '   %s violated from %ss to %ss (%ss)\n' "$k" "${SINCE[$k]}" "$t" "$((t - SINCE[$k]))"
    unset "SINCE[$k]"
  fi
}

while IFS= read -r line; do
  t_ns=$(jq -r '.t_ns' <<<"$line")
  sec=$((t_ns / 1000000000))
  [ -n "$t0" ] || t0=$sec
  t=$((sec - t0))
  key=$(jq -r '.key // ""' <<<"$line")
  if [ -n "$key" ]; then
    # a keystroke of capture.sh: only Esc changes the ground truth
    DENIED_KEY=""
    [ "$key" = esc ] && deny_front
    ev="key $key" tool=${DENIED_KEY#*|} ntype="" agent="" ran=""
    [ "${DENIED_KEY%%|*}" = main ] || agent=${DENIED_KEY%%|*}
  else
    ev=$(jq -r '.payload.hook_event_name' <<<"$line")
    payload=$(jq -c '.payload' <<<"$line")
    sid=$(jq -r '.session_id // ""' <<<"$payload")
    tool=$(jq -r '.tool_name // ""' <<<"$payload")
    agent=$(jq -r '.agent_id // ""' <<<"$payload")
    atype=$(jq -r '.agent_type // ""' <<<"$payload")
    ntype=$(jq -r '.notification_type // ""' <<<"$payload")
    tuid=$(jq -r '.tool_use_id // ""' <<<"$payload")
    prompt=$(jq -r '.prompt // "" | .[0:40]' <<<"$payload")
    who=${agent:-main}

    case $ev in
    Notification) subj=$ntype ;;
    PreToolUse | PostToolUse | PostToolUseFailure | PermissionRequest) subj=$tool ;;
    SubagentStart | SubagentStop) subj=$atype ;;
    PostCompact) subj=$(jq -r '.trigger // ""' <<<"$payload") ;;
    *) subj="" ;;
    esac

    # run every wired subcommand for this event
    ran=""
    while IFS= read -r sub; do
      [ -n "$sub" ] || continue
      # shellcheck disable=SC2086
      printf '%s' "$payload" | PATH="$W/bin:$PATH" REPLAY_NOW=$sec XDG_STATE_HOME="$W/state" \
        AGENT_ALERT_CLIENT_MAP="$$ 2 abc" AGENT_ALERT_AGENT_PID=$$ "$HELPER" $sub
      ran="$ran${ran:+,}$sub"
    done < <(subs_for "$ev" "$subj")

    # ground truth: pending prompts and running subagents
    case $ev in
    PermissionRequest) open_prompt "$who|$tool" "$t_ns" ;;
    PreToolUse)
      unset "DENIED[$who]"
      if [ -z "$agent" ] && { [ "$tool" = AskUserQuestion ] || [ "$tool" = ExitPlanMode ]; }; then open_prompt "main|$tuid" "$t_ns"; fi ;;
    PostToolUse | PostToolUseFailure)
      unset "PENDING[$who|$tool]"
      [ -z "$agent" ] && unset "PENDING[main|$tuid]" ;;
    SubagentStart) [ -n "$atype" ] && AGENTS[$agent]=1 ;;
    SubagentStop) unset "AGENTS[$agent]"; close_who "$agent" ;;
    UserPromptSubmit)
      case $prompt in
      "<task-notification>"* | "Another Claude session sent"*)   # a hand-back, not the user
        for id in $(jq -r '.prompt // "" | [scan("<task-id>([^<]*)</task-id>")[0]] | .[]' <<<"$payload"); do
          unset "AGENTS[$id]"
          close_who "$id"
        done ;;
      *) close_who main ;;
      esac ;;
    Stop) unset "DENIED[main]" ;;
    Notification) [ "$ntype" = idle_prompt ] && unset "DENIED[main]" ;;
    SessionEnd)
      # /clear carries running background agents over into the new session
      # id (capture.sh bg-clear, 2026-12-03): they keep working.
      PENDING=(); DENIED=()
      [ "$(jq -r '.reason // ""' <<<"$payload")" = clear ] || AGENTS=() ;;
    esac

    # ground truth for D: the main thread's turn, the last Stop's list
    case $ev in
    UserPromptSubmit) MAIN_BUSY=1 ;;
    PreToolUse | PostToolUse | PostToolUseFailure | PermissionRequest) [ -n "$agent" ] || MAIN_BUSY=1 ;;
    Stop)
      if [ "$(jq -r '.stop_hook_active // false' <<<"$payload")" != true ]; then
        MAIN_BUSY=0
        BGN=$(jq '[.background_tasks[]? | objects | select(.status == "running")] | length' <<<"$payload")
      fi ;;
    StopFailure) MAIN_BUSY=0 ;;
    Notification) [ "$ntype" = idle_prompt ] && MAIN_BUSY=0 ;;
    SessionEnd)
      MAIN_BUSY=0
      [ "$(jq -r '.reason // ""' <<<"$payload")" = clear ] || BGN=0 ;;
    esac
  fi

  # The dot shows the process's record: this session's, else (right after
  # /clear) the one record the old session id left.
  state=$(jq -r --arg s "$sid" '.sessions["claude:" + $s].state // ([.sessions[]] | if length == 1 then .[0].state else null end) // "none"' "$STATE" 2>/dev/null || echo none)
  [ -f "$STATE" ] || state=none
  np=${#PENDING[@]} na=${#AGENTS[@]} nd=${#DENIED[@]}
  nrec=$(jq '.sessions | length' "$STATE" 2>/dev/null || echo 0)
  va=0 vb=0 vc=0 vd=0 ve=0
  [ "$np" -eq 0 ] && [ "$nd" -eq 0 ] && [ "$state" = input ] && va=1
  [ "$na" -gt 0 ] && { [ "$state" = done ] || [ "$state" = none ]; } && vb=1
  [ "$np" -gt 0 ] && [ "$state" != input ] && vc=1
  [ "$state" = running ] && [ "$MAIN_BUSY" = 0 ] && [ "$na" -eq 0 ] && [ "$BGN" -eq 0 ] && [ "$np" -eq 0 ] && vd=1
  # every event of a trace comes from one claude process
  [ "${nrec:-0}" -gt 1 ] && ve=1
  tags=""
  [ $va = 1 ] && tags="$tags A:stale-yellow"
  [ $vb = 1 ] && tags="$tags B:finished-while-agent-runs"
  [ $vc = 1 ] && tags="$tags C:prompt-pending-but-not-yellow"
  [ $vd = 1 ] && tags="$tags D:white-while-nothing-runs"
  [ $ve = 1 ] && tags="$tags E:${nrec}-records-for-one-process"
  [ -n "$tags" ] && viol=1
  if [ "$QUIET" != 1 ] || [ -n "$tags" ]; then
    printf '%5ss  %-18s %-16s %-10s -> %-7s pending=%s agents=%s main=%s bgtasks=%s%s%s\n' \
      "$t" "$ev" "${tool:-${ntype:--}}" "${agent:0:8}${agent:+ }${ran:+[$ran]}" "$state" "$np" "$na" \
      "$([ "$MAIN_BUSY" = 1 ] && echo busy || echo idle)" "$BGN" \
      "${DENIED[*]:+ denied=${!DENIED[*]}}" "${tags:+  <==$tags}"
  fi
  flag A $va "$t"; flag B $vb "$t"; flag C $vc "$t"; flag D $vd "$t"; flag E $ve "$t"
  [ -n "$key" ] || n=$((n + 1))
done < <(jq -c 'select(.payload.hook_event_name != null or .key != null)' "$CAP")

for k in A B C D E; do [ -n "${SINCE[$k]:-}" ] && flag "$k" 0 "$t"; done
printf 'replayed %d events; violation seconds: A=%s B=%s C=%s D=%s E=%s\n' "$n" "${TOTAL[A]:-0}" "${TOTAL[B]:-0}" "${TOTAL[C]:-0}" "${TOTAL[D]:-0}" "${TOTAL[E]:-0}"
[ "$n" -gt 0 ] || { echo "RED: no hook event in $CAP"; exit 1; }
if [ "$viol" = 1 ]; then echo "RED: $CAP"; exit 1; fi
echo "GREEN: $CAP"
