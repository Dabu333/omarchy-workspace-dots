#!/bin/bash
# The Hermes adapter (lib/agents/hermes.sh) and its wiring (hooks/hermes-hooks.yaml).
#
#   tests/hermes.sh                 all three parts
#   tests/hermes.sh <trace.jsonl>   one trace, with its full timeline
#
# 1. The wiring is frozen. Hermes runs a shell hook only once the user has
#    allowed it, and remembers the answer per exact pair of event and
#    command string. Any change to a command makes every user allow it
#    again, so the pairs of the repo's block must equal the ones written
#    down here.
# 2. Recorded traces of real Hermes sessions (tests/fixtures/hermes/)
#    replayed through the helper as wired, with these invariants checked
#    after every event:
#      A  no stale yellow    B  not finished while a subagent runs
#      C  no lost yellow     D  not white while nothing runs
#      E  one record per Hermes process
#    Ground truth: the main session works from its on_session_start or
#    pre_llm_call (platform not "subagent") until its on_session_end; a
#    subagent runs from subagent_start until subagent_stop; an approval
#    prompt (pre_approval_request, surface not "smart") is pending until the
#    same session's post_approval_response or the end of its turn; a
#    clarify question from its pre_tool_call until the same session's
#    post_tool_call of clarify or the end of its turn. An interrupted turn
#    (interrupted: true) ends everything: the dot goes.
# 3. Crafted payloads for what no trace holds.
#
#   WSDOTS_HELPER   helper under test (default: the checkout's)
set -u
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
need jq
[ -x "$WSDOTS_HELPER" ] || fail "helper not found: $WSDOTS_HELPER"
REPO=${WSDOTS_REPO:-$(cd "$WSDOTS_TESTS_DIR/.." && pwd)}
HELPER=$WSDOTS_HELPER
WIRING=$REPO/hooks/hermes-hooks.yaml
[ -f "$WIRING" ] || fail "no wiring: $WIRING"

W=$(mktemp -d "${TMPDIR:-/tmp}/wsdots-hermes.XXXXXX")
trap 'rm -rf "$W"' EXIT
STATE="$W/state/omarchy/agent-alerts.json"

# The block's entries, one line each: <event> <command>. The block is
# written by hand in one fixed layout (two-space event keys, "- command:"
# with the command in double quotes, then "timeout:", with "matcher:"
# between the two where an entry has one); tests/adapters.sh reads it the
# same way.
entries() {
  sed -nE -e 's/^  ([a-z_]+):[[:space:]]*$/E \1/p' -e 's/^    - command: "([^"]*)"[[:space:]]*$/C \1/p' "$WIRING" |
    awk '$1 == "E" { e = $2; next } { sub(/^C /, ""); print e " " $0 }'
}
# The entries that Hermes runs only for one tool, one line each: <event>
# <matcher>.
matchers() {
  sed -nE -e 's/^  ([a-z_]+):[[:space:]]*$/E \1/p' -e 's/^      matcher: (.*)$/M \1/p' "$WIRING" |
    awk '$1 == "E" { e = $2; next } { print e " " $2 }'
}
# The subcommands the wiring runs for event $1, one line each.
subs_of() {
  entries | awk -v e="$1" '$1 == e { sub(/^.*omarchy-agent-alert /, ""); print }'
}

# --- 1. the wiring is frozen ----------------------------------------------------
# shellcheck disable=SC2088 # the wiring's literal text: Hermes expands the tilde
CMD='~/.config/omarchy/plugins/dabu333.workspace-dots/bin/omarchy-agent-alert --agent hermes'
FROZEN="on_session_start $CMD running
pre_llm_call $CMD running
pre_tool_call $CMD input
post_tool_call $CMD running
pre_approval_request $CMD input
post_approval_response $CMD running
on_session_end $CMD done
subagent_start $CMD running
subagent_stop $CMD done
on_session_finalize $CMD clear"
[ "$(entries)" = "$FROZEN" ] || fail "hooks/hermes-hooks.yaml is not the frozen list of (event, command) pairs:
$(diff <(echo "$FROZEN") <(entries))"
[ "$(head -1 "$WIRING")" = "hooks:" ] || fail "the block does not start with its hooks key"
[ "$(grep -c '^      timeout: 10$' "$WIRING")" = 10 ] || fail "not every entry has timeout: 10"
LAYOUT='^(hooks:|  [a-z_]+:|    - command: "[^"]*"|      matcher: clarify|      timeout: 10)$'
[ "$(grep -vcE "$LAYOUT" "$WIRING")" = 0 ] ||
  fail "the block holds a line outside its fixed layout: $(grep -vnE "$LAYOUT" "$WIRING")"
