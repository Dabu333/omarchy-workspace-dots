# shellcheck shell=bash
# What install.sh and uninstall.sh share. Sourced, never run.

# shellcheck disable=SC2034  # used by the scripts that source this
plugins="$HOME/.config/omarchy/plugins"
# Older installs cloned the stock widget into this plugin instead.
# shellcheck disable=SC2034
old_plugin_id="${USER:-$(id -un)}.workspaces"
settings="$HOME/.claude/settings.json"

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
# encrypted drive keeps its backups there), and keep the newest two. Only
# <target>.bak.<epoch> is ours: a .bak file under another name is the user's.
backup_settings() { # backup_settings <target>
  local f
  cp "$1" "$1.bak.$ts" && chmod 600 "$1.bak.$ts"
  for f in "$1".bak.[0-9]*; do if [[ $f =~ \.bak\.[0-9]+$ ]]; then printf '%s\n' "$f"; fi; done |
    sort -V | head -n -2 | while IFS= read -r f; do rm -f -- "$f"; done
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
