#!/bin/bash
# The Antigravity adapter (lib/agents/antigravity.sh) and its wiring
# (hooks/antigravity-hooks.json).
#
#   tests/antigravity.sh                 all three parts
#   tests/antigravity.sh <trace.jsonl>   one trace, with its full timeline
#
# 1. The wiring: PreInvocation (running) and Stop (done), each a handler list
#    of one hook, as Antigravity's hooks.json holds those two events; no
#    SessionStart (Antigravity's /hooks UI sets it to null when it saves the
#    file) and no PreToolUse (it can decide a tool call). The install engine
#    takes the value as ours after that UI has rewritten it.
# 2. Recorded traces of real Antigravity CLI sessions
#    (tests/fixtures/antigravity/, payloads cut to the fields the adapter
#    reads and a few that make them realistic) replayed through the helper
#    as wired, with these invariants checked after every event:
#      A  not done (or gone) while work goes on
#      D  not white while nothing runs
#      E  one record, under the root conversation
#    Ground truth from the payloads alone: the root conversation works from
#    any event of its own until a Stop of its own with fullyIdle true (a Stop
#    with fullyIdle false means a sub-agent or a background command still
#    runs); a sub-agent (conversationId != rootConversationId) works from
#    its first event until its own Stop. The root's SessionStart is not
#    wired: no record before its first PreInvocation.
#    cancel.jsonl is a turn the user cancelled with Esc: no event followed,
#    so the trace ends on running (the known limit, docs/agents/antigravity.md).
# 3. Crafted payloads for what no trace holds.
#
#   WSDOTS_HELPER   helper under test (default: the checkout's)
set -u
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
need jq
[ -x "$WSDOTS_HELPER" ] || fail "helper not found: $WSDOTS_HELPER"
REPO=${WSDOTS_REPO:-$(cd "$WSDOTS_TESTS_DIR/.." && pwd)}
HELPER=$WSDOTS_HELPER
HOOKS=$REPO/hooks/antigravity-hooks.json

W=$(mktemp -d "${TMPDIR:-/tmp}/wsdots-antigravity.XXXXXX")
trap 'rm -rf "$W"' EXIT
STATE="$W/state/omarchy/agent-alerts.json"
# hook <second> <subcommand> <payload>: one hook call of one Antigravity process
hook() {
  printf '%s' "$3" | AGENT_ALERT_NOW=$1 XDG_STATE_HOME="$W/state" \
    AGENT_ALERT_CLIENT_MAP="$$ 2 abc" AGENT_ALERT_AGENT_PID=$$ "$HELPER" --agent antigravity "$2"
}

