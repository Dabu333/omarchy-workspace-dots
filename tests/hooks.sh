#!/bin/bash
# The prompt lifecycle with a real Claude Code session, driven unattended.
#
# `claude -p` never shows a permission prompt (an "ask" outcome is denied by
# a rule before any PermissionRequest hook runs; that hook path only exists
# for background agents), so this drives an *interactive* claude inside a
# pseudo-terminal (tests/pty-driver.py) and answers its dialogs by keystroke,
# synchronising on a recorder hook. Nothing here touches your focus or the
# real bar: the helper under test writes to a scratch XDG_STATE_HOME through
# the scratch project's own hooks, and the claude process runs with a second
# scratch XDG_STATE_HOME so the hooks installed in ~/.claude/settings.json
# (whatever version) write somewhere harmless. Needs a terminal window in
# this shell's ancestry (the helper resolves the window like a real session).
#
# Scenarios, one session:
#   (a) a batch with a slow approval: yellow (input) from the PermissionRequest
#       on, while the sibling Read runs and while the 6-second-late
#       permission_prompt notification lands; white (running) once the
#       approved Read finishes. A serial run is reported as "not batched"
#       (retried up to 3x), never as a failure.
#   (b) deny ("No", picked by its label, + a message): white on Claude's next
#       tool call, or on the message if the TUI turned it into a new prompt.
#   (c) Esc on the dialog: no Stop, the dot stays yellow; typing the next
#       prompt turns it white; the turn ends green.
#   (d) /exit: done before SessionEnd, record gone after it, no temp files.
#
#   WSDOTS_HELPER=./bin/omarchy-agent-alert tests/hooks.sh   # test the repo copy
#   WSDOTS_MODEL=sonnet                                       # model for the session
set -u
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
need jq claude sha1sum python3 mkfifo
[ -x "$WSDOTS_HELPER" ] || fail "helper not found: $WSDOTS_HELPER"
HELPER=$(readlink -f "$WSDOTS_HELPER")
DRIVER="$WSDOTS_TESTS_DIR/pty-driver.py"
MODEL=${WSDOTS_MODEL:-sonnet}

PROJ="$WSDOTS_RUN/proj"
scratch_state                      # the helper under test writes here
SINK=$(mktemp -d "${TMPDIR:-/tmp}/wsdots-sink.XXXXXX")   # installed hooks write here
RLOG="$WSDOTS_RUN/recorder.log"    # epoch_ns event tool_name agent_id notification_type session_id file_path
PLOG="$WSDOTS_RUN/poller.log"      # epoch_ns state tool
TLOG="$WSDOTS_RUN/tty.log"         # raw terminal output of the session
FIFO="$WSDOTS_RUN/keys"
POLLER=""; DRV=""

cleanup() {
  [ -n "$DRV" ] && kill -0 "$DRV" 2>/dev/null && { echo quit >"$FIFO"; sleep 1; kill "$DRV" 2>/dev/null; }
  [ -n "$POLLER" ] && kill "$POLLER" 2>/dev/null
  untrust
  rm -rf "$PROJ" "$SINK" "$RLOG" "$PLOG" "$FIFO"
  scratch_state_cleanup
}
trap cleanup EXIT

# --- scratch project --------------------------------------------------------
# A fresh directory would show the trust dialog; the flag lives in
# ~/.claude.json. Set it for the scratch path only and remove it on exit.
CJ="$HOME/.claude.json"
trust() {
  local tmp; tmp=$(mktemp)
  jq --arg p "$PROJ" '.projects[$p] = ((.projects[$p] // {}) + {hasTrustDialogAccepted: true})' "$CJ" >"$tmp" && cat "$tmp" >"$CJ"
  rm -f "$tmp"
}
untrust() {
  local tmp; tmp=$(mktemp)
  [ -f "$CJ" ] && jq --arg p "$PROJ" 'del(.projects[$p])' "$CJ" >"$tmp" && cat "$tmp" >"$CJ"
  rm -f "$tmp"
}
rm -rf "$PROJ"; mkdir -p "$PROJ/.claude/hooks" "$PROJ/ask" "$PROJ/free"
trust
A="$PROJ/ask/a.txt"; B="$PROJ/free/b.txt"
echo "x marks the spot" >"$A"
echo "x marks the spot" >"$B"

cat >"$PROJ/.claude/hooks/record.sh" <<EOF
#!/bin/bash
p=\$(cat)
printf '%s %s\n' "\$(date +%s%N)" "\$(jq -r '[.hook_event_name, (.tool_name // "-"), (.agent_id // "-"), (.notification_type // "-"), .session_id, (.tool_input.file_path // "-")] | join(" ")' <<<"\$p")" >>"$RLOG"
EOF
chmod +x "$PROJ/.claude/hooks/record.sh"