ok "the ten Hermes hook entries are the frozen (event, command) pairs (no new consent on update)"

# pre_tool_call is the event whose hook can block a tool call, and it fires
# before every tool: Hermes starts our command for the clarify tool alone
# (its matcher is a regex that must match the whole tool name; a plain word
# is that word). No other entry is narrowed.
[ "$(matchers)" = "pre_tool_call clarify" ] ||
  fail "the matchers of the block are not exactly 'pre_tool_call clarify': $(matchers)"
[ "$(grep -A1 -- '--agent hermes input"$' "$WIRING" | grep -c '^      matcher: clarify$')" = 1 ] ||
  fail "the matcher does not follow its command"
declare -A MATCHER=([pre_tool_call]=clarify)
ok "pre_tool_call is wired for the clarify tool alone (matcher: clarify)"

# --- 2. one trace -------------------------------------------------------------
replay() {
  local cap=$1 quiet=$2 line t_ns sec t0="" t=0 ev payload sid tool platform surface intr kid sub ran
  local state nrec np na tags subs n=0 viol=0 main_busy=0
  local -A pending=() kids=()
  rm -rf "$W/state"
  while IFS= read -r line; do
    t_ns=$(jq -r '.t_ns' <<<"$line")
    sec=$((t_ns / 1000000000))
    [ -n "$t0" ] || t0=$sec
    t=$((sec - t0))
    payload=$(jq -c '.payload' <<<"$line")
    IFS=$'\t' read -r ev sid tool platform surface intr kid < <(jq -r '[.hook_event_name, .session_id, (.tool_name // "-"),
      (.extra.platform // "-"), (.extra.surface // "-"), (.extra.interrupted // false), (.extra.child_session_id // "-")] | @tsv' <<<"$payload")
    ran=""
    # as Hermes does: an entry with a matcher runs for that tool alone
    subs=$(subs_of "$ev")
    [ -z "${MATCHER[$ev]-}" ] || [ "$tool" = "${MATCHER[$ev]}" ] || subs=""
    while IFS= read -r sub; do
      [ -n "$sub" ] || continue
      # shellcheck disable=SC2086 # the subcommand's words
      printf '%s' "$payload" | AGENT_ALERT_NOW=$sec XDG_STATE_HOME="$W/state" \
        AGENT_ALERT_CLIENT_MAP="$$ 2 abc" AGENT_ALERT_AGENT_PID=$$ "$HELPER" $sub
      ran=${sub##* }
    done <<<"$subs"

    # ground truth
    case $ev in
    on_session_start | pre_llm_call) [ "$platform" = subagent ] || main_busy=1 ;;
    pre_approval_request) [ "$surface" = smart ] || pending[$sid/approval]=1 ;;
    post_approval_response) unset "pending[$sid/approval]" ;;
    pre_tool_call) [ "$tool" != clarify ] || pending[$sid/clarify]=1 ;;
    post_tool_call) [ "$tool" != clarify ] || unset "pending[$sid/clarify]" ;;
    subagent_start) kids[$kid]=1 ;;
    subagent_stop) unset "kids[$kid]" "pending[$kid/approval]" "pending[$kid/clarify]" ;;
    on_session_end)
      unset "pending[$sid/approval]" "pending[$sid/clarify]"
      if [ "$intr" = true ] && [ -z "${kids[$sid]-}" ]; then
        main_busy=0 pending=() kids=()
      elif [ "$intr" = true ]; then
        unset "kids[$sid]"
      elif [ "$platform" != subagent ]; then
        main_busy=0
      fi
      ;;
    on_session_finalize) main_busy=0 pending=() kids=() ;;
    esac
    n=$((n + 1))

    state=$(jq -r '[.sessions[]][0].state // "none"' "$STATE" 2>/dev/null) || state=none
    nrec=$(jq '.sessions | length' "$STATE" 2>/dev/null) || nrec=0
    np=${#pending[@]} na=${#kids[@]}
    tags=""
    [ "$np" -eq 0 ] && [ "$state" = input ] && tags+=" A:stale-yellow"
    [ "$na" -gt 0 ] && { [ "$state" = done ] || [ "$state" = none ]; } && tags+=" B:finished-while-subagent-runs"
    [ "$np" -gt 0 ] && [ "$state" != input ] && tags+=" C:prompt-pending-but-not-yellow"
    [ "$state" = running ] && [ "$main_busy" = 0 ] && [ "$na" -eq 0 ] && [ "$np" -eq 0 ] && tags+=" D:white-while-nothing-runs"
    [ "$nrec" -gt 1 ] && tags+=" E:$nrec-records-for-one-process"
    [ -z "$tags" ] || viol=1
    if [ "$quiet" != 1 ] || [ -n "$tags" ]; then
      printf '%5ss  %-22s %-14s %-7s %-9s -> %-7s pending=%s subagents=%s main=%s%s\n' "$t" "$ev" "${tool:--}" "${sid: -6}" \
        "${ran:+[$ran]}" "$state" "$np" "$na" "$([ "$main_busy" = 1 ] && echo busy || echo idle)" "${tags:+  <==$tags}"
    fi
  done < <(jq -c 'select(.payload.hook_event_name != null)' "$cap")
  REPLAYED=$n
  [ "$n" -gt 0 ] && [ "$viol" = 0 ]
}

