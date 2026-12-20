# shellcheck shell=bash
# What install.sh and uninstall.sh share. Sourced, never run.

# shellcheck disable=SC2034  # used by the scripts that source this
plugins="$HOME/.config/omarchy/plugins"
# Older installs cloned the stock widget into this plugin instead, under the
# id <user>.workspaces. Its folder is removed with rm -rf, so the id must be
# a plain folder name, as read_plugin_id demands of ours: one that is not
# (a $USER with a slash, say) is empty, and the scripts skip the old plugin.
# shellcheck disable=SC2034
old_plugin_id="${USER:-$(id -un)}.workspaces"
[[ $old_plugin_id =~ ^[A-Za-z0-9_][A-Za-z0-9._-]*$ ]] || old_plugin_id=""
# The agents: the rows of lib/agents/registry, read and checked by
# lib/registry.sh ($here: the plugin folder, set by the script that sources
# this). A row that fails its patterns is named and left out.
# shellcheck source=registry.sh disable=SC2154 # here
. "$here/lib/registry.sh"
registry_rows "$here/lib/agents/registry"

# Which hooks are ours: exactly the commands this plugin writes for an agent
# (hooks/<agent>-hooks.json) or wrote in an older release
# (hooks/retired-commands.json, "<state>" standing for each state the helper
# takes). Equal, not similar: a hook of the user's that mentions or wraps the
# helper is theirs and stays. Prints the set as a JSON array for hooks_jq.
# $here: the plugin folder, set by the script that sources this.
# shellcheck disable=SC2154
owned_commands() { # owned_commands <agent>
  jq -n --arg agent "$1" --slurpfile now "$here/hooks/$1-hooks.json" --slurpfile old "$here/hooks/retired-commands.json" '
    [$now[0][][].hooks[].command]
    + [($old[0][$agent] // [])[] as $t | ("running", "input", "done", "error", "clear") as $s | $t | split("<state>") | join($s)]
    | unique'
}
# jq for a hooks file of Claude Code or Codex (both hold
# {"hooks": {<event>: [{"hooks": [{"command": …}]}]}}), with --argjson owned
# "$(owned_commands <agent>)". strip takes ours out of one event's list (a
# group that held only ours goes, a foreign hook sharing a group with ours
# stays); strip_events does so for every event but those named, and drops an
# event that held nothing but ours. hooks_file_ok says whether a file has the
# shape these can edit: anything else is left exactly as it is.
# shellcheck disable=SC2034,SC2016
hooks_jq='def ours: .command? as $c | $c | type == "string" and IN($owned[]; $c);
  def strip: map(if (.hooks | type) == "array" and any(.hooks[]; ours)
      then .hooks |= map(select(ours | not)) | select(.hooks | length > 0) else . end);
  def strip_events($keep): with_entries(if .key | IN($keep[]) then . else
      (.value | length) as $n | .value |= strip | select((.value | length) > 0 or $n == 0) end);
  def hooks_file_ok: type == "object" and ((.hooks // {}) | type) == "object"
    and all((.hooks // {})[]; type == "array" and all(.[]; type == "object"
      and ((.hooks // []) | type) == "array" and all(.hooks[]?; type == "object")));'

# The plugin id from manifest.json <1>, into plugin_id. Paths that get removed
# are built from it, so it must be a plain folder name: never empty, "null",
# or anything with a slash.
read_plugin_id() { # read_plugin_id <manifest>
  plugin_id=$(jq -r '.id // empty' "$1" 2>/dev/null) || plugin_id=
  [[ $plugin_id =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || fail "cannot read the plugin id from $1"
}
ts=$(date +%s)

say()  { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33mwarning:\033[0m %s\n' "$*" >&2; }
fail() { printf '\033[1;31merror:\033[0m %s\n' "$*" >&2; exit 1; }

# The bar, as Omarchy reports it: for a bar widget, `enabled` in
# `omarchy plugin list --json` means "has a place in the bar". Read only
# through Omarchy's CLI; shell.json is never edited here.
plugin_enabled() { # plugin_enabled <id>
  omarchy plugin list --json | jq -e --arg id "$1" 'any(.[]; .id == $id and .enabled == true)' >/dev/null 2>&1
}
# Every workspace widget in the bar other than <id>: the stock one and any
# clone of it (`omarchy plugin clone omarchy.workspaces` makes one, "My
# Workspaces"), one per line as "<id><TAB><name>". Both come from a
# third-party manifest and get printed: an id that is not a plain folder name
# (the rule of read_plugin_id) is skipped, and control and format characters
# (an escape sequence, a right-to-left override) are dropped from the name.
other_workspace_widgets() { # other_workspace_widgets <id>
  omarchy plugin list --json 2>/dev/null | jq -r --arg me "$1" '.[]
    | select(.enabled == true and .id != $me
             and (.id == "omarchy.workspaces" or .clonedFrom == "omarchy.workspaces"))
    | select(.id | test("^[A-Za-z0-9][A-Za-z0-9._-]*$"))
    | "\(.id)\t\((.name // .id) | gsub("[\\p{Cc}\\p{Cf}]"; ""))"'
}

# Back up the file settings.json resolves to, next to it (a symlink into an
# encrypted drive keeps its backups there), and keep two: this one and the
# newest before it. Only <target>.ai-dots.bak.<epoch> is ours: any other
# .bak file is the user's, the <target>.bak.<epoch> of releases up to 1.7.2
# included.
# The guard every change to a hooks file passes first: without a whole,
# private backup under that name this ends the script, before anything is
# pruned and before the caller touches the original. The copy goes into a
# file mktemp made (mode 600 from its first byte) and is renamed when it is
# complete, so a half-written copy never counts as a backup and a link or
# folder planted under the backup's name is not written through.
backup_settings() { # backup_settings <target> <copy of it to keep>
  local f n tmp newest="" old=()
  if ! { tmp=$(mktemp "$1.ai-dots.bak.XXXXXX.tmp") && cp -- "$2" "$tmp" && mv -fT -- "$tmp" "$1.ai-dots.bak.$ts"; }; then
    [ -z "$tmp" ] || rm -f -- "$tmp"
    fail "no backup of $1 could be written; the file is left exactly as it is"
  fi
  # The older ones: plain digits after the name and nothing else (at most
  # 18, so bash can compare them). All but the newest go.
  for f in "$1".ai-dots.bak.[0-9]*; do
    n=${f#"$1".ai-dots.bak.}
    [[ $n != *[!0-9]* && ${#n} -le 18 && $n != "$ts" ]] || continue
    if [ -z "$newest" ]; then
      newest=$f
    elif ((10#$n > 10#${newest#"$1".ai-dots.bak.})); then
      old+=("$newest")
      newest=$f
    else
      old+=("$f")
    fi
  done
  [ ${#old[@]} = 0 ] || rm -f -- "${old[@]}"
}
# Before v1.4 the backup of settings.json was a plain copy beside the link,
# outside the encrypted drive. Name such copies beside a linked AGENT_PATH;
# they are the user's to delete. Only for an agent whose install file sets
# LEGACY_BACKUPS (Claude Code's): next to any other file a .bak is the user's.
legacy_backups() {
  local old
  [ -n "$LEGACY_BACKUPS" ] || return 0
  [ "$(readlink -f "$AGENT_PATH")" != "$AGENT_PATH" ] || return 0
  old=$(ls -1d "$AGENT_PATH".bak.* 2>/dev/null) || return 0
  warn "older backups of your linked $(basename "$AGENT_PATH") lie unencrypted in $(dirname "$AGENT_PATH"); delete them if you do not need them:
$old"
}

# --- the agents' wiring ---------------------------------------------------------
# One flow for every row of the registry: install_agent and uninstall_agent.
# What differs by agent is data: the row, the wiring (a constant file of
# this plugin, never templated) and lib/agents/<agent>.install.sh. What
# differs by shape is a plan: a function from the file as it is (stdin) to
# the file as it should be (stdout), whose failure means "refuse, leave the
# file exactly as it is".

# AGENT_STATE[<agent>]: what install_agent did. absent: not detected, or
# skipped by its install_check; added: this run added the hooks; present:
# the file already held them and was left as it is; declined: the user said
# no; unreadable: refused, file untouched.
declare -A AGENT_STATE=() AGENT_PATHS=()
# The plans go into a folder of this run's own, gone at exit.
plan_dir=$(mktemp -d "${TMPDIR:-/tmp}/ai-dots-plan.XXXXXX")
trap 'rm -rf -- "$plan_dir"' EXIT

# load_agent <agent>: the agent's install file (LABEL, DECIDING,
# DECIDING_NEEDED and the optional LEGACY_BACKUPS, install_check,
# install_question, install_note, install_declined, uninstall_note), AGENT_PATH /
# AGENT_TARGET and WIRING.
# Every name it may set is reset first: nothing carries over between agents.
load_agent() {
  unset -f install_check install_question install_note install_declined uninstall_note
  LABEL=$1
  LEGACY_BACKUPS=""
  DECIDING=()
  DECIDING_NEEDED=()
  # shellcheck source=/dev/null # lib/agents/*.install.sh, shellchecked on their own
  [ ! -f "$here/lib/agents/$1.install.sh" ] || . "$here/lib/agents/$1.install.sh"
  agent_target "$1"
  AGENT_PATHS[$1]=$AGENT_PATH
  case ${REG_SHAPE[$1]} in
  yaml) WIRING=$here/hooks/$1-hooks.yaml ;;
  file) WIRING=$here/hooks/$1/${REG_FILE[$1]} ;;
  *) WIRING=$here/hooks/$1-hooks.json ;;
  esac
}

# agent_target <agent>: AGENT_PATH, the file that holds the agent's wiring as
# the user knows it (the row's file in the row's home, or in the folder the
# row's env variable names when that is set), and AGENT_TARGET, the file it
# resolves to: a symlink is written through and stays a link.
agent_target() {
  local home=${REG_HOME[$1]} var=${REG_ENV[$1]}
  home=$HOME/${home#\~/}
  [ "$var" = - ] || [ -z "${!var:-}" ] || home=${!var}
  AGENT_PATH=$home/${REG_FILE[$1]}
  AGENT_TARGET=$(readlink -f "$AGENT_PATH" 2>/dev/null) || AGENT_TARGET=$AGENT_PATH
}

# check_agents: every detected agent's install_check, in install.sh's
# preflight, before anything is installed. One that fails is skipped by
# install_agent (CHECK_FAILED).
declare -A CHECK_FAILED=()
check_agents() {
  local a
  for a in "${AGENTS[@]}"; do
    detected "$a" || continue
    load_agent "$a"
    if declare -F install_check >/dev/null && ! install_check; then CHECK_FAILED[$a]=1; fi
  done
  return 0
}

# detected <agent>: whether one of the row's detect programs is on PATH (or
# the row has none: then the agent is always wired).
detected() {
  local d IFS=,
  [ "${REG_DETECT[$1]}" != - ] || return 0
  for d in ${REG_DETECT[$1]}; do
    command -v -- "$d" >/dev/null 2>&1 && return 0
  done
  return 1
}

# The forms of the agent's wiring an older release wrote, as a JSON array:
# whole values for the key shape, whole blocks for yaml, sha256 sums for file.
retired() { jq -c --arg a "$1" '.[$a] // []' "$here/hooks/retired-commands.json"; }

# Shape events (Claude Code): take every hook of ours (owned_commands) out of
# every event, then append the current set. An upgrade therefore never keeps
# a stale event wiring; hooks that are not ours are left untouched.
merge_hooks() { # merge_hooks <agent> < settings  > settings with our hooks
  jq --slurpfile ours "$here/hooks/$1-hooks.json" --argjson owned "$(owned_commands "$1")" "$hooks_jq"'
  if hooks_file_ok | not then error("not a hooks file") else . end
  | .hooks = reduce ($ours[0] | to_entries[]) as $e ((.hooks // {}) | strip_events([]);
      .[$e.key] = ((.[$e.key] // []) + $e.value))'
}
# Shape events-inplace (Codex): one group of ours is appended to the end of
# each event's list, and only where that exact group is not there yet. Codex
# remembers its review of a hook by the hook's place in the list, so nothing
# that is not ours is moved or rewritten.
merge_inplace() { # merge_inplace <agent> < hooks.json  > hooks.json with our entries
  jq --slurpfile ours "$here/hooks/$1-hooks.json" --argjson owned "$(owned_commands "$1")" "$hooks_jq"'
  if hooks_file_ok | not then error("not a hooks file") else . end
  | .hooks = (reduce ($ours[0] | to_entries[]) as $e (
      (.hooks // {}) | strip_events($ours[0] | keys);
      .[$e.key] = ((.[$e.key] // []) | if any(.[]; . == $e.value[0]) then . else strip + $e.value end)))'
}
# Both events shapes, uninstalled: exactly our hooks go, everything else
# keeps its place.
strip_ours() { # strip_ours <agent> < file  > file without our hooks
  jq --argjson owned "$(owned_commands "$1")" "$hooks_jq"'
    if hooks_file_ok | not then error("not a hooks file") else . end
    | if .hooks then (.hooks | strip_events([])) as $h
        | if $h == .hooks then . elif $h == {} then del(.hooks) else .hooks = $h end else . end'
}
plan_events() { if [ "$1" = install ]; then merge_hooks "$2"; else strip_ours "$2"; fi; }
plan_events_inplace() { if [ "$1" = install ]; then merge_inplace "$2"; else strip_ours "$2"; fi; }

# Shape key: our wiring is the value of one top-level key, "ai-dots". A value
# is ours when it equals the current or a retired wiring after `norm` on both
# sides: the agent's own hooks UI rewrites the file (drops "enabled", sets an
# event it does not list to null, reorders keys). Install: add the key, or
# replace a retired value; a current one stays as it is. Uninstall: delete
# the key. A value under the key that is not ours, or a file that is no JSON
# object, is refused.
plan_key() { # plan_key install|uninstall <agent>
  jq --slurpfile now "$WIRING" --argjson old "$(retired "$2")" --arg op "$1" '
    def norm: walk(if type == "object" then del(.enabled) else . end)
      | if type == "object" then with_entries(select(.value != null)) else . end;
    if type != "object" then error("not a JSON object") else . end
    | if has("ai-dots") | not then (if $op == "install" then .["ai-dots"] = $now[0] else . end)
      else (.["ai-dots"] | norm) as $v
        | if $v == ($now[0] | norm) then (if $op == "install" then . else del(.["ai-dots"]) end)
          elif any($old[]; norm == $v) then (if $op == "install" then .["ai-dots"] = $now[0] else del(.["ai-dots"]) end)
          else error("ai-dots is not ours") end
      end'
}

# Shape yaml: our wiring is a block of whole lines, found verbatim at the
# start of a line (no YAML is parsed or merged: the user pastes the block).
# The current block is the wiring as this plugin writes it or in one of the
# layouts the agent's own writers give it when they save the file (folded,
# sorted, reindented: the same hooks, the same command strings), each listed
# verbatim under the agent in "current-layouts" of hooks/retired-commands.json;
# the retired blocks, under the agent's own name there, are the ones an
# older release wrote. Both are matched byte for byte: text that differs
# from all of them by one byte is the user's. Install: every retired block
# goes; a file left with exactly one current block, in any layout, stays as
# it is, otherwise every copy goes and the wiring is appended; a
# file with a top-level hooks key of its own is refused. Uninstall: every
# current or retired block goes, every copy, until none is left. The file
# passes through jq as text only when that is lossless (valid UTF-8, no
# NUL). Refused, the file as it is (PLAN_WHY): yaml-mix, a block whose next
# line, past blank and comment lines, does not start in column 0 with a key
# (lines of the user's that continue our hooks key: taking the block out
# would hang them under the key before it); yaml-doubt, a line break that
# is no newline (a carriage return, U+0085, U+2028, U+2029: a YAML loader
# starts a line there, this text does not),
# a block cut at the end without its last newline, or a plan that does not
# hold exactly one current block (in any layout) and no retired one (install) or still holds
# one (uninstall); yaml-hooks, on install, a top-level hooks key of the
# user's; yaml-shape, on install, a document that is not plain, unless it
# already holds exactly one current block, no retired one, and says "hooks"
# nowhere else (Hermes's own key hooks_auto_accept is no hooks key): then
# it holds the hooks, and the plan is the file as it is. With a reason goes
# PLAN_HELD, set when the file as it is holds a current or retired block:
# such a file is never told to add the block (refused).
# Plain: past our blocks, every line that is not blank, a comment or
# indented is "key:" in column 0, the key [A-Za-z0-9_-] or in quotes
# without a backslash, or, under a key without a value, an item of its
# list ("- " in column 0, as PyYAML and ruamel write a list by default),
# but for one "---" as the first such line. Only then
# does a block appended in column 0 make a new top-level key, and only then
# has the test for a hooks key seen every top-level key there can be: a
# byte order mark, "? key", a tag, an anchor, a merge key, a document
# indented or in braces as a whole, a list as the whole document, "..." or
# a second "---" are not plain. A loader keeps the last of two hooks keys,
# so a block appended to such a file could switch the user's own hooks
# off, or break the file.
plan_yaml() { # plan_yaml install|uninstall <agent>
  local in=$plan_dir/yaml.in out=$plan_dir/yaml.out why held
  cat >"$in" || return 1
  # shellcheck disable=SC2094 # both only read it
  jq -jRs . <"$in" | cmp -s - "$in" || return 1
  jq -jRs --rawfile now "$WIRING" --slurpfile forms "$here/hooks/retired-commands.json" --arg a "$2" --arg op "$1" '
    # scan($x): the text around each copy of $x (a block without its last
    # newline) that starts a line and ends one; .eof: one ends the text.
    def scan($x): ("\n" + .) | split("\n" + $x) as $p
      | reduce range(1; $p | length) as $i ({segs: [$p[0]], eof: false};
          if ($p[$i] | startswith("\n")) or ($p[$i] == "" and $i < ($p | length) - 1) then .segs += [$p[$i]]
          elif $p[$i] == "" then .eof = true | .segs += [""]
          else .segs[-1] += "\n" + $x + $p[$i] end);
    def count($b): scan($b | rtrimstr("\n")) | .segs | length - 1;
    def cut($b): scan($b | rtrimstr("\n")) | .segs | add | .[1:];
    def cutall($bs): reduce range(10) as $_ (.; reduce $bs[] as $b (.; cut($b)));
    def mix($b): scan($b | rtrimstr("\n")) | .segs[1:]
      | any(.[]; ltrimstr("\n") | test("\\A(?:[ \\t]*(?:#[^\\n]*)?\\n)*(?:[ \\t]*(?:#[^\\n]*)?\\z|[^ \\t#\\n-])") | not);
    def plain: "^(?:[A-Za-z0-9_][A-Za-z0-9_-]*|\"[^\"\\\\]*\"|\u0027[^\u0027]*\u0027)[ \t]*:" as $k
      | ($k + "(?:[ \t]|$)") as $key | ($k + "[ \t]*(?:[ \t]#.*)?$") as $open
      | [split("\n")[] | select(test("^[ \t]*(?:#|$)") | not)]
      | (if (.[0] // "") | test("^---(?:[ \t]+#|[ \t]*$)") then .[1:] else . end)
      | ((.[0] // "k:") | test($key))
        # .list: 1 after a key without a value, 2 inside its first-column list
        and (reduce .[] as $l ({ok: true, list: 0};
              if $l | test("^[ \t]") then (if .list == 1 then .list = 0 else . end)
              elif $l | test($key) then .list = (if $l | test($open) then 1 else 0 end)
              elif .list > 0 and ($l | test("^-(?:[ \t]|$)")) then .list = 2
              else .ok = false end) | .ok);
    ($forms[0][$a] // []) as $old | ([$now] + ($forms[0]["current-layouts"][$a] // [])) as $cur
    | def ncur: [$cur[] as $b | count($b)] | add;
    . as $t | ($cur + $old) as $bs
    | (if any($bs[]; . as $b | $t | count($b) > 0) then " held\n" else "\n" end) as $held
    | if test("[\r\u0085\u2028\u2029]") or any($bs[]; . as $b | $t | scan($b | rtrimstr("\n")) | .eof) then "yaml-doubt" + $held
      elif any($bs[]; . as $b | $t | mix($b)) then "yaml-mix" + $held
      elif $op == "uninstall" then cutall($bs) as $r
        | if any($bs[]; . as $b | $r | count($b) > 0) then "yaml-doubt" + $held else "ok\n" + $r end
      else cutall($old) as $t0 | ($t0 | cutall($cur)) as $bare
        | if $bare | plain | not then
            if ($t0 | ncur) == 1 and $t0 == $t and ($bare | test("hooks(?!_auto_accept)") | not) then "ok\n" + $t else "yaml-shape" + $held end
          elif $bare | test("(^|\n)[\"\u0027]?hooks[\"\u0027]?[ \t]*:") then "yaml-hooks" + $held
          else (if ($t0 | ncur) == 1 then $t0
                else $bare | (if . == "" or endswith("\n") then . else . + "\n" end) + $now end) as $r
            | if ($r | ncur) == 1 and all($old[]; . as $b | $r | count($b) == 0) then "ok\n" + $r else "yaml-doubt" + $held end
          end
      end' <"$in" >"$out" 2>/dev/null || return 1
  IFS=' ' read -r why held <"$out" || return 1
  case $why in
  ok) tail -n +2 -- "$out" ;;
  yaml-mix | yaml-doubt | yaml-shape | yaml-hooks) PLAN_WHY=$why PLAN_HELD=$held; return 1 ;;
  *) return 1 ;;
  esac
}

# Shape file: our wiring is a file of its own. Ours is a file whose sha256 is
# the current wiring's or a retired one's; anything else under that name is
# refused. Install writes the current file; uninstall plans nothing, which
# means "remove it". It needs no backup: only our own file is replaced.
plan_file() { # plan_file install|uninstall <agent> present|absent
  local sum now old
  if [ "$3" = present ]; then
    sum=$(sha256sum) && now=$(sha256sum <"$WIRING") && old=$(retired "$2") || return 1
    sum=${sum%% *} now=${now%% *}
    [[ ${#sum} == 64 && $sum != *[!0-9a-f]* && ${#now} == 64 ]] || return 1
    [ "$sum" = "$now" ] || jq -e --arg s "$sum" 'index($s) != null' <<<"$old" >/dev/null || return 1
  elif [ "$1" = uninstall ]; then
    return 1
  fi
  [ "$1" = uninstall ] || cat -- "$WIRING"
}

# plan_now install|uninstall <agent> <out>: the file the shape's plan makes
# of AGENT_TARGET as it is now, into <out>; a missing file is planned as an
# empty one ({} for the JSON shapes). Non-zero: refuse, with the reason in
# PLAN_WHY when there is one more precise than "cannot read it": not-file
# (a folder, a link that leads nowhere), json (the plan of a JSON shape is
# not exactly one JSON object: two values, say), json-empty (so, as the file
# is empty or blank), yaml-mix, yaml-doubt, yaml-shape, yaml-hooks.
# The plan is made from a snapshot, SNAP (empty: there was no file), which
# same_file, the backup and write_target's last check read: what the plan
# replaces is what it was made from. It holds the target's bytes, not its
# mode: a read-only hooks file leaves a snapshot the next plan can replace.
plan_now() {
  local fn=plan_${REG_SHAPE[$2]//-/_}
  PLAN_WHY=""
  PLAN_HELD=""
  SNAP=""
  if [ -L "$AGENT_TARGET" ] || { [ -e "$AGENT_TARGET" ] && [ ! -f "$AGENT_TARGET" ]; }; then
    PLAN_WHY=not-file
    return 1
  fi
  if [ -f "$AGENT_TARGET" ]; then
    SNAP=$plan_dir/snap
    cat -- "$AGENT_TARGET" >"$SNAP" 2>/dev/null || return 1
    "$fn" "$1" "$2" present 2>/dev/null <"$SNAP" >"$3" || return 1
  else
    case ${REG_SHAPE[$2]} in
    yaml | file) "$fn" "$1" "$2" absent 2>/dev/null </dev/null >"$3" || return 1 ;;
    *) "$fn" "$1" "$2" absent 2>/dev/null <<<'{}' >"$3" || return 1 ;;
    esac
  fi
  case ${REG_SHAPE[$2]} in
  yaml | file) ;;
  *)
    jq -se 'length == 1 and (.[0] | type) == "object"' "$3" >/dev/null 2>&1 && return 0
    PLAN_WHY=json
    [ -z "$SNAP" ] || grep -q '[^[:space:]]' "$SNAP" || PLAN_WHY=json-empty
    return 1
    ;;
  esac
}
# same_file <agent> <plan>: whether the file plan_now read (SNAP) already is
# what the plan says: the same JSON for the JSON shapes (formatting kept; a
# file that is not exactly one JSON value never is), the same bytes
# otherwise.
same_file() {
  local want have
  [ -n "$SNAP" ] || return 1
  case ${REG_SHAPE[$1]} in
  yaml | file) cmp -s -- "$2" "$SNAP" ;;
  *)
    want=$(jq -cS . "$2") && have=$(jq -cSs 'if length == 1 then .[0] else error("not one value") end' "$SNAP" 2>/dev/null) &&
      [ -n "$want" ] && [ "$want" = "$have" ]
    ;;
  esac
}
# unchanged: AGENT_TARGET is still what plan_now read: the bytes of SNAP,
# or still no file at all. Another writer (the agent itself, an editor) may
# have saved it since; then the plan is stale.
unchanged() {
  if [ -n "$SNAP" ]; then cmp -s -- "$SNAP" "$AGENT_TARGET"; else [ ! -e "$AGENT_TARGET" ] && [ ! -L "$AGENT_TARGET" ]; fi
}
# owner_ro <file>: the file is there and the write bit of its owner is off.
# Read from its mode: -w says what this user may do, which is no for a file
# of another user's and always yes for root.
owner_ro() {
  local m
  m=$(stat -c %a -- "$1" 2>/dev/null) && [[ $m =~ ^[0-7]{1,4}$ ]] && (((8#$m & 8#200) == 0))
}
# write_target <plan>: AGENT_TARGET becomes the plan, through a file mktemp
# makes next to it (mode 600: the file holds commands; mode 400 where the
# file it replaces is one its owner made read-only), renamed over it,
# but only while it is unchanged: non-zero, the temp file gone and nothing
# written, when it is not. A target that is not a regular file, or any step
# that fails (a full disk), ends the script with the target as it was and
# no temp file left.
write_target() {
  local tmp=""
  if [ -L "$AGENT_TARGET" ] || { [ -e "$AGENT_TARGET" ] && [ ! -f "$AGENT_TARGET" ]; } ||
    ! { tmp=$(mktemp "$(dirname "$AGENT_TARGET")/.$(basename "$AGENT_TARGET").XXXXXX") &&
      cat -- "$1" >"$tmp" && chmod 600 "$tmp" &&
      { ! owner_ro "$AGENT_TARGET" || chmod 400 "$tmp"; }; }; then
    [ -z "$tmp" ] || rm -f -- "$tmp"
    fail "could not write $AGENT_PATH; it is left exactly as it was"
  fi
  if ! unchanged; then
    rm -f -- "$tmp"
    return 1
  fi
  mv -fT -- "$tmp" "$AGENT_TARGET" || { rm -f -- "$tmp"; fail "could not write $AGENT_PATH; it is left exactly as it was"; }
}

# refused <agent> [changed]: the plan failed (plan_now, PLAN_WHY). An agent
# the registry always wires (detect -) ends the installer, as the hooks are
# its purpose; any other is left out with a warning.
refused() {
  local base block shape="is not a plain list of top-level keys in the first column (it starts with a byte order mark, is indented or in braces as a whole, has a '...' or a second '---' line, a merge key, or a first-column line that is no key this installer can read)"
  base=$(basename "$AGENT_PATH")
  if [ "${REG_DETECT[$1]}" = - ]; then
    case $PLAN_WHY in
    json-empty) fail "generated $base is not valid JSON; $base untouched" ;;
    json) fail "$base does not hold exactly one JSON object; left untouched" ;;
    not-file) fail "$AGENT_PATH is not a regular file; $base untouched" ;;
    *) fail "could not merge hooks; $base untouched" ;;
    esac
  fi
  AGENT_STATE[$1]=unreadable
  case $PLAN_WHY in
  not-file) warn "$AGENT_PATH is not a regular file; left exactly as it is, no $LABEL hooks added" ;;
  yaml-mix) warn "$AGENT_PATH: lines of your own follow our block, indented under its hooks key; left exactly as it is, no $LABEL hooks added. Move those lines out of our block by hand (or remove the block), then run install.sh again" ;;
  yaml-hooks) warn "$AGENT_PATH has a hooks: key of its own; left exactly as it is, no $LABEL hooks added" ;;
  yaml-shape)
    if [ -n "$PLAN_HELD" ]; then
      warn "$AGENT_PATH $shape, and it holds our block next to another \"hooks\", more than once, or in an older form: this installer cannot check it; left exactly as it is"
    else
      warn "$AGENT_PATH $shape; left exactly as it is, no $LABEL hooks added"
    fi
    ;;
  yaml-doubt) warn "$AGENT_PATH has Windows line ends or another line break that is no newline, ends in our block without its last newline, or holds our block in a way this installer cannot take apart; left exactly as it is, no $LABEL hooks added" ;;
  *)
    if [ -n "${2:-}" ]; then
      warn "$AGENT_PATH changed into something this installer cannot read; left exactly as it is"
    else
      warn "$AGENT_PATH is not a hooks file this installer can read; left exactly as it is, no $LABEL hooks added"
    fi
    ;;
  esac
  # The block to paste by hand. Next to a hooks key of the user's it goes
  # without its own "hooks:" line: a second hooks key would take the place
  # of the first, and the user's own hooks would stop running. A file that
  # already holds our block (PLAN_HELD) is never told to add it: pasted a
  # second time it is that second hooks key.
  [ "${REG_SHAPE[$1]}" = yaml ] && [ "$PLAN_WHY" != yaml-mix ] || return 0
  block=$(<"$WIRING")
  if [ "$PLAN_WHY" = yaml-hooks ]; then
    printf '\nTo add them by hand, put these entries under the hooks: key %s already has, never a second hooks: key (a loader keeps only the last one, and your own hooks would stop running). Where your key already holds one of these events, add our "- command" entry to that event'"'"'s list instead of a second key for the event:\n\n%s\n' "$AGENT_PATH" "${block#hooks:$'\n'}"
    [ -z "$PLAN_HELD" ] || printf '\n%s also holds our block, as a hooks: key of its own: remove that block once the entries are under your key.\n' "$AGENT_PATH"
  elif [ -n "$PLAN_HELD" ]; then
    printf '\n%s already holds our block: do not add it a second time (a loader keeps only the last hooks: key). The file needs it once, as this version writes it:\n\n%s\n' "$AGENT_PATH" "$block"
  else
    printf '\nTo add them by hand, put this block into %s, unless it is already there:\n\n%s\n' "$AGENT_PATH" "$block"
  fi
}

# The question before a change, when the agent's install file asks none of
# its own. $helper: the helper in the plugin folder, set by install.sh.
# shellcheck disable=SC2154
ask_generic() { # ask_generic <agent>
  case ${REG_SHAPE[$1]} in
  yaml) printf '\nDots for %s sessions need this block at the end of %s:\n\n%s\nIt runs %s. The rest of the file stays as it is.\n' \
    "$LABEL" "$AGENT_PATH" "$(cat "$WIRING")" "$helper" ;;
  file) printf '\nDots for %s sessions need the file %s, a copy of %s.\nIt runs %s.\n' "$LABEL" "$AGENT_PATH" "$WIRING" "$helper" ;;
  *)
    cat <<ASK

Dots for $LABEL sessions need $(jq '[.. | objects | select(has("command"))] | length' "$WIRING") hooks in $AGENT_PATH, one for each of these $LABEL events:
  $(jq -r 'keys_unsorted - ["enabled"] | join(", ")' "$WIRING")
Each one runs $helper. Your other hooks stay as they are, in their places.
ASK
    ;;
  esac
}

# install_agent <agent>: detect, then plan. A file that already holds the
# hooks is left as it is (group and others lose their access to it, its
# owner's stays: a read-only file stays read-only). Otherwise ask (--yes answers), plan
# again on the file as it is then (the agent or the user may have written it
# while the question waited), back it up (backup_settings ends the script on
# failure), and replace it, while it is still the file planned from; when
# another writer changed it meanwhile, plan, back up and write again, three
# tries in all, then leave it. $assume_yes: set by install.sh.
# shellcheck disable=SC2154
install_agent() {
  local a=$1 plan=$plan_dir/plan answer
  AGENT_STATE[$a]=absent
  detected "$a" || return 0
  [ -z "${CHECK_FAILED[$a]-}" ] || return 0
  load_agent "$a"
  say "Checking the $LABEL hooks in $AGENT_PATH"
  legacy_backups
  plan_now install "$a" "$plan" || { refused "$a"; return 0; }
  if same_file "$a" "$plan"; then
    chmod go-rwx "$AGENT_TARGET"
    AGENT_STATE[$a]=present
    say "$AGENT_PATH already holds the hooks; left as it is"
    return 0
  fi
  if declare -F install_question >/dev/null; then install_question; else ask_generic "$a"; fi
  if [ -f "$AGENT_TARGET" ] && [ "${REG_SHAPE[$a]}" != file ]; then echo "A backup is written first: $AGENT_TARGET.ai-dots.bak.$ts"; fi
  if [ "$assume_yes" = 1 ]; then
    echo "Adding the hooks (--yes)."
    answer=y
  else
    read -r -p "Add the hooks? [y/N] " answer || answer=
  fi
  case $answer in
  y | Y | yes | Yes | YES) ;;
  *)
    AGENT_STATE[$a]=declined
    say "Left $AGENT_PATH as it is"
    return 0
    ;;
  esac
  mkdir -p "$(dirname "$AGENT_TARGET")" || fail "could not make the folder of $AGENT_PATH"
  for _ in 1 2 3; do
    plan_now install "$a" "$plan" || { refused "$a" changed; return 0; }
    if [ -n "$SNAP" ] && [ "${REG_SHAPE[$a]}" != file ]; then
      backup_settings "$AGENT_TARGET" "$SNAP"
      say "backup: $AGENT_TARGET.ai-dots.bak.$ts"
    fi
    if write_target "$plan"; then
      AGENT_STATE[$a]=added
      say "Added the hooks to $AGENT_PATH"
      return 0
    fi
  done
  AGENT_STATE[$a]=unreadable
  warn "$AGENT_PATH changed while it was being written, three times; left as it is, no $LABEL hooks added. Run install.sh again once nothing else writes it"
}

# uninstall_agent <agent>: exactly our wiring goes, whether the agent is
# installed or not; everything else keeps its place. The file a symlink
# points at is changed, never the link, and only after a backup next to it.
# A file that held nothing but ours is removed (after that backup) when the
# row's flags say rm-empty; a file of the file shape, ours, is removed. As
# for install_agent, a file is replaced or removed only while it is still
# the one planned from: three tries, then it is left. A file that is gone
# when a try plans (SNAP empty: another writer removed it since the last
# one) is a changed file like any other, planned again: a writer that
# saves by remove and create is between the two. Still gone at the third
# try, it holds nothing of ours any more: said, and done. Once ours are out
# (seen in the file by a try: ours), the agent's uninstall_note, if it has
# one, says what is left to do by hand.
removed_note() { if declare -F uninstall_note >/dev/null; then uninstall_note; fi; }
uninstall_agent() {
  local a=$1 plan=$plan_dir/plan try planned ours=""
  load_agent "$a"
  [ -f "$AGENT_PATH" ] || return 0
  legacy_backups
  say "Removing our hooks from $AGENT_PATH"
  for try in 1 2 3; do
    plan_now uninstall "$a" "$plan" && planned=1 || planned=0
    if [ -z "$SNAP" ] && [ "$PLAN_WHY" != not-file ]; then
      [ "$try" = 3 ] || continue
      say "$AGENT_PATH is gone: another program removed it meanwhile; nothing left to remove. If it comes back with hooks that call omarchy-agent-alert, run uninstall.sh again"
      [ -z "$ours" ] || removed_note
      return 0
    fi
    if [ "$planned" = 0 ]; then
      if [ "$PLAN_WHY" = yaml-mix ]; then
        warn "$AGENT_PATH: lines of your own follow our block, indented under its hooks key; left exactly as it is. Remove our block (the lines that call omarchy-agent-alert, and the hooks key above them if nothing of yours is left under it) by hand"
      elif [ "${REG_SHAPE[$a]}" = file ]; then
        warn "$AGENT_PATH is not the file this plugin wrote; left exactly as it is"
      else
        warn "$AGENT_PATH is not a hooks file this script can read; left exactly as it is. If it holds hooks that call omarchy-agent-alert, remove them by hand"
      fi
      return 0
    fi
    if [ "${REG_SHAPE[$a]}" = file ]; then
      ours=1
      unchanged || continue
      rm -f -- "$AGENT_TARGET" || fail "could not remove $AGENT_PATH"
      say "$AGENT_PATH was ours; removed"
      removed_note
      return 0
    fi
    if same_file "$a" "$plan"; then
      chmod go-rwx "$AGENT_TARGET"
      say "$AGENT_PATH holds none of our hooks; left as it is"
      return 0
    fi
    ours=1
    backup_settings "$AGENT_TARGET" "$SNAP"
    say "backup: $AGENT_TARGET.ai-dots.bak.$ts"
    if [ "${REG_FLAGS[$a]}" = rm-empty ] && { [ ! -s "$plan" ] || [ "$(jq -c . "$plan" 2>/dev/null)" = '{}' ]; }; then
      unchanged || continue
      rm -f -- "$AGENT_TARGET" || fail "could not remove $AGENT_PATH"
      say "$AGENT_PATH held nothing else; removed"
      removed_note
      return 0
    fi
    if write_target "$plan"; then
      removed_note
      return 0
    fi
  done
  warn "$AGENT_PATH changed while our hooks were being taken out, three times; left as it is. Run uninstall.sh again once nothing else writes it"
}