# The ten omarchy hooks, same shape as hooks/claude-hooks.json, aimed at the
# helper under test; the recorder on every one of them plus SessionStart.
jq -n --arg h "$HELPER" --arg st "$XDG_STATE_HOME" --arg rec "$PROJ/.claude/hooks/record.sh" \
  --arg ask "Read(./ask/**)" --arg free "Read(./free/**)" '
  def cmd($c): {type: "command", command: ("XDG_STATE_HOME=" + $st + " " + $h + " " + $c), timeout: 10};
  def rec: {type: "command", command: $rec, timeout: 10};
  {
    permissions: { allow: [$free], ask: [$ask] },
    hooks: {
      SessionStart:       [{hooks: [rec]}],
      UserPromptSubmit:   [{hooks: [cmd("running"), rec]}],
      PreToolUse:         [{hooks: [cmd("running"), rec]}],
      PostToolUse:        [{hooks: [cmd("running"), rec]}],
      PostToolUseFailure: [{hooks: [cmd("running"), rec]}],
      PermissionRequest:  [{hooks: [cmd("input"), rec]}],
      Notification:       [{matcher: "permission_prompt|agent_needs_input|elicitation_dialog|elicitation_url_dialog|idle_prompt",
                            hooks: [cmd("input"), rec]}],
      Stop:               [{hooks: [cmd("done"), rec]}],
      StopFailure:        [{hooks: [cmd("error"), rec]}],
      PostCompact:        [{hooks: [cmd("running"), rec]}],
      SessionEnd:         [{hooks: [cmd("clear"), rec]}]
    }
  }' >"$PROJ/.claude/settings.json"

# --- observation ------------------------------------------------------------
poller() { # log every change of the (single) record in the scratch state file
  local last="" cur
  while :; do
    cur=$(jq -r '.sessions | to_entries[0].value | if . == null then "none -" else "\(.state) \([.open[]?.tool] | join(",") | if . == "" then "-" else . end)" end' "$WSDOTS_STATE" 2>/dev/null || echo "none -")
    if [ "$cur" != "$last" ]; then printf '%s %s\n' "$(date +%s%N)" "$cur" >>"$PLOG"; last=$cur; fi
    sleep 0.02
  done
}
# first main-thread "<event> [tool [path]]" after ns $4: t_of <event> <tool|""> <path|""> [after]
t_of() { awk -v e="$1" -v t="${2:-}" -v f="${3:-}" -v a="${4:-0}" '$1 > a && $2 == e && (t == "" || $3 == t) && (f == "" || $7 == f) && $4 == "-" { print $1; exit }' "$RLOG"; }
n_of() { awk -v e="$1" -v n="${2:-}" '$2 == e && (n == "" || $5 == n)' "$RLOG" | wc -l; }
state_at() { awk -v n="$1" '$1 <= n { s = $2 } END { print (s == "" ? "none" : s) }' "$PLOG"; }   # last state before ns
tool_at()  { awk -v n="$1" '$1 <= n { s = $3 } END { print (s == "" ? "-" : s) }' "$PLOG"; }
states_between() { awk -v a="$1" -v b="$2" '$1 > a && $1 <= b { print $2 }' "$PLOG" | sort -u | tr '\n' ' '; }
ms() { echo $(( ($2 - $1) / 1000000 )); }
now_ns() { date +%s%N; }
wait_event() { # wait_event <secs> <event> <tool|""> <path|""> <after> -> T
  local secs=$1; shift
  wait_for "$secs" "$2" sh -c '[ -n "$(awk -v e="$1" -v t="$2" -v f="$3" -v a="$4" '"'"'$1 > a && $2 == e && (t == "" || $3 == t) && (f == "" || $7 == f) && $4 == "-"'"'"' "$5")" ]' _ "$1" "$2" "$3" "$4" "$RLOG" || return 1
  T=$(t_of "$1" "$2" "$3" "$4")
  sleep 0.6   # the checks look up to 500 ms past the event; let that time pass
}
send() { printf '%s\n' "$1" >"$FIFO"; }
say()  { send "type $1"; send "key enter"; }
# The session output after byte $1 as lines of text: a cursor move becomes a
# space, other escape codes go (the TUI draws "Do\e[5Gyou", "3. \e[39mNo").
tty_text() { tail -c +"$(($1 + 1))" "$TLOG" | tr '\r' '\n' | sed 's/\x1b\[[0-9]*[CG]/ /g; s/\x1b\[[0-9;?<=>]*[A-Za-z]//g'; }
# Number of the dialog option labelled exactly $1, drawn after byte $2. The
# list differs per tool and version: 2.1.258 "2. No", 2.1.284 "3. No".
option_no() { tty_text "$2" | sed -nE "s/^[^0-9]*([0-9]+)\. $1[[:space:]]*\$/\1/p" | tail -1; }

