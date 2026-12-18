# shellcheck shell=bash disable=SC2034,SC2154  # a sourced adapter: the helper reads SID and EVENT (and AGENT_ARGV0), and sets payload and US
# lib/agents/claude.sh — the Claude Code adapter of omarchy-agent-alert.
# Sourced by the helper for a call without --agent (Claude Code's hooks) and
# for `--agent claude`.
# It reads Claude Code's hook payload and turns each event into the core's
# input (docs/design.md, "Agents and adapters"): agent_read sets SID and
# EVENT, agent_event decides what the record becomes and hands that to the
# core's write_state / clear_record. It never touches the state file itself.
#
# Driven by Claude Code hooks. The subcommand names the state the event
# usually means; the adapter then looks at hook_event_name (and a few payload
# fields) to decide whether the stored record really changes:
#
#   running   UserPromptSubmit, PreToolUse, PostToolUse, PostToolUseFailure,
#             PostCompact
#   input     PermissionRequest, Notification
#   done      Stop
#   error     StopFailure
#   clear     SessionEnd (and manual /compact)
#
# Rules (v1.1). Every prompt waiting for the user is an entry of the record's
# "open" list, {by, tool, at}: by = the agent_id of the payload that opened it
# ("" = the main thread; subagents' payloads carry an agent_id), tool = fp,
# at = when it opened. While any entry is open the record is "input";
# otherwise it is the state named below. "fp" = sha1(tool_name, tool_input)
# truncated to 16 hex chars — PermissionRequest carries no tool_use_id, so a
# prompt is matched by this fingerprint. AskUserQuestion is hashed without
# the answers/annotations keys that Claude Code adds to its tool_input once
# the user answered. "fresh" = the stored record was written < 2 s ago.
# Claude Code shows a main-thread dialog before an agent's that is already
# open, so prompts are not answered in the order they opened: an entry
# closes only on its owner's own signal, or when its owner is gone.
# Claude Code's own agents are not work: the prompt suggestion it forks right
# after a main-thread Stop carries an agent_id but no agent_type (subagents'
# payloads carry both) and may try a tool, which is denied to it, so only its
# PreToolUse fires. Its tool events never turn a done, error or missing
# record into running.
#
#   PermissionRequest                    -> opens one for the caller and fp
#   PreToolUse AskUserQuestion/ExitPlanMode (main) -> opens one for the main
#                                           thread (after the rule below)
#   PreToolUse                           -> closes the caller's entries opened
#                                           >= 2 s ago (its dialog was
#                                           resolved: a deny fires no hook);
#                                           younger ones stay (siblings of one
#                                           batch start before the dialog);
#                                           running
#   PostToolUse / PostToolUseFailure     -> closes the caller's entry with this
#                                           fp, or one without fp; running
#   the three above from Claude Code's   -> the same, but only on a running or
#   own agent (agent_id, no agent_type)     input record
#   UserPromptSubmit                     -> typed: closes all; a hand-back
#                                           (prompt starts with a prefix in
#                                           HANDBACK_PREFIXES) closes only the
#                                           entries of the tasks it names, as
#                                           they have stopped; running
#   Notification (only when not fresh)   -> wanted types: opens one without
#                                           owner or fp when none is open;
#                                           idle_prompt (running/input, bg
#                                           empty): closes the main thread's;
#                                           done
#   Stop                                 -> closes the main thread's entries and
#                                           those of agents it does not list
#                                           running; done, or running while
#                                           background tasks run, bg = their
#                                           ids (ignored with stop_hook_active)
#   StopFailure                          -> closes the main thread's; error
#   PostCompact                          -> manual: clear; auto: running
#   SessionEnd                           -> clear; with reason "clear" a record
#                                           with tasks in bg stays (they carry
#                                           over into the new session id)

# The names of Claude Code's process are its row's comm column in
# lib/agents/registry. A launcher that execs versions/<version> of the
# native install runs it under the version number: such a process is Claude
# Code when its argv0 matches this.
AGENT_ARGV0='*/claude/versions/*'

# notification_type values that mean "a human is being waited on". Everything
# else Claude Code emits here (auth_success, push_notification, the ten
# quota_auto_resume_* variants) must not light the bar.
# idle_prompt is handled separately: 60 s of silence after an interrupted
# turn (Esc, plain deny — neither fires Stop) is the only signal that the
# turn is over, so it corrects running/input to done. Claude Code also sends
# it 60 s after a Stop that left background tasks running; while those run
# (bg), it is ignored.
WANTED_NOTIFICATIONS="permission_prompt agent_needs_input elicitation_dialog elicitation_url_dialog"

# FP: the fingerprint of the tool call (see header), empty without one ($fp
# in ASKS and FINISHED). sha1sum is a process, so only the events whose
# open-expr reads $fp call this.
FP=""
fingerprint() {
  [ -n "$P_CALL" ] || return 0
  { FP=$(sha1sum); } <<<"$P_CALL"
  FP=${FP:0:16}
}

