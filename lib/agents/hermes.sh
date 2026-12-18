# shellcheck shell=bash disable=SC2034,SC2154  # a sourced adapter: the helper reads SID, EVENT and AGENT_CHILDREN, and sets payload and US
# lib/agents/hermes.sh — the Hermes adapter of omarchy-agent-alert.
# Sourced by the helper for `--agent hermes`. It reads Hermes's shell-hook
# payload and turns each event into the core's input (docs/design.md,
# "Agents and adapters"): agent_read sets SID and EVENT, agent_event decides
# what the record becomes and hands that to the core's write_state /
# clear_record.
#
# Driven by Hermes shell hooks (hooks/hermes-hooks.yaml). The subcommand
# names the state, hook_event_name the event; a pair that is not in this
# table writes nothing:
#
#   running   on_session_start, pre_llm_call, post_tool_call,
#             post_approval_response, subagent_start
#   input     pre_approval_request, pre_tool_call (the clarify tool's)
#   done      on_session_end, subagent_stop
#   clear     on_session_finalize
#
# Rules, from three captures of Hermes Agent v0.21.1 (tests/fixtures/hermes/).
# The fields read are session_id, hook_event_name, tool_name and, in
# "extra", platform, surface, interrupted, failed and child_session_id. "me"
# is the payload's session_id.
#
# Subagents. A subagent of delegate_task is a session of its own in the same
# process: its events come under its own session id, with no link to the
# parent but subagent_start and subagent_stop, which come under the parent's
# id and name the child (child_session_id). AGENT_CHILDREN=bg: a child's id
# goes into the parent record's "bg", and the core hands the child's events
# to that record (docs/design.md). A child's on_session_start, pre_llm_call
# and on_session_end carry platform "subagent".
#
# Who works. The record's "bg" holds "" while the main session's turn is on,
# and the id of every running subagent. The core writes "done" as "running"
# while that list names anyone, so the dot turns green when the last of
# them has stopped, whichever that is.
#
#   on_session_start,  -> the main session's turn is on; its own prompts
#   pre_llm_call          close; running. The only events that may create a
#                         record. A child's (platform "subagent"): nothing,
#                         its subagent_start listed it
#   pre_tool_call      (tool_name "clarify": Hermes asks the user a
#                         question) -> opens a question for me; input. Any
#                         other tool: nothing. The wiring's matcher keeps
#                         Hermes from starting the helper for another tool
#                         at all; the name is tested here as well, so a
#                         block that lost its matcher turns no tool yellow
#   post_tool_call     -> running; the clarify tool's closes me's question
#                         (it also comes when Ctrl+C ends the question). No
#                         other tool's closes a prompt
#   pre_approval_request  (surface not "smart") -> opens an approval for me;
#                         input. Surface "smart": Hermes's own model answers
#                         it (in under a second): nothing
#   post_approval_response (surface not "smart") -> me's approval closes;
#                         running
#   on_session_end     -> once per turn, despite its name. interrupted
#                         (Ctrl+C; completed is true beside it when the
#                         model was answering, false when a question was
#                         open, so interrupted is tested first): clear,
#                         without a sound; a child's takes the child out of
#                         "bg" as its subagent_stop does. Else a child's:
#                         nothing, its subagent_stop follows. Else failed:
#                         error, done otherwise; the main session stops
#                         working and its prompts close
#   subagent_start     -> the child works; running
#   subagent_stop      -> the child stops working, its prompts close; done
#   on_session_finalize -> clear
#
# Only an event a child cannot fire may create a record (the core cannot
# tell a child's event that comes before its subagent_start, or after its
# subagent_stop, from a new session of the same process, which would drop
# the parent): the main session's on_session_start and pre_llm_call. Every
# other write passes the guard $r != null.
#
# A prompt is an entry of "open", {by, tool, at}; "tool" is its kind,
# "approval" or "clarify" (the adapter's own two words, never a payload's
# text). Hermes asks one approval at a time per session and runs clarify
# alone, so a session has at most one prompt of a kind: its
# post_approval_response closes its approval, its post_tool_call of clarify
# its question, and neither closes the other.
#
# Known limits. Hermes gives the session a new id when it compresses the
# context, with no event for the switch (not observed: which event of the
# new id comes first is unknown). The new id's events find no record and
# write nothing until the main session's next on_session_start or
# pre_llm_call, which makes a record and drops the old one; the turn that
# was compressed ends white. A subagent that ends without subagent_stop and
# without an interrupted on_session_end stays listed, and the dot white,
# until the main session's interrupted turn or its on_session_finalize.
AGENT_CHILDREN="bg"