# --- the session --------------------------------------------------------------
: >"$RLOG"; : >"$PLOG"; : >"$TLOG"; rm -f "$WSDOTS_STATE" "$FIFO"; mkfifo "$FIFO"
poller & POLLER=$!
(cd "$PROJ" && XDG_STATE_HOME="$SINK" exec python3 "$DRIVER" "$FIFO" "$TLOG" -- claude --model "$MODEL" --permission-mode default) &
DRV=$!
wait_event 60 SessionStart "" "" 0 || fail "the session did not start within 60 s; tty: $(tail -c 300 "$TLOG")"
sleep 3   # let the TUI finish drawing before the first keystrokes
SID=$(awk '$2 == "SessionStart" { print $5; exit }' "$RLOG")

# (a) batch with a slow approval ---------------------------------------------
PROMPT_A="In one single message, make exactly two Read tool calls in parallel: Read $A and Read $B. Then reply with the single word done."
batched=""
for attempt in 1 2 3; do
  t0=$(now_ns)
  say "$PROMPT_A"
  wait_event 90 PermissionRequest Read "$A" "$t0" || fail "no PermissionRequest for Read $A within 90 s; recorder: $(cat "$RLOG")"
  tpr=$T
  sleep 7                                   # past the 6 s permission_prompt notification
  send "key enter"                          # 1. Yes
  wait_event 90 Stop "" "" "$tpr" || fail "no Stop after the approval; recorder: $(cat "$RLOG")"
  tgpre=$(t_of PreToolUse Read "$B" "$t0"); tgpost=$(t_of PostToolUse Read "$B" "$t0"); trpost=$(t_of PostToolUse Read "$A" "$t0")
  [ -n "$trpost" ] || fail "the approved Read never finished; recorder: $(cat "$RLOG")"
  if [ -n "$tgpre" ] && [ "$tgpre" -lt "$trpost" ] && [ -n "$tgpost" ] && [ "$tgpost" -lt "$trpost" ]; then batched=1; break; fi
  note "attempt $attempt: the model did not batch the two Reads (sibling pre=${tgpre:-none} post=${tgpost:-none}, prompted Read post=$trpost)"
  [ "$attempt" -lt 3 ] && sleep 2
done
[ "$(state_at "$((tpr + 300000000))")" = input ] || fail "300 ms after the PermissionRequest the record should be input, poller: $(cat "$PLOG")"
fpa=$(tool_at "$((tpr + 300000000))")
[ "$fpa" != "-" ] && [ -n "$fpa" ] || fail "input record carries no fingerprint, poller: $(cat "$PLOG")"
ok "PermissionRequest(Read a.txt) -> input (yellow), fingerprint $fpa"
if [ -n "$batched" ]; then
  between=$(states_between "$((tpr + 300000000))" "$((trpost - 50000000))")
  [ -z "$between" ] || fail "state changed while the dialog was open (sibling Read ran at +$(ms "$tpr" "$tgpre")..+$(ms "$tpr" "$tgpost") ms): $between"
  ok "sibling Read b.txt (PreToolUse +$(ms "$tpr" "$tgpre") ms, PostToolUse +$(ms "$tpr" "$tgpost") ms) left the yellow alone"
else
  note "not batched after 3 attempts; the sibling assertion is skipped"
fi
tnot=$(t_of Notification "" "" "$tpr")
if [ -n "$tnot" ] && [ "$tnot" -lt "$trpost" ]; then
  [ "$(state_at "$((tnot + 300000000))")" = input ] && [ "$(tool_at "$((tnot + 300000000))")" = "$fpa" ] ||
    fail "the permission_prompt notification changed the record, poller: $(cat "$PLOG")"
  ok "permission_prompt notification at +$(ms "$tpr" "$tnot") ms kept input and the fingerprint"
else
  note "(no permission_prompt notification recorded before the approval)"
fi
[ "$(state_at "$((trpost + 500000000))")" = running ] || fail "500 ms after the approved Read finished the record should be running, poller: $(cat "$PLOG")"
ok "approved Read finished at +$(ms "$tpr" "$trpost") ms -> running (white)"
tstop=$(t_of Stop "" "" "$tpr")
[ "$(state_at "$((tstop + 500000000))")" = done ] || fail "after Stop the record should be done, poller: $(cat "$PLOG")"
ok "turn ended -> done (green)"

