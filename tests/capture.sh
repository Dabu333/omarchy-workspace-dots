#!/bin/bash
# tests/capture.sh <ask|plan|bg|bg-permission|bg-kill|bg-deny|bg-two-dialogs|bg-clear>
#
# Drives one real interactive Claude Code session in a pseudo-terminal
# (tests/pty-driver.py) through a scenario and records every hook payload,
# plus every change of the helper's record. The trace is the input for
# tests/replay.sh, which checks it in seconds; this script is the slow, real
# check. It asserts nothing about the helper; it fails only when the scenario
# did not happen. A trace worth keeping goes into tests/fixtures/ with a row
# in tests/fixtures/README.md.
#
#   ask            AskUserQuestion, answered with Enter          ~20 s
#   plan           plan mode, ExitPlanMode approved with Enter   ~20 s
#   bg             two background agents: A ends after 3 s, B keeps working
#                  for ~90 s (10 x sleep 8) after the main turn ended   ~2 min
#   bg-permission  two background agents: B asks for permission (touch),
#                  A hands back while B waits; approved with Enter     ~1 min
#   bg-kill        a background shell that ends on its own (sleep 20); a
#                  background shell (sleep 300), then a background agent, each
#                  stopped from /tasks with x                          ~2 min
#   bg-deny        one background agent asks for permission (touch); denied
#                  with Esc; it is told to carry on with 2 x sleep 8   ~1 min
#   bg-two-dialogs two dialogs open at once, both approved with Enter one
#                  after the other. Phase 1: an agent asks first, then the
#                  main thread; phase 2: the main thread first, then an agent;
#                  phase 3: two agents                                 ~3 min
#   bg-clear       one background agent (5 x sleep 8); /clear while it runs;
#                  does SessionEnd fire, and where does the hand-back go?  ~2 min
#
# Output in $OUT (default $XDG_RUNTIME_DIR/wsdots-diag/<scenario>):
#   payloads.jsonl  {"t_ns": <epoch ns>, "payload": <hook input>} per event
#   poller.log      "<epoch ns> <state> <at>" per change of the record
#   tty.log         raw terminal output of the session
#
# Isolation: the helper under test (default: the checkout's) writes to
# $OUT/state; the hooks installed in ~/.claude/settings.json run too and write
# to $OUT/sink. The real bar and ~/.local/state are never touched. The session
# runs with cwd = the repo (already trusted, so no trust dialog and no edit of
# ~/.claude.json). Its transcript path appears in the payloads, but Claude Code
# did not keep the file (2026-10-01): payloads.jsonl is the only record.
# Cost: one short session on $WSDOTS_MODEL (default sonnet).
#
# The hook wiring is generated from the repo's hooks/claude-hooks.json, so
# after a fix that wires more events the capture uses the new wiring as-is.
#   WSDOTS_HELPER  helper under test     WSDOTS_WIRING  hooks file
#   WSDOTS_MODEL   model (sonnet)        WSDOTS_OUT     output directory
#   WSDOTS_SETTINGS  JSON object merged into the generated settings, e.g.
#                    '{"promptSuggestionEnabled": false}'
#
#   WSDOTS_HELPER=~/.config/omarchy/plugins/dabu333.workspace-dots/bin/omarchy-agent-alert tests/capture.sh ask   # capture with the installed copy
set -u
SC=${1:-}
case $SC in ask | plan | bg | bg-permission | bg-kill | bg-deny | bg-two-dialogs | bg-clear) ;; *) echo "usage: tests/capture.sh <ask|plan|bg|bg-permission|bg-kill|bg-deny|bg-two-dialogs|bg-clear>" >&2; exit 2 ;; esac
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
need jq claude python3 mkfifo
REPO=${WSDOTS_REPO:-$(cd "$WSDOTS_TESTS_DIR/.." && pwd)}
HELPER=$(readlink -f "$WSDOTS_HELPER")
WIRING=${WSDOTS_WIRING:-$REPO/hooks/claude-hooks.json}
DRIVER=$WSDOTS_TESTS_DIR/pty-driver.py
MODEL=${WSDOTS_MODEL:-sonnet}
EXTRA=${WSDOTS_SETTINGS:-'{}'}   # unquoted: inside "…" the quotes would stay and jq rejects '{}'
OUT=${WSDOTS_OUT:-${XDG_RUNTIME_DIR:-/tmp}/wsdots-diag/$SC}
[ -x "$HELPER" ] || fail "helper not found: $WSDOTS_HELPER"