if [ "$#" -gt 0 ]; then
  [ -r "$1" ] || fail "cannot read trace: $1"
  if replay "$1" 0; then echo "GREEN: $1 ($REPLAYED events)"; exit 0; fi
  echo "RED: $1"
  exit 1
fi

# Hermes rewrites config.yaml itself (a model switch, an MCP server added, a
# setup step, `hermes migrate xai`, a memory plugin's setup), through four
# serialisers: PyYAML with Hermes's indenting dumper, ruamel with Hermes's
# indents, ruamel with its own, PyYAML as it comes (sorted keys). All fold
# our long command lines, two set the entries flush with their event, one
# sorts the events. The layouts they give our block (tests/fixtures/hermes/
# rewritten-*.yaml, written by Hermes Agent v0.21.1's own writers; each
# writer turns each of them into one of them again) are listed under hermes
# in hooks/retired-commands.json, so the install engine (plan_yaml) still
# knows the block as ours: an install puts the current block in its place,
# an uninstall takes it out, the user's lines stay byte for byte. ruamel
# leaves blanks at the end of some lines; an editor that trims them makes
# one more layout of each such one (*-trimmed.yaml), listed as well.
BLOCK=$WIRING
mkdir "$W/tmp"
plan() { # plan install|uninstall < config.yaml
  (
    here=$REPO
    # the engine makes its plan folder under TMPDIR and removes it at exit
    export TMPDIR=$W/tmp
    # shellcheck source=../lib/install-common.sh
    . "$REPO/lib/install-common.sh" >/dev/null 2>&1
    WIRING=$BLOCK
    plan_yaml "$1" hermes
  )
}
# The block's meaning, whatever its layout: sorted lines "<event> <key>:
# <value>", quotes gone, a folded value joined to its key.
meaning() {
  sed -e 's/"//g' -e 's/[[:space:]]*$//' "$1" | awk '
    function out() { if (k != "") print e " " k ": " v; k = "" }
    { t = $0; sub(/^ *(- )?/, "", t) }
    t !~ /^[a-z_]+:( |$)/ { v = (v == "" ? t : v " " t); next }
    { out() }
    /^[a-z]/ { next }
    /^  [a-z_]+:$/ { e = t; sub(/:$/, "", e); next }
    { k = t; sub(/:.*/, "", k); v = t; sub(/^[a-z_]+: ?/, "", v) }
    END { out() }' | sort
}
WANT=$(meaning "$BLOCK")
[ "$(wc -l <<<"$WANT")" = 21 ] || fail "the wiring does not read as ten commands, ten timeouts and one matcher: $WANT"
nr=0
for f in "$WSDOTS_TESTS_DIR"/fixtures/hermes/rewritten-*.yaml; do
  [ -e "$f" ] || fail "no rewritten layouts in $WSDOTS_TESTS_DIR/fixtures/hermes"
  n=$(basename "$f")
  [ "$(meaning "$f")" = "$WANT" ] || fail "$n does not say what the wiring says"
  if grep -q '[[:space:]]$' "$f"; then
    { [ -e "${f%.yaml}-trimmed.yaml" ] && sed 's/[[:space:]]*$//' "$f" | cmp -s - "${f%.yaml}-trimmed.yaml"; } ||
      fail "$n has lines that end in blanks, and ${n%.yaml}-trimmed.yaml is not the same text without them"
  fi
  jq -e --rawfile b "$f" '.hermes | index($b) != null' "$REPO/hooks/retired-commands.json" >/dev/null ||
    fail "$n is not listed under hermes in hooks/retired-commands.json"
  { printf 'model:\n  default: m\n'; cat "$f"; printf '# a comment of Hermes\ndisplay:\n  skin: x\n'; } >"$W/rewritten"
  printf 'model:\n  default: m\n# a comment of Hermes\ndisplay:\n  skin: x\n' >"$W/users"
  plan install <"$W/rewritten" >"$W/out" 2>"$W/err" || fail "install over $n: refused: $(cat "$W/err")"
  cat "$W/users" "$BLOCK" | cmp -s - "$W/out" || fail "install over $n wrote: $(cat "$W/out")"
  plan uninstall <"$W/rewritten" >"$W/out" 2>"$W/err" || fail "uninstall over $n: refused: $(cat "$W/err")"
  cmp -s "$W/users" "$W/out" || fail "uninstall over $n left: $(cat "$W/out")"
  nr=$((nr + 1))