# (b) deny with a message -----------------------------------------------------
t0=$(now_ns); off=$(stat -c %s "$TLOG")
say "Read $A once more. If that is refused, Read $B instead and tell me what it says."
wait_event 90 PermissionRequest Read "$A" "$t0" || fail "no PermissionRequest for the second Read; recorder: $(cat "$RLOG")"
tpr=$T
sleep 3
no=$(option_no No "$off")
[ -n "$no" ] || fail "the dialog has no option labelled No; screen: $(tty_text "$off" | tr -cd '[:print:]\n' | grep -v '^ *$' | tail -12)"
send "type $no"                             # No (opens the feedback box or denies outright)
note "(No is option $no on this dialog)"
sleep 1
say "Use $B instead."
# Either Claude carries on with the message attached to the denied tool
# (PreToolUse on b.txt, no UserPromptSubmit) or the text became a new prompt
# (UserPromptSubmit). Both must end white, then green.
wait_event 90 Stop "" "" "$tpr" || fail "no Stop after the deny; recorder: $(cat "$RLOG")"
tnext=$(t_of PreToolUse "" "" "$tpr"); tups=$(t_of UserPromptSubmit "" "" "$tpr")
[ "$(state_at "$((tpr + 300000000))")" = input ] || fail "after the second PermissionRequest the record should be input, poller: $(cat "$PLOG")"
if [ -n "$tups" ] && { [ -z "$tnext" ] || [ "$tups" -lt "$tnext" ]; }; then
  [ "$(state_at "$((tups + 500000000))")" = running ] || fail "500 ms after the new prompt the record should be running, poller: $(cat "$PLOG")"
  ok "deny: the message became a new prompt at +$(ms "$tpr" "$tups") ms -> running (white)"
else
  [ -n "$tnext" ] || fail "Claude neither called a tool nor got a new prompt after the deny; recorder: $(cat "$RLOG")"
  [ "$(ms "$tpr" "$tnext")" -ge 2000 ] || fail "Claude's next tool came $(ms "$tpr" "$tnext") ms after the prompt opened; the 2 s guard would read it as batch noise"
  [ "$(state_at "$((tnext + 500000000))")" = running ] || fail "500 ms after Claude's next PreToolUse the record should be running, poller: $(cat "$PLOG")"
  ok "deny with a message: Claude carried on, next PreToolUse at +$(ms "$tpr" "$tnext") ms -> running (white)"
fi
tstop=$(t_of Stop "" "" "$tpr")
[ "$(state_at "$((tstop + 500000000))")" = done ] || fail "after Stop the record should be done, poller: $(cat "$PLOG")"
ok "turn ended -> done"

# (c) Esc on the dialog --------------------------------------------------------
t0=$(now_ns)
say "Read $A one more time, then reply with the single word done."
wait_event 90 PermissionRequest Read "$A" "$t0" || fail "no PermissionRequest for the third Read; recorder: $(cat "$RLOG")"
tpr=$T
sleep 3
send "key esc"
sleep 3
[ -z "$(t_of Stop "" "" "$tpr")" ] || fail "Stop fired after Esc; the interrupt behaviour changed"
[ "$(state_at "$(now_ns)")" = input ] || fail "3 s after Esc the record should still be input (nothing fires on an interrupt), poller: $(cat "$PLOG")"
ok "Esc: no hook fires, the dot stays yellow (corrected by idle_prompt after ~60 s, covered in tests/helper.sh)"
t0=$(now_ns)
say "Reply with the single word ok."
wait_event 90 Stop "" "" "$t0" || fail "no Stop after the follow-up prompt; recorder: $(cat "$RLOG")"
tups=$(t_of UserPromptSubmit "" "" "$t0")
[ "$(state_at "$((tups + 500000000))")" = running ] || fail "500 ms after the follow-up prompt the record should be running, poller: $(cat "$PLOG")"
ok "next prompt -> running (white)"
tstop=$(t_of Stop "" "" "$t0")
[ "$(state_at "$((tstop + 500000000))")" = done ] || fail "after Stop the record should be done"
ok "turn ended -> done"

# (d) /exit ------------------------------------------------------------------
t0=$(now_ns)
say "/exit"
wait_event 30 SessionEnd "" "" "$t0" || fail "no SessionEnd after /exit; recorder: $(tail -5 "$RLOG")"
tend=$T
wait_for 10 "driver exit" sh -c '! kill -0 "$1" 2>/dev/null' _ "$DRV" || note "(claude still running after SessionEnd)"
[ "$(state_at "$tend")" = done ] || fail "state before SessionEnd should be done, poller: $(tail -3 "$PLOG")"
wait_for 3 "record gone" no_record "$SID" || fail "record still present after SessionEnd: $(record "$SID")"
ok "SessionEnd -> record gone after $(ms "$tend" "$(awk 'END { print $1 }' "$PLOG")") ms"
[ -z "$(ls "$(dirname "$WSDOTS_STATE")"/.agent-alerts.* 2>/dev/null)" ] || fail "temp files left behind"
[ "$(n_of SessionStart)" = 1 ] || note "($(n_of SessionStart) SessionStart events recorded)"
ok "no temp files"

echo "PASS: tests/hooks.sh"
