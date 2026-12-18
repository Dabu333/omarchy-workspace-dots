# shellcheck shell=bash disable=SC2034,SC2154  # a sourced adapter: the helper reads SID, EVENT and CHILD, and sets payload and US
# lib/agents/antigravity.sh — the Antigravity CLI adapter of omarchy-agent-alert.
# Sourced by the helper for `--agent antigravity`. It reads Antigravity's
# hook payload and turns each event into the core's input (docs/design.md,
# "Agents and adapters"): agent_read sets SID, EVENT and CHILD, agent_event
# decides what the record becomes and hands that to the core's write_state.
#
# Driven by the hooks under the "ai-dots" key of Antigravity's hooks.json
# (hooks/antigravity-hooks.json). The subcommand names the state,
# hookEventName the event; a pair that is not in this table writes nothing:
#
#   running   PreInvocation (wired), PreToolUse, PostToolUse
#   done      Stop
#
# Rules, from a capture of Antigravity CLI 1.5.32 (tests/fixtures/antigravity/).
#
# The record is the root conversation's: SID is rootConversationId. A
# sub-agent runs in a conversation of its own (conversationId !=
# rootConversationId) and fires the same events; it is the core's CHILD, so
# its events never create a record and keep the parent's place.
#
#   PreInvocation, PreToolUse, PostToolUse -> running
#   Stop -> done, only the root's and only with fullyIdle true. The root's
#           Stop with fullyIdle false comes while a sub-agent or a background
#           command still runs, and a second Stop follows when that ends; a
#           sub-agent's Stop says fullyIdle true while its parent works on.
#           Both write nothing: the record stays running.
#
# Known limits. Esc fired no event (no Stop, no PostInvocation): the dot stays
# white until the next prompt's Stop, or until the core's pruning. No event
# fires for a permission prompt or a question: never input. No session-end
# event: never clear; the core's pruning removes a record whose process has
# gone. Failed turns (terminationReason ERROR) were not captured: never error.

# Read the payload: SID and EVENT for the core, CHILD for a sub-agent's event,
# IDLE ("1" for fullyIdle true) for Stop. One jq run; the fields are joined
# with the unit separator and split by mapfile (lib/agents/claude.sh says why
# not by pattern removal). A payload without conversationId is the root's.
IDLE=""
agent_read() {
  { fields=$(jq -j 'def f($k): .[$k] // "" | tostring | gsub("\u001f"; "");
    f("rootConversationId") as $root | (f("conversationId") | if . == "" then $root else . end) as $me
    | $root, "\u001f", f("hookEventName"), "\u001f", (if $me == $root then "" else $me end), "\u001f",
      (if .fullyIdle == true then "1" else "" end)'); } <<<"$payload" 2>/dev/null
  mapfile -t -d "$US" P <<<"$fields"
  P[-1]=${P[-1]%$'\n'}
  SID=${P[0]-} EVENT=${P[1]-} CHILD=${P[2]-} IDLE=${P[3]-}
}

# The event: agent_event <subcommand>
agent_event() {
  case $1:$EVENT in
  running:PreInvocation | running:PreToolUse | running:PostToolUse)
    write_state running
    ;;
  done:Stop)
    [ -z "$IDLE" ] || [ -n "$CHILD" ] || write_state done
    ;;
  esac
}