done
[ "$nr" -eq 13 ] || fail "expected 13 rewritten layouts, found $nr"
[ "$(jq '.hermes | length' "$REPO/hooks/retired-commands.json")" = "$nr" ] ||
  fail "hooks/retired-commands.json lists a hermes layout that is no fixture"
left=("$W/tmp"/*)
[ ! -e "${left[0]}" ] || fail "a plan left its folder behind: ${left[*]##*/}"
ok "the block as Hermes's own writers lay it out ($nr layouts) is ours: install renews it, uninstall takes it out, the user's lines stay"

# --- 2. the recorded traces -------------------------------------------------------
nf=0
for f in "$WSDOTS_TESTS_DIR"/fixtures/hermes/*.jsonl; do
  [ -e "$f" ] || fail "no traces in $WSDOTS_TESTS_DIR/fixtures/hermes"
  out=$(replay "$f" 1) || { printf '%s\n' "$out"; fail "hermes/$(basename "$f") breaks an invariant (above), or holds no event"; }
  ok "hermes/$(basename "$f"): replayed $(jq -c 'select(.payload.hook_event_name != null)' "$f" | wc -l) events, A/B/C/D/E hold"
  nf=$((nf + 1))
done

# --- 3. crafted payloads ----------------------------------------------------------
S=20261218_120000_aaaaaa
K1=20261218_120001_bbbbbb
K2=20261218_120002_cccccc
SND_LOG="$W/player.log"
SND_PLAYER="$W/players/paplay" # a stub paplay, first on PATH: the first player the helper tries
mkdir -p "$W/players"
printf '#!/bin/bash\nprintf "%%s\\n" "${1##*/}" >>%q\n' "$SND_LOG" >"$SND_PLAYER"
chmod +x "$SND_PLAYER"
# hook <second> <subcommand> <payload>: one hook call of one Hermes process,
# with the sound on and the fake player
hook() {
  printf '%s' "$3" | AGENT_ALERT_NOW=$1 XDG_STATE_HOME="$W/state" AGENT_ALERT_SOUND='' \
    PATH="$W/players:$PATH" AGENT_ALERT_SOUND_DIR="$REPO/assets/sounds" \
    AGENT_ALERT_CLIENT_MAP="$$ 2 abc" AGENT_ALERT_AGENT_PID=$$ "$HELPER" --agent hermes "$2"
}
# ev <session id> <event> [extra JSON] [top-level JSON]: a payload as Hermes sends it
ev() {
  jq -nc --arg s "$1" --arg e "$2" --argjson x "${3:-{\}}" --argjson top "${4:-{\}}" \
    '{hook_event_name: $e, session_id: $s, tool_name: null, tool_input: null, extra: ({telemetry_schema_version: "hermes.observer.v1"} + $x)} + $top'
}
MAIN='{"platform":"cli","model":"m"}'
CHILD='{"platform":"subagent","model":"m"}'
END='{"platform":"cli","completed":true,"failed":false,"interrupted":false,"turn_exit_reason":"text_response(finish_reason=stop)"}'
CHILD_END='{"platform":"subagent","completed":true,"failed":false,"interrupted":false}'
INTERRUPTED='{"platform":"cli","completed":true,"failed":false,"interrupted":true,"turn_exit_reason":"interrupted_during_api_call"}'
FAILED='{"platform":"cli","completed":false,"failed":true,"interrupted":false}'
ASK='{"surface":"cli"}'
ANSWER='{"surface":"cli","choice":"once"}'
SMART='{"surface":"smart"}'
SMART_ANSWER='{"surface":"smart","choice":"smart_approve","decided_by":"aux_llm"}'
TOOL='{"tool_name":"terminal","tool_input":{"command":"true"}}'
CLARIFY='{"tool_name":"clarify","tool_input":{"questions":[]}}'
# Ctrl+C on an open clarify question: interrupted, and completed false
ASKED_INTERRUPTED='{"platform":"cli","completed":false,"failed":false,"interrupted":true,"turn_exit_reason":"interrupted_by_user"}'
start() { jq -nc --arg k "$1" '{child_session_id: $k, child_subagent_id: "sa-0-1", child_role: "leaf", parent_subagent_id: null}'; }
stop() { jq -nc --arg k "$1" '{child_session_id: $k, child_role: "leaf", child_status: "completed"}'; }
rec() { jq -c --arg k "hermes:$1" '.sessions[$k] | if . == null then null else [.state, (.open | map(.by)), .bg] end' "$STATE" 2>/dev/null; }
is() { [ "$(rec "$S")" = "$1" ] || fail "$2: record is $(rec "$S"), expected $1"; }
# kinds <kinds as JSON> <what>: what the open prompts of $S's record are
kinds() {
  local got
  got=$(jq -c --arg k "hermes:$S" '.sessions[$k].open | map(.tool)' "$STATE" 2>/dev/null)
  [ "$got" = "$1" ] || fail "$2: the open prompts are $got, expected $1"
}
nothing() { [ "$(jq -c .sessions "$STATE" 2>/dev/null)" = '{}' ] || [ ! -s "$STATE" ] || fail "$1 wrote: $(cat "$STATE")"; }
heard() { # heard <file names>|"" <what>: what the player got since the last call
  local got
  [ -z "$1" ] || wait_for 5 "$2" test -s "$SND_LOG" || true
  sleep 0.3
  got=$(paste -sd' ' "$SND_LOG" 2>/dev/null)
  : >"$SND_LOG"
  [ "$got" = "$1" ] || fail "$2: expected the player to get '${1:-nothing}', got '${got:-nothing}'"
}
: >"$SND_LOG"