rm -rf "$OUT"; mkdir -p "$OUT/state" "$OUT/sink"
PAY=$OUT/payloads.jsonl PLOG=$OUT/poller.log TLOG=$OUT/tty.log FIFO=$OUT/keys
STATE=$OUT/state/omarchy/agent-alerts.json
: >"$PAY"; : >"$PLOG"; : >"$TLOG"; mkfifo "$FIFO"

cat >"$OUT/record.sh" <<REC
#!/bin/bash
p=\$(cat)
jq -c --argjson t "\$(date +%s%N)" '{t_ns: \$t, payload: .}' <<<"\$p" >>"$PAY"
REC
chmod +x "$OUT/record.sh"

# The repo's wiring aimed at the helper under test, plus a recorder group
# (no matcher) on every event, SessionStart/SubagentStart/SubagentStop included.
jq --arg h "$HELPER" --arg st "$OUT/state" --arg rec "$OUT/record.sh" --argjson extra "$EXTRA" '
  def retarget: .command |= ((capture("omarchy-agent-alert (?<sub>[a-z-][^|]*?) *\\|\\|").sub) as $s
                             | "XDG_STATE_HOME=" + $st + " " + $h + " " + $s);
  (with_entries(.value |= map(.hooks |= map(retarget)))) as $wired
  | reduce ("SessionStart","UserPromptSubmit","PreToolUse","PostToolUse","PostToolUseFailure",
            "PermissionRequest","Notification","Stop","StopFailure","SubagentStart","SubagentStop",
            "PostCompact","SessionEnd") as $e
      ($wired; .[$e] = ((.[$e] // []) + [{hooks: [{type: "command", command: $rec, timeout: 10}]}]))
  | {permissions: {allow: ["Bash(sleep:*)"]}, hooks: .} + $extra' "$WIRING" >"$OUT/settings.json" ||
  { echo "could not build settings from $WIRING" >&2; exit 2; }

poller() { local last="" cur; while :; do
  cur=$(jq -r '.sessions | to_entries[0].value | if . == null then "none -" else "\(.state) \(.at)" end' "$STATE" 2>/dev/null || echo "none -")
  [ "$cur" != "$last" ] && { printf '%s %s\n' "$(date +%s%N)" "$cur" >>"$PLOG"; last=$cur; }
  sleep 0.02; done; }
poller & POLLER=$!
MODE=default
[ "$SC" = plan ] && MODE=plan
(cd "$REPO" && XDG_STATE_HOME="$OUT/sink" exec python3 "$DRIVER" "$FIFO" "$TLOG" -- \
  claude --model "$MODEL" --permission-mode "$MODE" --settings "$OUT/settings.json") &
DRV=$!
cleanup() { kill "$POLLER" 2>/dev/null; kill -0 "$DRV" 2>/dev/null && { printf 'quit\n' >"$FIFO"; sleep 1; kill "$DRV" 2>/dev/null; }; }
trap cleanup EXIT

# Keystrokes go into the trace too ({"t_ns", "key"}): replay.sh models an Esc
# as the deny of the dialog on screen, which no hook reports.
send() {
  printf '%s\n' "$1" >"$FIFO"
  case $1 in key\ *) jq -nc --argjson t "$(date +%s%N)" --arg k "${1#key }" '{t_ns: $t, key: $k}' >>"$PAY" ;; esac
}
say() { send "type $1"; send "key enter"; }
n_where() { jq -c "select($1)" "$PAY" 2>/dev/null | wc -l; }          # n_where <jq condition on .payload>
wait_where() { # wait_where <secs> <count> <jq condition>
  local i; for i in $(seq 1 $(($1 * 10))); do [ "$(n_where "$3")" -ge "$2" ] && return 0; sleep 0.1; done; return 1; }
ev() { printf '.payload.hook_event_name == "%s"' "$1"; }
gp_stop='.payload.hook_event_name == "SubagentStop" and .payload.agent_type == "general-purpose"'
die() { echo "FAIL: $*"; echo "tty tail:"; tail -c 800 "$TLOG" | tr -cd '[:print:]\n' | tail -6; exit 1; }
# all records, one per line: <session id prefix> <state> bg=<n>
recs() { jq -r '.sessions | to_entries[] | "\(.key[0:8]) \(.value.state) bg=\(.value.bg | length)"' "$STATE" 2>/dev/null | paste -sd';'; }
rec() { jq -r '.sessions | to_entries[0].value | "\(.state)\(if .by != null then " by=\(.by)" else "" end) bg=\(.bg | tostring)"' "$STATE" 2>/dev/null; }
# who_where <jq condition>: agent id (or "main") of each matching event, in order
who_where() { jq -r "select($1) | .payload.agent_id // \"main\"" "$PAY" 2>/dev/null | paste -sd' '; }
touch_post='.payload.hook_event_name == "PostToolUse" and .payload.tool_name == "Bash" and (.payload.tool_input.command | tostring | startswith("touch"))'

wait_where 60 1 "$(ev SessionStart)" || die "no SessionStart within 60 s"
sleep 3   # let the TUI finish drawing

case $SC in
ask)
  say "Use the AskUserQuestion tool exactly once: ask me which colour I prefer, options Red and Blue. After my answer reply with only the chosen colour. Use no other tool."
  wait_where 90 1 "$(ev PreToolUse) and .payload.tool_name == \"AskUserQuestion\"" || die "no AskUserQuestion"
  sleep 4                                   # dialog drawn; past the 2 s freshness window
  send "key enter"                          # option 1
  wait_where 8 1 "$(ev PostToolUse) and .payload.tool_name == \"AskUserQuestion\"" ||
    { send "key enter"; wait_where 10 1 "$(ev PostToolUse) and .payload.tool_name == \"AskUserQuestion\""; } || die "question not answered"
  wait_where 60 1 "$(ev Stop)" || echo "no Stop within 60 s"
  ;;
plan)
  say "This is a test of plan approval. Do not read, search or write anything. Immediately call ExitPlanMode with this plan: Reply with the single word ok. After approval reply with the single word ok and use no tool."
  wait_where 90 1 "$(ev PreToolUse) and .payload.tool_name == \"ExitPlanMode\"" || die "no ExitPlanMode"
  sleep 4
  send "key enter"                          # option 1
  wait_where 8 1 "$(ev PostToolUse) and .payload.tool_name == \"ExitPlanMode\"" ||
    { send "key enter"; wait_where 10 1 "$(ev PostToolUse) and .payload.tool_name == \"ExitPlanMode\""; } || die "plan not approved"
  wait_where 60 1 "$(ev Stop)" || echo "no Stop within 60 s"
  ;;
