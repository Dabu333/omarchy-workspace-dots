# shellcheck shell=bash
# What install.sh and uninstall.sh share. Sourced, never run.

# shellcheck disable=SC2034  # used by the scripts that source this
plugins="$HOME/.config/omarchy/plugins"
# Older installs cloned the stock widget into this plugin instead.
# shellcheck disable=SC2034
old_plugin_id="${USER:-$(id -un)}.workspaces"
settings="$HOME/.claude/settings.json"
# Codex reads its hooks from hooks.json in its home. One home per run: the
# one this shell names, else the default.
# shellcheck disable=SC2034
codex_hooks="${CODEX_HOME:-$HOME/.codex}/hooks.json"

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

# Back up the file settings.json resolves to, next to it (a symlink into an
# encrypted drive keeps its backups there), and keep two: this one and the
# newest before it. Only <target>.bak.<epoch> is ours: a .bak file under
# another name is the user's.
# The guard every change to a hooks file passes first: without a whole,
# private backup under that name this ends the script, before anything is
# pruned and before the caller touches the original. The copy goes into a
# file mktemp made (mode 600 from its first byte) and is renamed when it is
# complete, so a half-written copy never counts as a backup and a link or
# folder planted under the backup's name is not written through.
backup_settings() { # backup_settings <target>
  local f tmp
  if ! { tmp=$(mktemp "$1.bak.XXXXXX.tmp") && cp -- "$1" "$tmp" && mv -fT -- "$tmp" "$1.bak.$ts"; }; then
    [ -z "$tmp" ] || rm -f -- "$tmp"
    fail "no backup of $1 could be written; the file is left exactly as it is"
  fi
  for f in "$1".bak.[0-9]*; do if [[ $f =~ \.bak\.[0-9]+$ && $f != "$1.bak.$ts" ]]; then printf '%s\n' "$f"; fi; done |
    sort -V | head -n -1 | while IFS= read -r f; do rm -f -- "$f"; done
}
# Before v1.4 the backup was a plain copy beside the link, outside the
# encrypted drive. Name such copies; they are the user's to delete.
legacy_backups() {
  local old
  [ "$(readlink -f "$settings")" != "$settings" ] || return 0
  old=$(ls -1d "$settings".bak.* 2>/dev/null) || return 0
  warn "older backups of your linked settings.json lie unencrypted in $(dirname "$settings"); delete them if you do not need them:
$old"
}