# a turn: white from the session's start, green with the done sound at its end
rm -rf "$W/state"
hook 100 running "$(ev "$S" on_session_start "$MAIN")"
is '["running",[],[""]]' "on_session_start"
hook 100 running "$(ev "$S" pre_llm_call "$MAIN")"
hook 101 running "$(ev "$S" post_tool_call '{}' "$TOOL")"
is '["running",[],[""]]' "a tool call"
heard "" "a running turn"
hook 102 "done" "$(ev "$S" on_session_end "$END")"
is '["done",[],[]]' "on_session_end, completed"
heard done.mp3 "the end of a turn"
ok "a turn is white from on_session_start, green with the done sound at on_session_end"

# Ctrl+C while the model answers: interrupted and completed are both true;
# interrupted wins: the dot goes, without the done sound
hook 110 running "$(ev "$S" pre_llm_call "$MAIN")"
is '["running",[],[""]]' "the next prompt"
hook 111 "done" "$(ev "$S" on_session_end "$INTERRUPTED")"
[ "$(rec "$S")" = null ] || fail "an interrupted turn left $(rec "$S")"
heard "" "an interrupted turn"
ok "a turn interrupted while the model answers (interrupted and completed true) clears the dot without a sound"

# a failed turn is red
hook 120 running "$(ev "$S" pre_llm_call "$MAIN")"
hook 121 "done" "$(ev "$S" on_session_end "$FAILED")"
is '["error",[],[]]' "on_session_end, failed"
heard done.mp3 "a failed turn"
ok "a failed turn is red"

# approvals: the smart approver's prompt writes nothing; a prompt shown to
# the user is yellow with the request sound until its answer
hook 130 running "$(ev "$S" pre_llm_call "$MAIN")"
cp "$STATE" "$W/before"
hook 131 input "$(ev "$S" pre_approval_request "$SMART")"
hook 131 running "$(ev "$S" post_approval_response "$SMART_ANSWER")"
cmp -s "$STATE" "$W/before" || fail "a smart approval wrote: $(cat "$STATE")"
heard "" "a smart approval"
hook 132 input "$(ev "$S" pre_approval_request "$ASK")"
is "[\"input\",[\"$S\"],[\"\"]]" "pre_approval_request, surface cli"
heard request.mp3 "an approval prompt"
hook 155 running "$(ev "$S" post_approval_response "$ANSWER")"
is '["running",[],[""]]' "post_approval_response"
hook 156 "done" "$(ev "$S" on_session_end "$END")"
heard done.mp3 "the end of the turn before"
ok "surface smart writes nothing; a user's approval prompt is yellow until post_approval_response"