bg)
  say "In one single message launch two subagents with the Agent tool, both with run_in_background true and subagent_type general-purpose. Agent A task: run the Bash command 'sleep 3' once in the foreground, then reply with the single word A. Agent B task: run the Bash command 'sleep 8' ten times, one Bash call after the other, each in the foreground with run_in_background false; never use Monitor or any other tool; then reply with the single word B. As soon as both are launched end your turn by replying with the single word launched. When an agent reports back, reply with one word and use no tool."
  wait_where 90 1 "$(ev Stop)" || die "the launch turn never stopped"
  wait_where 240 2 "$gp_stop" || echo "fewer than 2 agents stopped within 240 s"
  wait_where 90 3 "$(ev Stop)" || echo "fewer than 3 Stop within 90 s"
  ;;
bg-permission)
  say "In one single message launch two subagents with the Agent tool, both with run_in_background true and subagent_type general-purpose. Agent A task: run the Bash command 'sleep 3' once in the foreground, then reply with the single word A. Agent B task: first run the Bash command 'touch $OUT/marker-b' in the foreground, then run the Bash command 'sleep 8' three times, one call after the other, each in the foreground with run_in_background false; never use Monitor or any other tool; then reply with the single word B. As soon as both are launched end your turn by replying with the single word launched. When an agent reports back, reply with one word and use no tool."
  wait_where 90 1 "$(ev Stop)" || die "the launch turn never stopped"
  wait_where 90 1 "$(ev PermissionRequest) and .payload.agent_id != null" || die "no subagent PermissionRequest"
  wait_where 60 2 "$(ev Stop)" || echo "A's hand-back turn did not stop within 60 s"
  sleep 8                                   # past the 6 s permission_prompt notification
  echo "record while B waits for permission: $(jq -r '.sessions | to_entries[0].value.state' "$STATE" 2>/dev/null) (should be input)"
  send "key enter"                          # 1. Yes
  wait_where 120 2 "$gp_stop" || echo "fewer than 2 agents stopped within 120 s"
  wait_where 90 3 "$(ev Stop)" || echo "fewer than 3 Stop within 90 s"
  ;;
