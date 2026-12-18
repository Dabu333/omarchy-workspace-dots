# shellcheck shell=bash disable=SC2034,SC2154  # a sourced adapter: the helper reads SID and EVENT, and sets payload and US
# lib/agents/grok.sh — the Grok Build adapter of omarchy-agent-alert.
# Sourced by the helper for `--agent grok`. It reads Grok Build's hook
# payload and turns each event into the core's input (docs/design.md,
# "Agents and adapters"): agent_read sets SID and EVENT, agent_event decides
# what the record becomes and hands that to the core's write_state /
# clear_record.
#
# Driven by our own hooks file, hooks/grok/hooks/ai-dots.json, installed as
# ~/.grok/hooks/ai-dots.json. The subcommand names the state,
# hook_event_name the event; a pair that is not in this table writes
# nothing:
#
#   running   UserPromptSubmit, PreToolUse, PostToolUse
#   input     Notification
#   done      Stop
#   clear     StopCancelled, SessionEnd
#
# Rules, from two captures of Grok Build 2.0.21 (tests/fixtures/grok/):
#
#   UserPromptSubmit,  -> running; closes the prompt (an allowed tool's
#   PreToolUse,           PostToolUse is the only sign of the allow)
#   PostToolUse
#   Notification       -> notification_type permission_prompt: input, one
#                         prompt; any other type writes nothing
#   Stop               -> reason end_turn: done. reason shutdown (on exit)
#                         writes nothing: it runs at the same time as
#                         SessionEnd and would bring the record back after
#                         the clear
#   StopCancelled      -> clear, no sound: the turn ended without a result.
#                         Fires instead of Stop on Ctrl+C (user_interrupt)
#                         and on a denied prompt (permission_rejected, 76 ms
#                         after PermissionDenied, which is not wired)
#   SessionEnd         -> clear
#
# The event's name is hook_event_name (PascalCase); Grok's own hookEventName
# is snake_case and not read. A subagent runs in the same Grok process under
# a session id of its own, and every payload about it carries subagentType:
# its events, and the parent's SubagentStart, write nothing (the parent's
# record would otherwise be dropped as another session of the process).
#
# Known limits. An allowed tool that runs long keeps the dot yellow until
# it ends (no event marks the allow). Grok's questions to the user were
# plain text in the captures: no event, so no yellow.

# Read the payload: SID and EVENT for the core, P_SUB, P_NTYPE and P_REASON
# for the rules. One jq run; the fields are joined with the unit separator
# and split by mapfile (lib/agents/claude.sh says why not by pattern
# removal). P_NTYPE takes Grok's camelCase field when the alias is missing.
agent_read() {
  { fields=$(jq -j 'def f($k): .[$k] // "" | tostring | gsub("\u001f"; "");
    f("session_id"), "\u001f", f("hook_event_name"), "\u001f", (if .subagentType == null then "" else "sub" end), "\u001f",
    (.notification_type // .notificationType // "" | tostring | gsub("\u001f"; "")), "\u001f", f("reason")'); } \
    <<<"$payload" 2>/dev/null
  mapfile -t -d "$US" P <<<"$fields"
  P[-1]=${P[-1]%$'\n'}
  SID=${P[0]-} EVENT=${P[1]-} P_SUB=${P[2]-} P_NTYPE=${P[3]-} P_REASON=${P[4]-}
}

# The open-expr of a permission prompt: one, the first one kept, so a
# repeated Notification changes nothing.
PROMPT='if $open == [] then [{by: "", tool: "?", at: $at}] else $open end'

# The event: agent_event <subcommand>
agent_event() {
  [ -z "$P_SUB" ] || return 0
  case $1:$EVENT in
  running:UserPromptSubmit | running:PreToolUse | running:PostToolUse)
    write_state running '[]'
    ;;
  input:Notification)
    [ "$P_NTYPE" = permission_prompt ] || return 0
    write_state input "$PROMPT"
    ;;
  done:Stop)
    [ "$P_REASON" = end_turn ] || return 0
    write_state done '[]'
    ;;
  clear:StopCancelled | clear:SessionEnd)
    clear_record
    ;;
  esac
}