# subagents: their ids go into bg; their events under their own session id
# reach the parent's record; green only once the last one has stopped
hook 160 running "$(ev "$S" pre_llm_call "$MAIN")"
hook 161 running "$(ev "$S" subagent_start "$(start "$K1")")"
hook 161 running "$(ev "$S" subagent_start "$(start "$K2")")"
is "[\"running\",[],[\"\",\"$K1\",\"$K2\"]]" "two subagent_start"
hook 161 running "$(ev "$K1" on_session_start "$CHILD")"
hook 161 running "$(ev "$K1" pre_llm_call "$CHILD")"
hook 162 running "$(ev "$K1" post_tool_call '{}' "$TOOL")"
[ "$(jq '.sessions | length' "$STATE")" = 1 ] || fail "a subagent's events made a record of their own: $(cat "$STATE")"
hook 163 "done" "$(ev "$S" on_session_end "$END")"
is "[\"running\",[],[\"$K1\",\"$K2\"]]" "the parent's turn ended while two subagents run"
heard "" "the parent's end while subagents run"
hook 164 input "$(ev "$K1" pre_approval_request "$ASK")"
is "[\"input\",[\"$K1\"],[\"$K1\",\"$K2\"]]" "a subagent's approval prompt"
heard request.mp3 "a subagent's approval prompt"
hook 165 "done" "$(ev "$K2" on_session_end "$CHILD_END")"
hook 165 "done" "$(ev "$S" subagent_stop "$(stop "$K2")")"
is "[\"input\",[\"$K1\"],[\"$K1\"]]" "the other subagent stopped"
hook 166 "done" "$(ev "$S" subagent_stop "$(stop "$K1")")"
is '["done",[],[]]' "the last subagent stopped, its prompt with it"
heard done.mp3 "the last subagent stopped"
ok "subagents keep the dot white and their prompts reach the parent; green when the last has stopped"

# a subagent that stops while the parent's turn goes on: still white, no
# sound; the parent turn Hermes starts by itself after a delegation batch is
# a new white
hook 170 running "$(ev "$S" pre_llm_call "$MAIN")"
hook 171 running "$(ev "$S" subagent_start "$(start "$K1")")"
hook 172 "done" "$(ev "$K1" on_session_end "$CHILD_END")"
hook 172 "done" "$(ev "$S" subagent_stop "$(stop "$K1")")"
is '["running",[],[""]]' "a subagent stopped within the parent's turn"
hook 173 "done" "$(ev "$S" on_session_end "$END")"
hook 173 running "$(ev "$S" pre_llm_call "$MAIN")"
is '["running",[],[""]]' "the turn after the delegation batch"
heard "done.mp3" "a subagent within the turn, then the turn's end"
hook 174 "done" "$(ev "$S" on_session_end "$END")"
heard done.mp3 "the end of the turn before"
ok "a subagent's stop within the turn keeps it white; the batch's own parent turn is white again"

# a subagent's Ctrl+C takes it out of bg; the record stays
hook 180 running "$(ev "$S" pre_llm_call "$MAIN")"
hook 180 running "$(ev "$S" subagent_start "$(start "$K1")")"
hook 181 "done" "$(ev "$K1" on_session_end '{"platform":"subagent","completed":true,"interrupted":true}')"
is '["running",[],[""]]' "a subagent's interrupted turn"
hook 182 clear "$(ev "$S" on_session_finalize '{"platform":"cli","reason":"shutdown"}')"
nothing "on_session_finalize"
ok "a subagent's interrupted turn leaves bg; on_session_finalize clears"

# a subagent's Ctrl+C after the parent's turn has ended: nothing works any more
hook 183 running "$(ev "$S" pre_llm_call "$MAIN")"
hook 183 running "$(ev "$S" subagent_start "$(start "$K1")")"
hook 184 "done" "$(ev "$S" on_session_end "$END")"
is "[\"running\",[],[\"$K1\"]]" "the parent's turn ended while a subagent runs"
heard "" "the parent's turn ended while a subagent runs"
hook 185 "done" "$(ev "$K1" on_session_end '{"platform":"subagent","completed":true,"interrupted":true}')"
is '["done",[],[]]' "the last subagent's interrupted turn after the parent's"
heard done.mp3 "the last subagent's interrupted turn after the parent's"
hook 186 clear "$(ev "$S" on_session_finalize '{"platform":"cli","reason":"shutdown"}')"
nothing "on_session_finalize"
ok "a subagent's interrupted turn after the parent's turn ends green"

# a prompt nobody answered closes when its session's turn ends
hook 187 running "$(ev "$S" pre_llm_call "$MAIN")"
hook 187 input "$(ev "$S" pre_approval_request "$ASK")"
is "[\"input\",[\"$S\"],[\"\"]]" "pre_approval_request before the turn's end"
heard request.mp3 "an approval prompt"
hook 188 "done" "$(ev "$S" on_session_end "$END")"
is '["done",[],[]]' "the turn's end with a prompt left open"
heard done.mp3 "the turn's end with a prompt left open"
hook 189 clear "$(ev "$S" on_session_finalize '{"platform":"cli","reason":"shutdown"}')"
nothing "on_session_finalize"
ok "the main session's unanswered prompt closes at the end of its turn"