# Read the payload: SID and EVENT for the core (and the rules), ME and the
# P_* fields for the rules.
agent_read() {
  # The payload fields the events read, from one jq run (a hand-back's task ids
  # take a second, see UserPromptSubmit): a hook's time goes almost entirely
  # into starting processes, so the helper starts as few as it can. jq joins
  # the fields with the unit separator US (0x1f) and removes it from the
  # strings (a bash variable cannot hold the NUL that would be the natural
  # separator); mapfile splits them in one pass. Never a pattern removal such
  # as ${fields#*"$US"} on them: bash tries the pattern at every position, so
  # its time grows with the square of the text it skips, and a 100 KB Write
  # took 17 s, past the hooks' 10 s timeout. Each string field is
  # `.[key] // "" | tostring`. Besides them:
  #   P_PROMPT_HEAD  the prompt's first 64 characters, enough for every prefix
  #                  in HANDBACK_PREFIXES
  #   P_CALL         the fingerprint's input (see header) as compact JSON,
  #                  [tool_name, tool_input]; "" when the payload names no tool.
  #                  AskUserQuestion's PostToolUse carries the user's answers
  #                  inside tool_input (answers, annotations); the question is
  #                  hashed as it was asked.
  #   P_REASON       why the session ends (SessionEnd: clear, logout, ...)
  #   P_BG           the ids of the running background tasks (Stop), a JSON array
  { fields=$(jq -c -j 'def f($k): .[$k] // "" | tostring | gsub("\u001f"; "");
    f("session_id"), "\u001f", f("hook_event_name"), "\u001f", f("agent_id"), "\u001f",
    f("agent_type"), "\u001f", f("notification_type"), "\u001f", f("trigger"), "\u001f",
    f("tool_name"), "\u001f", f("stop_hook_active"), "\u001f", (f("prompt") | .[0:64]), "\u001f",
    f("reason"), "\u001f",
    ((select(.tool_name != null)
      | [.tool_name, (if .tool_name == "AskUserQuestion" and (.tool_input | type) == "object"
                      then .tool_input | del(.answers, .annotations) else .tool_input end)]) // ""), "\u001f",
    ([.background_tasks[]? | objects | select(.status == "running") | .id | tostring] | unique)'); } \
    <<<"$payload" 2>/dev/null
  # bash reads a here-string of up to 64 KiB from a pipe, byte by byte (about
  # 80 ms at the worst), a larger one from a temporary file; the newline it adds
  # ends up in the last field (P_BG).
  mapfile -t -d "$US" P <<<"$fields"
  P[-1]=${P[-1]%$'\n'}
  SID=${P[0]-} EVENT=${P[1]-} ME=${P[2]-} P_AGENT_TYPE=${P[3]-} P_NTYPE=${P[4]-} P_TRIGGER=${P[5]-}
  P_TOOL=${P[6]-} P_STOP_ACTIVE=${P[7]-} P_PROMPT_HEAD=${P[8]-} P_REASON=${P[9]-} P_CALL=${P[10]-}
  P_BG=${P[11]:-[]}
}

# The caller: the agent_id of the subagent the hook fired in, "" for the main
# thread ($me in the jq filters below).
ME=""
is_sub() { [ -n "$ME" ]; }
# One of Claude Code's own agents, e.g. the prompt suggestion (see header).
is_internal() { is_sub && [ -z "$P_AGENT_TYPE" ]; }

# Prompts Claude Code submits by itself: a background task handing back (it
# stopped: completed, failed or stopped from /tasks), or a message from
# another session. Neither is the user answering anything.
HANDBACK_PREFIXES=('<task-notification>' 'Another Claude session sent a message:')
is_handback() {
  local p
  for p in "${HANDBACK_PREFIXES[@]}"; do
    [[ $P_PROMPT_HEAD == "$p"* ]] && return 0
  done
  return 1
}
# The task ids a hand-back names ($handed in the jq filters below).
HANDED='[]'

# jq fragments shared by the events.
NOT_FRESH='(($r | not) or (($at - ($r.at // 0)) >= 2))'
# The session is at work or waiting: not done, error or gone.
BUSY='($r != null and ($r.state == "running" or $r.state == "input"))'
# Open-exprs: the caller's dialog for this tool opens (one entry per owner
# and fingerprint; a repeat keeps the first);
ASKS='$open + [{by: $me, tool: $fp, at: $at}] | unique_by([.by, .tool])'
# the caller starts a tool: its prompts opened >= 2 s ago were resolved;
MOVES_ON='$open | map(select(.by != $me or ($at - .at) < 2))'
# the caller's tool finished: its prompt for this fp (or without fp) closes;
FINISHED='$open | map(select(.by != $me or (.tool != "" and .tool != $fp)))'
# the main thread's prompts close.
MAIN_DONE='$open | map(select(.by != ""))'

# The core's write_state with this adapter's variables for its expressions:
# set_state <state> [open-expr] [guard] [bg]; what is left out is the core's
# default.
set_state() {
  write_state "$1" "${2-}" "${3-}" "${4-}" \
    --arg fp "$FP" --arg me "$ME" --argjson handed "$HANDED"
}

# The event: agent_event <subcommand>
agent_event() {
  local tool_guard listed keep=false
  case "$1" in
  running)
    # Claude Code's own agents only act on a session that is at work already.
    tool_guard=true
    is_internal && tool_guard=$BUSY
    case $EVENT in
    PostCompact)
      # After an auto-compact the agent carries on with the turn; after a
      # manual /compact it sits at the prompt with nothing pending: a clear.
      if [ "$P_TRIGGER" != "auto" ]; then
        clear_record
        return 0
      fi
      set_state running
      ;;
    PreToolUse)
      if ! is_sub && { [ "$P_TOOL" = AskUserQuestion ] || [ "$P_TOOL" = ExitPlanMode ]; }; then
        # Claude's own question / plan approval: a prompt is open from now on.
        fingerprint
        set_state input "($MOVES_ON) as \$open | $ASKS"
      else
        set_state running "$MOVES_ON" "$tool_guard"
      fi
      ;;
    PostToolUse | PostToolUseFailure)
      fingerprint
      set_state running "$FINISHED" "$tool_guard"
      ;;
    *)
      # UserPromptSubmit and anything else wired to "running". A hand-back
      # names the tasks that stopped; their dialogs went with them.
      if is_handback; then
        { HANDED=$(jq -c '[.prompt // "" | tostring | scan("<task-id>([^<]*)</task-id>")[0]]'); } <<<"$payload" 2>/dev/null
        [ -n "$HANDED" ] || HANDED='[]'
        set_state running '$open | map(select(.by | IN($handed[]) | not))'
      else
        set_state running '[]'
      fi
      ;;
    esac
    ;;
  input)
    if [ "$EVENT" = PermissionRequest ] || [ -z "$P_NTYPE" ]; then
      # The immediate signal: the caller's dialog for this tool is opening.
      fingerprint
      set_state input "$ASKS"
    elif [ "$P_NTYPE" = idle_prompt ]; then
      # 60 s of silence after a turn that ended without Stop (Esc, plain deny):
      # the main thread's prompt is gone. Background tasks still running (bg)
      # keep the session working; an agent's prompt stays open.
      set_state done "$MAIN_DONE" "$NOT_FRESH and $BUSY and ((\$r.bg // []) | length) == 0"
    elif [[ $P_NTYPE != *[[:space:]]* && " $WANTED_NOTIFICATIONS " == *" $P_NTYPE "* ]]; then
      # Belt and braces: settings.json already carries a matcher, but filtering
      # here too (one exact word, never a pattern) means a matcher
      # that changes shape cannot start false-alerting.
      # These notifications are sent >= 6 s after the dialog opened and are
      # fire-and-forget, so one landing on a fresh record is late news about a
      # prompt that was just answered. They name neither owner nor tool, so
      # they add a prompt only when none is open (an elicitation dialog has no
      # PermissionRequest).
      set_state input 'if ($open | length) > 0 then $open else [{by: "", tool: "", at: $at}] end' "$NOT_FRESH"
    fi
    ;;
  done)
    # Stop fires on the auto-compact boundary too. That continuation is not a
    # finished turn, and nothing would clear the badge it left behind.
    [ "$P_STOP_ACTIVE" = "true" ] && return 0
    # The turn is over, but what it started in the background may still run:
    # background_tasks lists running subagents and background shells. While
    # any runs the session is working. Each that ends on its own hands back a
    # turn whose Stop carries the new list (a shell stopped from /tasks does
    # not; it stays listed in bg until the next Stop). The main thread's
    # prompts ended with its turn; an agent's prompt stays open while that
    # agent is listed.
    listed='$open | map(select(.by != "" and (.by | IN($bg[]))))'
    if [ "$P_BG" = '[]' ]; then
      set_state done "$listed" true '[]'
    else
      set_state running "$listed" true "$P_BG"
    fi
    ;;
  error)
    # A failed turn ends the main thread's prompts, not an agent's.
    set_state error "$MAIN_DONE"
    ;;
  clear)
    # SessionEnd. /clear (reason "clear") carries running background tasks
    # over into the new session id: a record with tasks in bg stays until the
    # new session's first write replaces it (same pid, see the core's
    # write_state).
    [ "$EVENT" = SessionEnd ] && [ "$P_REASON" = clear ] && keep=true
    clear_record "$keep"
    ;;
  esac
}
