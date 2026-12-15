# shellcheck shell=bash disable=SC2034,SC2154  # a sourced adapter: the helper reads AGENT_COMM, SID and EVENT, and sets payload and US
# lib/agents/codex.sh — the Codex adapter of omarchy-agent-alert.
# Sourced by the helper for `--agent codex`. It reads Codex's hook payload
# and turns each event into the core's input (docs/design.md, "Agents and
# adapters"): agent_read sets SID and EVENT, agent_event decides what the
# record becomes and hands that to the core's write_state / clear_record.
#
# Driven by Codex hooks (hooks/codex-hooks.json). The subcommand names the
# state, hook_event_name the event; a pair that is not in this table writes
# nothing:
#
#   running   UserPromptSubmit, PreToolUse, PostToolUse, SubagentStart
#   input     PermissionRequest
#   done      Stop, Interrupt, SubagentStop
#   clear     SessionEnd
#
# Rules, from a capture of Codex 0.175.0 (tests/fixtures/codex/) and its
# source at that tag. "me" is the payload's agent_id: a subagent's thread,
# "" for the main thread. A subagent's events carry the main session's id.
#
# Who works. Codex's payloads name one thread at a time and no Stop lists
# what still runs, so the record's "bg" holds who is at work: "" while the
# main thread's turn is on, and the id of every running subagent. The core
# writes "done" as "running" while that list names anyone, so the dot turns
# green when the last of them has stopped, whichever that is.
#
#   UserPromptSubmit   -> closes every prompt; only the main thread works
#                         (see "No end event" below); running
#   PreToolUse         -> me works; closes me's question, and me's approval
#                         prompts opened >= 2 s ago (a decline that lets the
#                         turn go on fires no hook; calls of one batch start
#                         together, so a younger prompt is a sibling's);
#                         running. The main thread's request_user_input
#                         opens a question instead: input
#   PostToolUse        -> me works; closes me's question and me's prompt with
#                         this fingerprint; running
#   SubagentStart      -> me works; running
#   PermissionRequest  -> me works; opens a prompt for me and the
#                         fingerprint; input
#   Stop, Interrupt    -> the main thread stops working; its prompts close,
#                         and those of subagents that are not at work; done
#   SubagentStop       -> me stops working; its prompts close; done. Only on
#                         a session that has a record
#   SessionEnd         -> clear
#
# A prompt is an entry of "open", {by, tool, at}. PermissionRequest carries
# no tool_use_id, so an approval prompt's "tool" is a fingerprint,
# sha1(tool_name, tool_input) cut to 16 hex characters, taken without the
# "description" Codex adds to tool_input in PermissionRequest only. A
# question's "tool" is "?". request_user_input runs alone in its thread, so
# the thread's next event of any kind means the question is over.
#
# Known limits. Outside plan mode Codex refuses request_user_input after its
# PreToolUse, and the payload does not say which mode is on: the dot is
# yellow until the thread's next event. Codex reports no failed turn: never
# the error state.
# No end event: a subagent that fails, is interrupted or is closed
# (close_agent) fires no SubagentStop, and Interrupt fires for the main
# thread only. Such a subagent stays listed until the user's next prompt,
# which starts the list afresh; a subagent still at work then is listed
# again by its next tool event.

# The process the session lives in: liveness pruning checks the first
# ancestor of the hook with this name.
AGENT_COMM=codex

# FP: the fingerprint of the tool call (see header). sha1sum is a process,
# so only the events whose open-expr reads $fp call this.
FP=""
fingerprint() {
  [ -n "$P_CALL" ] || return 0
  { FP=$(sha1sum); } <<<"$P_CALL"
  FP=${FP:0:16}
}

# Read the payload: SID and EVENT for the core, ME, P_TOOL and P_CALL for
# the rules. One jq run; the fields are joined with the unit separator and
# split by mapfile (lib/agents/claude.sh says why not by pattern removal).
# P_CALL is the fingerprint's input as compact JSON, "" without a tool.
ME=""
agent_read() {
  { fields=$(jq -c -j 'def f($k): .[$k] // "" | tostring | gsub("\u001f"; "");
    f("session_id"), "\u001f", f("hook_event_name"), "\u001f", f("agent_id"), "\u001f", f("tool_name"), "\u001f",
    ((select(.tool_name != null)
      | [.tool_name, (if (.tool_input | type) == "object" then .tool_input | del(.description) else .tool_input end)]) // "")'); } \
    <<<"$payload" 2>/dev/null
  mapfile -t -d "$US" P <<<"$fields"
  P[-1]=${P[-1]%$'\n'}
  SID=${P[0]-} EVENT=${P[1]-} ME=${P[2]-} P_TOOL=${P[3]-} P_CALL=${P[4]-}
}

# jq fragments. Bg-exprs: me is at work; me has stopped.
WORKS='$tasks + [$me] | unique'
STOPPED='$tasks - [$me]'
# Open-exprs: me starts a tool (its question is over, and its approval
# prompts of 2 s and more);
MOVES_ON='$open | map(select(.by != $me or (.tool != "?" and ($at - .at) < 2)))'
# me's tool finished (its question, its prompt for this call);
FINISHED='$open | map(select(.by != $me or (.tool != "?" and .tool != $fp)))'
# the main thread asks its question (nothing else of its own is open then);
QUESTION='$open | map(select(.by != "")) + [{by: "", tool: "?", at: $at}]'
# me's approval prompt for this call opens (a repeat keeps the first);
ASKS='$open + [{by: $me, tool: $fp, at: $at}] | unique_by([.by, .tool])'
# the main thread's turn is over: what stays open is a working subagent's;
TURN_OVER='$open | map(select(.by != "" and (.by | IN($tasks[]))))'
# me, a subagent, has stopped.
GONE='$open | map(select(.by != $me))'

# The core's write_state with this adapter's variables:
# set_state <state> <open-expr> <guard> <bg-expr>
set_state() {
  write_state "$1" "$2" "$3" null "$4" --arg fp "$FP" --arg me "$ME"
}

# The event: agent_event <subcommand>
agent_event() {
  case $1:$EVENT in
  running:UserPromptSubmit)
    ME=""
    set_state running '[]' true '[""]'
    ;;
  running:PreToolUse)
    if [ -z "$ME" ] && [ "$P_TOOL" = request_user_input ]; then
      set_state input "$QUESTION" true "$WORKS"
    else
      set_state running "$MOVES_ON" true "$WORKS"
    fi
    ;;
  running:PostToolUse)
    fingerprint
    set_state running "$FINISHED" true "$WORKS"
    ;;
  running:SubagentStart)
    [ -z "$ME" ] || set_state running '$open' true "$WORKS"
    ;;
  input:PermissionRequest)
    fingerprint
    set_state input "$ASKS" true "$WORKS"
    ;;
  done:Stop | done:Interrupt)
    # Neither names a thread: Codex fires them for the main thread only.
    ME=""
    set_state done "$TURN_OVER" true "$STOPPED"
    ;;
  done:SubagentStop)
    [ -z "$ME" ] || set_state done "$GONE" '$r != null' "$STOPPED"
    ;;
  clear:SessionEnd)
    clear_record
    ;;
  esac
}