# record creation: without the parent's record, only the parent's start or
# prompt makes one; every event a subagent can fire writes nothing. A late
# event of a stopped subagent (same process) leaves the parent alone.
rm -rf "$W/state"
hook 190 running "$(ev "$K1" on_session_start "$CHILD")"
hook 190 running "$(ev "$K1" pre_llm_call "$CHILD")"
hook 190 running "$(ev "$K1" post_tool_call '{}' "$TOOL")"
hook 190 input "$(ev "$K1" pre_approval_request "$ASK")"
hook 190 running "$(ev "$K1" post_approval_response "$ANSWER")"
hook 190 input "$(ev "$K1" pre_tool_call '{}' "$CLARIFY")"
hook 190 running "$(ev "$K1" post_tool_call '{}' "$CLARIFY")"
hook 190 "done" "$(ev "$K1" on_session_end "$CHILD_END")"
hook 190 "done" "$(ev "$K1" on_session_end "$END")"
hook 190 "done" "$(ev "$K1" on_session_end "$FAILED")"
hook 190 running "$(ev "$K1" subagent_start "$(start "$K2")")"
hook 190 "done" "$(ev "$K1" subagent_stop "$(stop "$K2")")"
nothing "an event without a record"
hook 191 running "$(ev "$S" pre_llm_call "$MAIN")"
is '["running",[],[""]]' "the parent's prompt"
hook 192 running "$(ev "$K1" post_tool_call '{}' "$TOOL")"
hook 192 input "$(ev "$K1" pre_approval_request "$ASK")"
hook 192 "done" "$(ev "$K1" on_session_end "$CHILD_END")"
is '["running",[],[""]]' "the late events of a subagent no longer listed"
[ "$(jq '.sessions | length' "$STATE")" = 1 ] || fail "a late subagent event made a record: $(cat "$STATE")"
heard "" "the late events of a subagent"
ok "only the parent's start or prompt makes a record; a subagent's event never does, nor drops the parent"

# a subagent id that is not a session id is not listed
hook 193 running "$(ev "$S" subagent_start "$(start '../x')")"
hook 193 running "$(ev "$S" subagent_start '{"child_session_id":["x"]}')"
is '["running",[],[""]]' "subagent_start with a bad child id"
ok "a child id outside [A-Za-z0-9._-]{1,128} is ignored"

# what is not wired writes nothing: pairs outside the table
rm -rf "$W/state"
hook 200 "done" "$(ev "$S" pre_llm_call "$MAIN")"
hook 200 input "$(ev "$S" on_session_start "$MAIN")"
hook 200 running "$(ev "$S" on_session_reset "$MAIN")"
hook 200 running "$(ev "$S" pre_tool_call '{}' "$TOOL")"
hook 200 running "$(ev "$S" pre_tool_call '{}' "$CLARIFY")"
hook 200 "done" "$(ev "$S" pre_tool_call '{}' "$CLARIFY")"
hook 200 input "$(ev "$S" post_tool_call '{}' "$CLARIFY")"
hook 200 error "$(ev "$S" on_session_end "$FAILED")"
hook 200 running "$(ev "$S" on_session_end "$END")"
nothing "an unwired call"
ok "a call outside the event table writes nothing"

# a clarify question: yellow with the request sound from its pre_tool_call
# until its post_tool_call, then the turn goes on
rm -rf "$W/state"
hook 210 running "$(ev "$S" pre_llm_call "$MAIN")"
hook 211 input "$(ev "$S" pre_tool_call '{}' "$CLARIFY")"
is "[\"input\",[\"$S\"],[\"\"]]" "pre_tool_call of clarify"
kinds '["clarify"]' "pre_tool_call of clarify"
heard request.mp3 "a clarify question"
cp "$STATE" "$W/before"
hook 212 input "$(ev "$S" pre_tool_call '{}' "$CLARIFY")"
cmp -s "$STATE" "$W/before" || fail "the same question again wrote: $(cat "$STATE")"
hook 230 running "$(ev "$S" post_tool_call '{}' "$CLARIFY")"
is '["running",[],[""]]' "post_tool_call of clarify"
heard "" "an answered question"
hook 231 "done" "$(ev "$S" on_session_end "$END")"
is '["done",[],[]]' "the end of the turn with the question"
heard done.mp3 "the end of the turn with the question"
ok "a clarify question is yellow with the request sound from its pre_tool_call until its post_tool_call"