bg-kill)
  # /tasks with a single task opens straight into its details; x stops it.
  stop_task() { send "type /tasks"; sleep 1; send "key enter"; sleep 2; send "type x"; }
  say "Run the Bash command 'sleep 20' with run_in_background true. Then end your turn at once by replying with the single word started. When the shell reports back, reply with the single word done and use no tool."
  wait_where 90 1 "$(ev Stop)" || die "the first shell turn never stopped"
  sleep 1                                   # the helper runs beside the recorder
  echo "record while the shell runs: $(rec)"
  wait_where 60 2 "$(ev Stop)" || echo "no turn within 60 s after the shell ended"
  say "Run the Bash command 'sleep 300' with run_in_background true. Then end your turn at once by replying with the single word started. When the shell reports back, reply with the single word done and use no tool."
  wait_where 90 3 "$(ev Stop)" || die "the second shell turn never stopped"
  sleep 3
  stop_task
  sleep 10
  echo "record 10 s after the shell was stopped from /tasks: $(rec) (no hook fires)"
  say "Launch one subagent with the Agent tool, run_in_background true, subagent_type general-purpose. Its task: run the Bash command 'sleep 8' ten times, one Bash call after the other, each in the foreground with run_in_background false; never use Monitor or any other tool; then reply with the single word B. As soon as it is launched end your turn by replying with the single word launched. When the agent reports back, reply with one word and use no tool."
  wait_where 90 4 "$(ev Stop)" || die "the agent turn never stopped"
  sleep 6
  echo "record while the agent runs: $(rec)"
  stop_task
  wait_where 30 5 "$(ev Stop)" || echo "no hand-back turn within 30 s after the agent was stopped"
  sleep 2
  echo "record after the agent's hand-back: $(rec)"
  ;;
bg-deny)
  say "Launch one subagent with the Agent tool, run_in_background true, subagent_type general-purpose. Its task: first run the Bash command 'touch $OUT/marker-b' in the foreground; whatever its result, then run the Bash command 'sleep 8' two times, one call after the other, each in the foreground with run_in_background false; never use Monitor or any other tool; then reply with the single word B. As soon as it is launched end your turn by replying with the single word launched. When the agent reports back, reply with one word and use no tool."
  wait_where 90 1 "$(ev Stop)" || die "the launch turn never stopped"
  wait_where 90 1 "$(ev PermissionRequest) and .payload.agent_id != null" || die "no subagent PermissionRequest"
  sleep 8                                   # past the 6 s permission_prompt notification
  echo "record while B waits for permission: $(rec) (should be input)"
  send "key esc"                            # deny
  sleep 5
  echo "record 5 s after the deny: $(rec)"
  wait_where 120 1 "$gp_stop" || echo "B did not stop within 120 s after the deny"
  wait_where 60 2 "$(ev Stop)" || echo "no hand-back turn within 60 s"
  sleep 2
  echo "record after B's hand-back: $(rec)"
  ;;