# --- 2. one trace -------------------------------------------------------------
replay() {
  local cap=$1 quiet=$2 line t_ns sec t0="" t=0 ev root me idle sub ran state nrec keys tags n=0 viol=0 busy=0 nk
  local -A kids=()
  rm -rf "$W/state"
  while IFS= read -r line; do
    t_ns=$(jq -r '.t_ns' <<<"$line")
    sec=$((t_ns / 1000000000))
    [ -n "$t0" ] || t0=$sec
    t=$((sec - t0))
    payload=$(jq -c '.payload' <<<"$line")
    IFS=$'\t' read -r ev root me idle < <(jq -r '[.hookEventName, .rootConversationId, .conversationId, (if has("fullyIdle") then .fullyIdle else "-" end)] | map(tostring) | @tsv' <<<"$payload")
    ran=""
    while IFS= read -r sub; do
      [ -n "$sub" ] || continue
      # shellcheck disable=SC2086 # the subcommand's words
      printf '%s' "$payload" | AGENT_ALERT_NOW=$sec XDG_STATE_HOME="$W/state" \
        AGENT_ALERT_CLIENT_MAP="$$ 2 abc" AGENT_ALERT_AGENT_PID=$$ "$HELPER" $sub
      ran=${sub##* }
    done < <(jq -r --arg e "$ev" "$WSDOTS_HELPER_SUB"'(.[$e] // []) | .. | objects | .command? | strings | helper_sub' "$HOOKS")

    # ground truth
    if [ "$me" = "$root" ]; then
      if [ "$ev" = Stop ] && [ "$idle" = true ]; then busy=0; else busy=1; fi
    elif [ "$ev" = Stop ]; then
      unset "kids[$me]"
    else
      kids[$me]=1
    fi
    n=$((n + 1))

    state=$(jq -r --arg s "$root" '.sessions["antigravity:" + $s].state // "none"' "$STATE" 2>/dev/null) || state=none
    keys=$(jq -r '.sessions | keys | join(" ")' "$STATE" 2>/dev/null) || keys=""
    nrec=$(wc -w <<<"$keys")
    nk=${#kids[@]}
    tags=""
    { [ "$busy" = 1 ] || [ "$nk" -gt 0 ]; } && [ "$state" != running ] &&
      ! { [ "$state" = none ] && [ "$ev" = SessionStart ] && [ "$me" = "$root" ]; } && tags+=" A:$state-while-work-goes-on"
    [ "$state" = running ] && [ "$busy" = 0 ] && [ "$nk" = 0 ] && tags+=" D:white-while-nothing-runs"
    { [ "$nrec" -gt 1 ] || { [ "$nrec" = 1 ] && [ "$keys" != "antigravity:$root" ]; }; } && tags+=" E:records-$keys"
    [ -z "$tags" ] || viol=1
    if [ "$quiet" != 1 ] || [ -n "$tags" ]; then
      printf '%5ss  %-15s %-8s %-8s %-6s -> %-7s root=%s subagents=%s%s\n' "$t" "$ev" "${me:0:8}" \
        "${ran:+[$ran]}" "$idle" "$state" "$([ "$busy" = 1 ] && echo busy || echo idle)" "$nk" "${tags:+  <==$tags}"
    fi
  done < <(jq -c 'select(.payload.hookEventName != null)' "$cap")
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
[ "$(jq -r 'keys_unsorted | join(" ")' "$HOOKS")" = "PreInvocation Stop" ] ||
  fail "hooks/antigravity-hooks.json wires $(jq -c keys_unsorted "$HOOKS"), not PreInvocation and Stop"
for p in "PreInvocation running" "Stop done"; do
  read -r event sub <<<"$p"
  [ "$(jq -r --arg e "$event" '.[$e] | length, (.[0] | keys | join(","))' "$HOOKS" | xargs)" = "1 command,timeout,type" ] ||
    fail "$event: not one handler of type, command and timeout (Antigravity lists the handlers of this event directly)"
  [ "$(jq -r --arg e "$event" '.[$e][0].type' "$HOOKS")" = command ] || fail "$event: the handler's type is not command"
  [ "$(jq -r --arg e "$event" "$WSDOTS_HELPER_SUB"'.[$e][0].command | helper_sub' "$HOOKS")" = "--agent antigravity $sub" ] ||
    fail "$event does not call the helper with '--agent antigravity $sub'"
done
ok "the wiring: PreInvocation -> running, Stop -> done, one handler each; no SessionStart, no PreToolUse"

# The install engine (lib/install-common.sh, plan_key) on the real wiring,
# rewritten the way Antigravity's /hooks UI saved it in the capture: two-space
# indent, events reordered, "SessionStart": null added, "enabled" dropped; and
# with "enabled" set, as a toggle may leave it.
plan() { # plan install|uninstall < hooks.json
  (
    here=$REPO
    # shellcheck source=../lib/install-common.sh
    . "$REPO/lib/install-common.sh" >/dev/null 2>&1
    WIRING=$HOOKS
    plan_key "$1" antigravity
  )
}
jq --indent 2 '{mine: {Stop: [{type: "command", command: "notify-send mine", timeout: 5}]},
  "ai-dots": ({SessionStart: null} + (to_entries | reverse | from_entries))}' "$HOOKS" >"$W/ui.json"
jq '.["ai-dots"].enabled = false | .["ai-dots"].Stop[0].enabled = true' "$W/ui.json" >"$W/ui-off.json"
for f in "$W/ui.json" "$W/ui-off.json"; do
  plan install <"$f" >"$W/out" 2>"$W/err" || fail "install, after the /hooks UI rewrote the file: refused: $(cat "$W/err")"
  jq -e --slurpfile a "$f" '. == $a[0]' "$W/out" >/dev/null || fail "install changed a value its UI rewrote: $(cat "$W/out")"
  plan uninstall <"$f" >"$W/out" 2>"$W/err" || fail "uninstall, after the /hooks UI rewrote the file: refused: $(cat "$W/err")"
  [ "$(jq -c . "$W/out")" = '{"mine":{"Stop":[{"type":"command","command":"notify-send mine","timeout":5}]}}' ] ||
    fail "uninstall left $(jq -c . "$W/out")"
done
echo '{}' | plan install >"$W/out" 2>"$W/err" || fail "install into an empty file: $(cat "$W/err")"
jq -e --slurpfile w "$HOOKS" '. == {"ai-dots": $w[0]}' "$W/out" >/dev/null || fail "install into an empty file wrote $(jq -c . "$W/out")"
jq '.["ai-dots"].Stop[0].command = "notify-send mine"' "$W/ui.json" | plan install >/dev/null 2>&1 &&
  fail "an ai-dots key holding a hook of the user's was taken as ours"
ok "the install engine: our value after the /hooks UI rewrote it (null SessionStart, enabled, key order) is ours; an install into {} adds exactly it; a changed one is refused"

# install_check: a warning for each of agy and antigravity on PATH that is
# older than 1.5.22 or tells no version; nothing for a current one; return 0
mkdir -p "$W/bin"
check() { # check <agy --version output> <antigravity --version output>: install_check's warnings
  printf '#!/bin/sh\necho "%s"\n' "$1" >"$W/bin/agy"
  printf '#!/bin/sh\necho "%s"\n' "$2" >"$W/bin/antigravity"
  chmod +x "$W/bin/agy" "$W/bin/antigravity"
  (
    here=$REPO
    # shellcheck source=../lib/install-common.sh
    . "$REPO/lib/install-common.sh" >/dev/null 2>&1
    # shellcheck source=../lib/agents/antigravity.install.sh
    . "$REPO/lib/agents/antigravity.install.sh"
    PATH="$W/bin:$PATH" install_check
  ) 2>&1
}
out=$(check 1.2.7 1.5.32) && [[ $out == *"'agy' is Antigravity CLI 1.2.7, older than 1.5.22"* ]] && [[ $out != *"'antigravity'"* ]] ||
  fail "install_check, agy 1.2.7 next to antigravity 1.5.32: $out"
out=$(check 1.5.22 "antigravity 1.6.0") && [ -z "$out" ] || fail "install_check, current versions: $out"
out=$(check "" 1.6.0) && [[ $out == *"cannot read the version of 'agy'"* ]] || fail "install_check, no version: $out"
ok "install_check warns about an agy or antigravity older than 1.5.22 or without a version, and stops nothing"

# --- 2. the recorded traces -------------------------------------------------------
nf=0
for f in "$WSDOTS_TESTS_DIR"/fixtures/antigravity/*.jsonl; do
  [ -e "$f" ] || fail "no traces in $WSDOTS_TESTS_DIR/fixtures/antigravity"
  out=$(replay "$f" 1) || { printf '%s\n' "$out"; fail "antigravity/$(basename "$f") breaks an invariant (above), or holds no event"; }
  ok "antigravity/$(basename "$f"): replayed $(jq -c 'select(.payload.hookEventName != null)' "$f" | wc -l) events, A/D/E hold"
  nf=$((nf + 1))
done

# --- 3. crafted payloads ----------------------------------------------------------
R=0b2f1d7e-4c1a-4f0e-9d3b-5a6c7d8e9f01
K=6a1e2b3c-7d4e-4f5a-8b6c-9d0e1f2a3b4c
rm -rf "$W/state"
# ev <event> [conversationId] [extra JSON]: a payload of the root conversation R
ev() { jq -nc --arg r "$R" --arg c "${2:-$R}" --arg e "$1" '{hookEventName: $e, conversationId: $c, rootConversationId: $r} + ($ARGS.positional[0] // {})' --jsonargs "${3:-{\}}"; }
rec() { jq -c '.sessions | map_values([.state, .pid, .ws, .win, .bg])' "$STATE" 2>/dev/null; }
is() { [ "$(jq -r --arg k "antigravity:$R" '.sessions[$k].state // "none"' "$STATE" 2>/dev/null)" = "$1" ] || fail "$2: record $(rec), expected $1"; }
IDLE='{"fullyIdle": true, "terminationReason": "NO_TOOL_CALL", "error": ""}'
BUSY='{"fullyIdle": false, "terminationReason": "NO_TOOL_CALL", "error": ""}'

# a sub-agent's event before its parent has a record writes nothing
hook 100 running "$(ev PreInvocation "$K")"
[ ! -s "$STATE" ] || [ "$(jq -c .sessions "$STATE")" = '{}' ] || fail "a sub-agent's event without its parent's record wrote: $(cat "$STATE")"
# running from PreInvocation, PreToolUse and PostToolUse
hook 101 running "$(ev PreInvocation)"
is running "PreInvocation"
before=$(rec)
hook 102 running "$(ev PreInvocation "$K")"
hook 103 running "$(ev PreToolUse "$K" '{"toolCall": {"id": "call_1", "name": "run_command"}}')"
[ "$(rec)" = "$before" ] || fail "a sub-agent's events changed more than its parent's record: $before -> $(rec)"
# Stops that leave the state at running: the root's with fullyIdle false, a sub-agent's
hook 104 "done" "$(ev Stop "" "$BUSY")"
is running "the root's Stop with fullyIdle false"
hook 105 "done" "$(ev Stop "$K" "$IDLE")"
is running "a sub-agent's Stop with fullyIdle true"
hook 106 "done" "$(ev Stop "" '{"terminationReason": "NO_TOOL_CALL"}')"
is running "a Stop without fullyIdle"
hook 107 "done" "$(ev Stop "" '{"fullyIdle": "true"}')"
is running "a Stop with fullyIdle as text"
# done only from the root's Stop with fullyIdle true
hook 110 "done" "$(ev Stop "" "$IDLE")"
is "done" "the root's Stop with fullyIdle true"
hook 111 running "$(ev PostToolUse "" '{"toolCall": {"id": "call_2", "name": "run_command"}}')"
is running "PostToolUse after the turn (a background command ending)"
hook 112 running "$(ev PreToolUse "" '{"toolCall": {"id": "call_3", "name": "write_file"}}')"
is running "PreToolUse"
[ "$(jq -r '.sessions | keys | join(" ")' "$STATE")" = "antigravity:$R" ] || fail "records other than the root's: $(rec)"
ok "running from PreInvocation and tool events; done only from the root's Stop with fullyIdle true; a sub-agent writes to its parent's record only"

# Esc fires nothing: the record stays running until the next prompt (known limit)
hook 120 running "$(ev PreInvocation)"
is running "a turn the user cancels with Esc"
hook 140 running "$(ev PreInvocation)"
hook 141 "done" "$(ev Stop "" "$IDLE")"
is "done" "the next prompt after a cancel"
ok "a cancelled turn stays white until the next prompt ends (no event on Esc)"

# what is not in the table writes nothing: no input, error or clear event;
# events under the wrong subcommand; unwired events
for p in "input PreInvocation" "error Stop" "clear Stop" "running Stop" "done PreInvocation" \
  "running SessionStart" "running PostInvocation" "done SessionEnd" "input Notification"; do
  read -r sub e <<<"$p"
  hook 150 "$sub" "$(ev "$e" "" "$IDLE")"
done
is "done" "calls outside the event table"
[ "$(jq -r '.sessions[].at' "$STATE")" = 141 ] || fail "a call outside the event table touched the record: $(cat "$STATE")"
ok "no input, error or clear: a call outside the event table writes nothing"

# no rootConversationId (CLI before 1.5.22), or ids that are no ids: nothing
rm -rf "$W/state"
hook 160 running '{"hookEventName": "PreInvocation", "conversationId": "c1"}'
hook 160 running "$(jq -nc '{hookEventName: "PreInvocation", conversationId: "x", rootConversationId: "$(touch pwned)"}')"
hook 161 running "$(ev PreInvocation)"
hook 162 running "$(ev PreInvocation '../../x; touch pwned')"
hook 163 running "$(ev PreInvocation $'a\x1fb')"
[ "$(jq -r '.sessions | keys | join(" ")' "$STATE")" = "antigravity:$R" ] || fail "an invalid id wrote a record: $(rec)"
if [ -e pwned ] || [ -e "$W/pwned" ]; then fail "a payload value ran as a command"; fi
ok "a payload without rootConversationId, or with an id that is no id, writes nothing"

# a payload without conversationId is the root's
hook 170 "done" "$(jq -nc --arg r "$R" '{hookEventName: "Stop", rootConversationId: $r, fullyIdle: true}')"
is "done" "a Stop without conversationId"
ok "a payload without conversationId counts as the root conversation's"

echo "PASS: tests/antigravity.sh ($nf traces)"