# Ctrl+C on the open question: its post_tool_call, then on_session_end with
# interrupted true and completed false: the dot goes, without a sound
hook 240 running "$(ev "$S" pre_llm_call "$MAIN")"
hook 241 input "$(ev "$S" pre_tool_call '{}' "$CLARIFY")"
heard request.mp3 "a clarify question"
hook 244 running "$(ev "$S" post_tool_call '{}' "$CLARIFY")"
is '["running",[],[""]]' "post_tool_call of the interrupted question"
hook 244 "done" "$(ev "$S" on_session_end "$ASKED_INTERRUPTED")"
[ "$(rec "$S")" = null ] || fail "a turn interrupted on its question left $(rec "$S")"
heard "" "a turn interrupted on its question"
ok "Ctrl+C on an open question (interrupted true, completed false) clears the dot without a sound"

# without the matcher (a block edited by hand): pre_tool_call of any other
# tool writes nothing, and neither does a clarify event under a subcommand
# the table does not name
hook 250 running "$(ev "$S" pre_llm_call "$MAIN")"
cp "$STATE" "$W/before"
hook 251 input "$(ev "$S" pre_tool_call '{}' "$TOOL")"
hook 251 input "$(ev "$S" pre_tool_call '{}' '{"tool_name":"clarify_more"}')"
hook 251 input "$(ev "$S" pre_tool_call '{}' '{"tool_name":["clarify"]}')"
hook 251 input "$(ev "$S" pre_tool_call)"
hook 251 running "$(ev "$S" pre_tool_call '{}' "$CLARIFY")"
hook 251 "done" "$(ev "$S" pre_tool_call '{}' "$CLARIFY")"
hook 251 input "$(ev "$S" post_tool_call '{}' "$CLARIFY")"
cmp -s "$STATE" "$W/before" || fail "a pre_tool_call that is no clarify question wrote: $(cat "$STATE")"
heard "" "a pre_tool_call that is no clarify question"
ok "pre_tool_call of another tool writes nothing, also without the matcher"

# prompts close by their kind: another tool's post_tool_call closes neither
# an approval nor a question; the question's post_tool_call leaves the
# approval, the approval's answer leaves the question
hook 252 input "$(ev "$S" pre_approval_request "$ASK")"
kinds '["approval"]' "pre_approval_request"
heard request.mp3 "an approval prompt"
hook 253 running "$(ev "$S" post_tool_call '{}' "$TOOL")"
hook 253 running "$(ev "$S" post_tool_call '{}' "$CLARIFY")"
is "[\"input\",[\"$S\"],[\"\"]]" "post_tool_call of another tool and of clarify while an approval is open"
kinds '["approval"]' "post_tool_call of another tool and of clarify while an approval is open"
hook 254 input "$(ev "$S" pre_tool_call '{}' "$CLARIFY")"
kinds '["approval","clarify"]' "a question next to an approval"
hook 255 running "$(ev "$S" post_approval_response "$ANSWER")"
is "[\"input\",[\"$S\"],[\"\"]]" "post_approval_response while a question is open"
kinds '["clarify"]' "post_approval_response while a question is open"
hook 256 running "$(ev "$S" post_tool_call '{}' "$TOOL")"
kinds '["clarify"]' "post_tool_call of another tool while a question is open"
hook 257 running "$(ev "$S" post_tool_call '{}' "$CLARIFY")"
is '["running",[],[""]]' "post_tool_call of clarify"
heard "" "prompts closing one by one"
ok "an approval and a question close each by its own event; another tool's post_tool_call closes neither"

# a question nobody answered closes when its session's turn ends; a
# subagent's (Hermes gives a subagent no clarify tool) would reach the
# parent's record and close with its subagent_stop
hook 260 input "$(ev "$S" pre_tool_call '{}' "$CLARIFY")"
heard request.mp3 "a clarify question"
hook 261 "done" "$(ev "$S" on_session_end "$END")"
is '["done",[],[]]' "the turn's end with a question left open"
heard done.mp3 "the turn's end with a question left open"
hook 262 running "$(ev "$S" pre_llm_call "$MAIN")"
hook 262 running "$(ev "$S" subagent_start "$(start "$K1")")"
hook 263 input "$(ev "$K1" pre_tool_call '{}' "$CLARIFY")"
is "[\"input\",[\"$K1\"],[\"\",\"$K1\"]]" "a subagent's question"
heard request.mp3 "a subagent's question"
hook 264 "done" "$(ev "$S" subagent_stop "$(stop "$K1")")"
is '["running",[],[""]]' "the asking subagent stopped"
hook 265 clear "$(ev "$S" on_session_finalize '{"platform":"cli","reason":"shutdown"}')"
nothing "on_session_finalize"
heard "" "the asking subagent stopped"
ok "an unanswered question closes at the end of its turn, a subagent's with its subagent_stop"

echo "PASS: tests/hermes.sh ($nf traces)"
