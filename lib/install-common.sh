# shellcheck shell=bash
# What install.sh and uninstall.sh share. Sourced, never run.

# shellcheck disable=SC2034  # used by the scripts that source this
plugins="$HOME/.config/omarchy/plugins"
# Older installs cloned the stock widget into this plugin instead.
# shellcheck disable=SC2034
old_plugin_id="${USER:-$(id -un)}.workspaces"
settings="$HOME/.claude/settings.json"
ts=$(date +%s)

say()  { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33mwarning:\033[0m %s\n' "$*" >&2; }
fail() { printf '\033[1;31merror:\033[0m %s\n' "$*" >&2; exit 1; }

# Back up the file settings.json resolves to, next to it (a symlink into an
# encrypted drive keeps its backups there), and keep the newest two.
backup_settings() { # backup_settings <target>
  local f
  cp "$1" "$1.bak.$ts" && chmod 600 "$1.bak.$ts"
  printf '%s\n' "$1".bak.* | sort -V | head -n -2 | while IFS= read -r f; do rm -f -- "$f"; done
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
