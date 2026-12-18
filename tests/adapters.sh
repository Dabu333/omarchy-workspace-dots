#!/bin/bash
# The rule every adapter meets, checked the same way for every row of
# lib/agents/registry (docs/design.md, "Adding an adapter"):
#   - the adapter is whole: lib/agents/<agent>.sh defines agent_read and
#     agent_event, the row names the agent's processes (comm), and
#     lib/agents/<agent>.install.sh names a LABEL;
#   - every command of the wiring runs the helper as `--agent <agent>
#     <state>` with one of the five states (Claude Code's form without
#     --agent, as its hooks call the helper up to v1.6.2, is accepted for
#     claude);
#   - every timeout of the wiring is at most 10 s;
#   - every payload of tests/fixtures/<agent>/*.jsonl (Claude Code's: the
#     traces at the top of tests/fixtures/), {}, text that is no JSON and a
#     1 MB payload, each under all five states, makes the helper print
#     nothing on stdout or stderr and exit 0; an agent without a fixture
#     event fails;
#   - of the events the agent's hooks can decide a tool call by (DECIDING),
#     we wire only those DECIDING_NEEDED gives a reason for;
#   - yaml shape: no fail_closed, no ${ in the wiring;
#   - file shape: no eval, Function(, shell:, exec(, http, net, fetch, no
#     other child process API than execFile or spawn, and those only of the
#     helper's constant path.
# Runs the checkout's helper against a scratch XDG_STATE_HOME with the seams
# of tests/helper.sh. Exit 0 when every agent holds.
#
#   tests/adapters.sh [plugin folder]   # default: this checkout
set -u
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
need jq
ROOT=$(cd "${1:-$WSDOTS_TESTS_DIR/..}" && pwd)
H=$ROOT/bin/omarchy-agent-alert
[ -x "$H" ] || fail "helper not found: $H"
# shellcheck source=../lib/registry.sh
. "$ROOT/lib/registry.sh"
registry_rows "$ROOT/lib/agents/registry"
[ ${#REG_BAD[@]} = 0 ] || fail "lib/agents/registry: line(s) ${REG_BAD[*]} are not valid rows"
[ ${#AGENTS[@]} -gt 0 ] || fail "lib/agents/registry names no agent"
scratch_state
BIG=$(mktemp "${TMPDIR:-/tmp}/wsdots-big.XXXXXX")
trap 'scratch_state_cleanup; rm -f "$BIG"' EXIT
export AGENT_ALERT_CLIENT_MAP="$$ 2 abc" AGENT_ALERT_AGENT_PID=$$
jq -nc --rawfile c <(head -c 1048576 /dev/zero | tr '\0' 'a') '{session_id: "adapters-big", hook_event_name: "PreToolUse", tool_input: {content: $c}}' >"$BIG"

for a in "${AGENTS[@]}"; do
  shape=${REG_SHAPE[$a]}
  case $shape in
  yaml) wiring=$ROOT/hooks/$a-hooks.yaml ;;
  file) wiring=$ROOT/hooks/$a/${REG_FILE[$a]} ;;
  *) wiring=$ROOT/hooks/$a-hooks.json ;;
  esac
  [ -f "$wiring" ] || fail "$a: no wiring ${wiring#"$ROOT"/}"

  # whole: in a subshell, so nothing of one adapter reaches the next
  [ "${REG_COMM[$a]}" != - ] || fail "$a: the registry row names no process (comm)"
  # shellcheck source=/dev/null
  (. "$ROOT/lib/agents/$a.sh" && declare -F agent_read agent_event >/dev/null) 2>/dev/null ||
    fail "$a: lib/agents/$a.sh does not define agent_read and agent_event"
  # shellcheck source=/dev/null
  decl=$(LABEL="" DECIDING=() DECIDING_NEEDED=() && . "$ROOT/lib/agents/$a.install.sh" 2>/dev/null &&
    [ -n "$LABEL" ] && printf 'D %s\n' "${DECIDING[@]}" && printf 'N %s\n' "${DECIDING_NEEDED[@]}") ||
    fail "$a: lib/agents/$a.install.sh is missing or names no LABEL"

  # the wiring's commands, timeouts and events
  cmds="" timeouts="" events=""
  case $shape in
  yaml)
    ! grep -qE 'fail_closed|\$\{' "$wiring" || fail "$a: the yaml wiring holds fail_closed or \${: $(grep -nE 'fail_closed|\$\{' "$wiring")"
    cmds=$(grep -o 'omarchy-agent-alert.*' "$wiring" | tr -d "\"'" | sed 's/^/x /')
    timeouts=$(sed -nE 's/^[[:space:]-]*timeout:[[:space:]]*([0-9.]+).*/\1/p' "$wiring")
    events=$(sed -nE 's/^  ([A-Za-z_]+):[[:space:]]*$/\1/p' "$wiring")
    ;;
  file)
    bad=$(grep -nE 'eval|Function\(|shell:|exec\(|execSync|spawnSync|execFileSync|fork\(|http|net|fetch' "$wiring" || true)
    [ -z "$bad" ] || fail "$a: the wiring file does more than call the helper: $bad"
    bad=$(grep -nE '(execFile|spawn)\(' "$wiring" | grep -vE "(execFile|spawn)\([[:space:]]*[\"'\`][^\"'\`]*/bin/omarchy-agent-alert[\"'\`]" || true)
    [ -z "$bad" ] || fail "$a: a child process that is not the helper's constant path: $bad"
    if jq -e . "$wiring" >/dev/null 2>&1; then
      cmds=$(jq -r '.. | objects | .command? | strings' "$wiring")
      timeouts=$(jq -r '.. | objects | .timeout? | numbers' "$wiring")
      events=$(jq -r '(.hooks // {}) | keys[]' "$wiring")
    fi
    ;;
  *)
    cmds=$(jq -r '.. | objects | .command? | strings' "$wiring")
    timeouts=$(jq -r '.. | objects | .timeout? | numbers' "$wiring")
    events=$(jq -r 'keys_unsorted - ["enabled"] | .[]' "$wiring")
    ;;
  esac
  subs=""
  while IFS= read -r c; do
    [ -n "$c" ] || continue
    sub=$(jq -rn --arg c "$c" "$WSDOTS_HELPER_SUB"'$c | helper_sub' 2>/dev/null) || fail "$a: a command that does not run the helper: $c"
    read -r -a w <<<"$sub"
    if [ "${w[0]-}" = --agent ]; then
      { [ "${w[1]-}" = "$a" ] && [ ${#w[@]} = 3 ]; } || fail "$a: a command for another agent, or with more words: $c"
      state=${w[2]}
    else
      { [ "$a" = claude ] && [ ${#w[@]} = 1 ]; } || fail "$a: a command without --agent $a: $c"
      state=${w[0]-}
    fi
    case $state in running | input | done | error | clear) ;; *) fail "$a: a command with the state '$state': $c" ;; esac
    subs+=$sub$'\n'
  done <<<"$cmds"
  for t in $timeouts; do
    awk -v t="$t" 'BEGIN { exit !(t <= 10) }' || fail "$a: a timeout of $t s in the wiring (at most 10)"
  done
  for e in $events; do
    if grep -qxF "D $e" <<<"$decl"; then
      grep -qE "^N $e:.+" <<<"$decl" || fail "$a: $e can decide a tool call and is wired without a reason in DECIDING_NEEDED"
    fi
  done

  # the helper prints nothing and exits 0, whatever the payload: every
  # fixture payload, {}, text that is no JSON and a 1 MB payload, each under
  # all five states, called as the wiring calls the helper (with --agent, or
  # Claude Code's form without). Claude Code's traces lie at the top of
  # tests/fixtures/ (tests/replay.sh reads them there).
  fx=("$ROOT/tests/fixtures/$a"/*.jsonl)
  [ "$a" != claude ] || fx+=("$ROOT"/tests/fixtures/*.jsonl)
  pre=()
  [[ $subs != --agent* ]] || pre=(--agent "$a")
  n=0 nfx=0
  one=$(mktemp "${TMPDIR:-/tmp}/wsdots-payload.XXXXXX")
  calls() { # calls <payload file>: the helper under each state
    local st out rc
    for st in running input done error clear; do
      out=$("$H" "${pre[@]}" "$st" <"$1" 2>&1)
      rc=$?
      { [ "$rc" = 0 ] && [ -z "$out" ]; } || fail "$a: '${pre[*]} $st' with $(head -c 120 "$1"): exit $rc, output '$out'"
      n=$((n + 1))
    done
  }
  while IFS= read -r p; do
    printf '%s\n' "$p" >"$one"
    calls "$one"
    nfx=$((nfx + 1))
  done < <(for f in "${fx[@]}"; do [ ! -f "$f" ] || jq -c 'select(.payload) | .payload' "$f"; done)
  [ "$nfx" -gt 0 ] || fail "$a: no fixture event (tests/fixtures/$a/*.jsonl)"
  for p in '{}' 'no json at all'; do printf '%s\n' "$p" >"$one"; calls "$one"; done
  calls "$BIG"
  rm -f "$one"
  ok "$a ($shape): whole; $(grep -c . <<<"$subs") wired commands, each the helper with a state for $a, timeouts at most 10 s; deciding events justified; $nfx fixture events, $n helper calls, all silent with exit 0"
done
echo "PASS: tests/adapters.sh (${#AGENTS[@]} agents)"