# Read the payload: SID and EVENT for the core, ME, P_PLATFORM, P_SURFACE,
# P_INTERRUPTED, P_FAILED, P_CHILD and P_TOOL for the rules. One jq run; the
# fields are joined with the unit separator and split by mapfile
# (lib/agents/claude.sh says why not by pattern removal). A false boolean
# reads as "".
ME=""
agent_read() {
  { fields=$(jq -j 'def f($k): .[$k] // "" | tostring | gsub("\u001f"; "");
    ((.extra | objects) // {}) as $x
    | f("session_id"), "\u001f", f("hook_event_name"), "\u001f", ($x | f("platform")), "\u001f",
      ($x | f("surface")), "\u001f", ($x | f("interrupted")), "\u001f", ($x | f("failed")), "\u001f",
      ($x | f("child_session_id")), "\u001f", f("tool_name")'); } <<<"$payload" 2>/dev/null
  mapfile -t -d "$US" P <<<"$fields"
  P[-1]=${P[-1]%$'\n'}
  SID=${P[0]-} EVENT=${P[1]-} P_PLATFORM=${P[2]-} P_SURFACE=${P[3]-} P_INTERRUPTED=${P[4]-} P_FAILED=${P[5]-} P_CHILD=${P[6]-} P_TOOL=${P[7]-}
  ME=$SID
}

# jq fragments. Bg-exprs: the main session's turn is on; it is over; the
# child $kid works; it has stopped; the child $me has stopped.
TURN_ON='$tasks + [""] | unique'
TURN_OFF='$tasks - [""]'
KID_WORKS='$tasks + [$kid] | unique'
KID_STOPPED='$tasks - [$kid]'
ME_STOPPED='$tasks - [$me]'
# Open-exprs: me's prompts close; me's prompt of the kind $kind opens (a
# repeat keeps the first); it closes; only the prompts of children still at
# work stay.
MINE_CLOSE='$open | map(select(.by != $me))'
ASKS='$open + [{by: $me, tool: $kind, at: $at}] | unique_by([.by, .tool])'
ANSWERED='$open | map(select(.by != $me or .tool != $kind))'
KIDS_ONLY='$open | map(select(.by | IN($tasks[])))'

# The core's write_state with this adapter's variables:
# set_state <state> <open-expr> <guard> <bg-expr> [approval|clarify]
set_state() {
  write_state "$1" "$2" "$3" null "$4" --arg me "$ME" --arg kid "$P_CHILD" --arg kind "${5-}"
}

# The event: agent_event <subcommand>
agent_event() {
  case $1:$EVENT in
  running:on_session_start | running:pre_llm_call)
    [ "$P_PLATFORM" = subagent ] || set_state running "$KIDS_ONLY" true "$TURN_ON"
    ;;
  input:pre_tool_call)
    [ "$P_TOOL" != clarify ] || set_state input "$ASKS" '$r != null' '$tasks' clarify
    ;;
  running:post_tool_call)
    if [ "$P_TOOL" = clarify ]; then
      set_state running "$ANSWERED" '$r != null' '$tasks' clarify
    else
      set_state running '$open' '$r != null' '$tasks'
    fi
    ;;
  input:pre_approval_request)
    [ "$P_SURFACE" = smart ] || set_state input "$ASKS" '$r != null' '$tasks' approval
    ;;
  running:post_approval_response)
    [ "$P_SURFACE" = smart ] || set_state running "$ANSWERED" '$r != null' '$tasks' approval
    ;;
  done:on_session_end)
    # interrupted before completed: Ctrl+C can set both
    if [ "$P_INTERRUPTED" = true ] && [ "$P_PLATFORM" = subagent ]; then
      set_state done "$MINE_CLOSE" '$r != null' "$ME_STOPPED"
    elif [ "$P_INTERRUPTED" = true ]; then
      clear_record
    elif [ "$P_PLATFORM" != subagent ]; then
      if [ "$P_FAILED" = true ]; then
        set_state error "$KIDS_ONLY" '$r != null' "$TURN_OFF"
      else
        set_state done "$KIDS_ONLY" '$r != null' "$TURN_OFF"
      fi
    fi
    ;;
  running:subagent_start)
    valid_id "$P_CHILD" || return 0
    set_state running '$open' '$r != null' "$KID_WORKS"
    ;;
  done:subagent_stop)
    valid_id "$P_CHILD" || return 0
    ME=$P_CHILD
    set_state done "$MINE_CLOSE" '$r != null' "$KID_STOPPED"
    ;;
  clear:on_session_finalize)
    clear_record
    ;;
  esac
}