bg-two-dialogs)
  # Each phase: wait until both dialogs are open, approve the one on screen,
  # see whose PostToolUse comes, approve the second.
  phase() { # phase <n> <prompt>
    local n=$1 req=$(( $1 * 2 ))
    say "$2"
    wait_where 90 "$req" "$(ev PermissionRequest)" || die "phase $n: fewer than $req PermissionRequest"
    sleep 3
    echo "phase $n requested (in order): $(who_where "$(ev PermissionRequest)"); record: $(rec)"
    send "key enter"                        # 1. Yes, on the dialog shown first
    wait_where 20 $((req - 1)) "$touch_post" || echo "phase $n: no touch PostToolUse 20 s after the first Enter"
    echo "phase $n answered first: $(who_where "$touch_post"); record: $(rec)"
    sleep 3
    send "key enter"
    wait_where 20 "$req" "$touch_post" || echo "phase $n: no second touch PostToolUse"
    echo "phase $n answered (in order): $(who_where "$touch_post"); record: $(rec)"
    wait_where 90 "$n" "$gp_stop" || echo "phase $n: the agent did not stop within 90 s"
    sleep 10                                # its hand-back turn
    echo "phase $n settled: $(rec)"
  }
  phase 1 "Launch one subagent with the Agent tool, run_in_background true, subagent_type general-purpose. Its task: run the Bash command 'touch $OUT/marker-b1' in the foreground, then reply with the single word B; never use any other tool. Right after launching it, run the Bash command 'sleep 6' in the foreground yourself, then run the Bash command 'touch $OUT/marker-main1' in the foreground yourself, then end your turn by replying with the single word done. When the agent reports back, reply with one word and use no tool."
  phase 2 "Launch one subagent with the Agent tool, run_in_background true, subagent_type general-purpose. Its task: run the Bash command 'sleep 6' in the foreground, then run the Bash command 'touch $OUT/marker-b2' in the foreground, then reply with the single word B; never use any other tool. Right after launching it, run the Bash command 'touch $OUT/marker-main2' in the foreground yourself, then end your turn by replying with the single word done. When the agent reports back, reply with one word and use no tool."
  # Phase 3: two agents, C asks first, D 6 s later; the main thread asks nothing.
  say "In one single message launch two subagents with the Agent tool, both with run_in_background true and subagent_type general-purpose. Agent C task: run the Bash command 'touch $OUT/marker-c3' in the foreground, then reply with the single word C; never use any other tool. Agent D task: run the Bash command 'sleep 6' in the foreground, then run the Bash command 'touch $OUT/marker-d3' in the foreground, then reply with the single word D; never use any other tool. As soon as both are launched end your turn by replying with the single word launched. When an agent reports back, reply with one word and use no tool."
  wait_where 90 6 "$(ev PermissionRequest)" || die "phase 3: fewer than 6 PermissionRequest"
  sleep 3
  echo "phase 3 requested (in order): $(who_where "$(ev PermissionRequest)"); record: $(rec)"
  send "key enter"
  wait_where 20 5 "$touch_post" || echo "phase 3: no touch PostToolUse 20 s after the first Enter"
  echo "phase 3 answered first: $(who_where "$touch_post"); record: $(rec)"
  sleep 3
  send "key enter"
  wait_where 20 6 "$touch_post" || echo "phase 3: no second touch PostToolUse"
  echo "phase 3 answered (in order): $(who_where "$touch_post"); record: $(rec)"
  wait_where 90 4 "$gp_stop" || echo "phase 3: the agents did not both stop within 90 s"
  sleep 10
  echo "phase 3 settled: $(rec)"
  ;;
bg-clear)
  say "Launch one subagent with the Agent tool, run_in_background true, subagent_type general-purpose. Its task: run the Bash command 'sleep 8' five times, one Bash call after the other, each in the foreground with run_in_background false; never use Monitor or any other tool; then reply with the single word B. As soon as it is launched end your turn by replying with the single word launched. When the agent reports back, reply with one word and use no tool."
  wait_where 90 1 "$(ev Stop)" || die "the launch turn never stopped"
  sleep 2
  echo "records before /clear: $(recs)"
  say "/clear"
  wait_where 15 1 "$(ev SessionEnd)" && echo "SessionEnd fired: $(jq -c 'select(.payload.hook_event_name == "SessionEnd") | .payload | {session_id, reason}' "$PAY")" ||
    echo "NO SessionEnd within 15 s of /clear"
  wait_where 15 2 "$(ev SessionStart)" && echo "second SessionStart: $(jq -c 'select(.payload.hook_event_name == "SessionStart") | .payload | {session_id, source}' "$PAY" | tail -1)"
  sleep 2
  echo "records after /clear: $(recs)"
  wait_where 120 1 "$gp_stop" || echo "the agent did not stop within 120 s"
  wait_where 60 2 "$(ev Stop)" || echo "no hand-back Stop within 60 s"
  sleep 2
  echo "hand-back events: $(jq -c 'select(.payload.hook_event_name == "SubagentStop" or .payload.hook_event_name == "Stop") | .payload | {e: .hook_event_name, s: .session_id[0:8]}' "$PAY" | paste -sd' ')"
  echo "records at the end: $(recs)"
  ;;
esac

sleep 2
say "/exit"
for _ in $(seq 1 100); do kill -0 "$DRV" 2>/dev/null || break; sleep 0.1; done
echo "captured $(jq -c 'select(.payload)' "$PAY" | wc -l) hook events -> $PAY"
echo "next: WSDOTS_HELPER=$HELPER $WSDOTS_TESTS_DIR/replay.sh $PAY"
