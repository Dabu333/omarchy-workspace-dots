#!/bin/bash
# Omarchy Workspace Dots — remove everything install.sh added. The plugin
# folder itself came from `omarchy plugin add` and stays: remove it with
# `omarchy plugin remove <id>`.
set -euo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
plugin_id=$(jq -r .id "$here/manifest.json")
plugins="$HOME/.config/omarchy/plugins"
# Older installs cloned the stock widget into this plugin instead.
old_plugin_id="${USER:-$(id -un)}.workspaces"
settings="$HOME/.claude/settings.json"
state_dir="${XDG_STATE_HOME:-$HOME/.local/state}/omarchy"
# The helper's lock: per user, also without XDG_RUNTIME_DIR.
if [ -n "${XDG_RUNTIME_DIR:-}" ]; then lock=$XDG_RUNTIME_DIR/omarchy-agent-alert.lock; else lock=/tmp/omarchy-agent-alert.$UID.lock; fi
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
# Write <tmp> over <target> only when it means something else; else keep the
# file as it is (formatting included) and only make it private.
replace_settings() { # replace_settings <tmp> <target>
  if [ "$(jq -cS . "$1")" = "$(jq -cS . "$2")" ]; then
    rm -f "$1"
    chmod 600 "$2"
    say "$settings already holds this; left as it is"
    return 0
  fi
  backup_settings "$2"
  chmod 600 "$1"   # the file holds hook commands: keep it private, as Claude Code does
  mv -f "$1" "$2"
  say "backup: $2.bak.$ts"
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

# --- 1. hooks first, so no session calls the helper once it is gone ----------
if [ -f "$settings" ]; then
  say "Removing our hooks from $settings"
  legacy_backups
  # Same symlink-safe write as install.sh: replace the file the link points
  # at, never the link itself.
  target=$(readlink -f "$settings")
  tmp=$(mktemp "$(dirname "$target")/.settings.json.XXXXXX")
  jq '
  def ours: .command | tostring | test("omarchy-agent-alert");
  # Our hooks out of every group, a group that held only ours out of every
  # event, an event left empty out of .hooks; a foreign hook that shares a
  # group with ours stays (review F2).
  def strip_ours: with_entries(.value |= map(
      if (.hooks | type) == "array" and any(.hooks[]; ours)
      then .hooks |= map(select(ours | not)) | select(.hooks | length > 0)
      else . end))
    | with_entries(select(.value | length > 0));
    if .hooks then
      .hooks |= strip_ours
      | if .hooks == {} then del(.hooks) else . end
    else . end' "$target" > "$tmp" ||
    { rm -f "$tmp"; fail "could not edit hooks; settings.json untouched"; }
  jq -e . "$tmp" >/dev/null ||
    { rm -f "$tmp"; fail "generated settings.json is not valid JSON; settings.json untouched"; }
  replace_settings "$tmp" "$target"
fi

# --- 2. copies older installs left outside the plugin folder ----------------
# The helper, the builder and the sounds live in the plugin folder and go with
# `omarchy plugin remove`. Up to v1.4.0 they were root-owned copies in
# /usr/local; removing those takes sudo, which this script does not use.
rm -f "$HOME/.local/bin/omarchy-agent-alert" "$HOME/.local/bin/omarchy-agent-alert.bak."*
old_root=()
for f in /usr/local/bin/omarchy-agent-alert /usr/local/bin/omarchy-workspace-dots-sync /usr/local/share/omarchy-workspace-dots; do
  [ ! -e "$f" ] || old_root+=("$f")
done

# --- 3. bar plugin and its Omarchy hooks: back to the stock widget ----------
# Disabling a clone of the stock widget puts the stock widget back in its place.
say "Restoring the built-in omarchy.workspaces widget"
omarchy plugin disable "$plugin_id" 2>/dev/null || true
if [ -f "$plugins/$old_plugin_id/.dots-sync" ]; then
  omarchy plugin disable "$old_plugin_id" 2>/dev/null || true
  rm -rf -- "${plugins:?}/$old_plugin_id"
fi
omarchy plugin enable omarchy.workspaces left 2>/dev/null || true
rm -rf -- "$plugins/$plugin_id/build"
rm -f "$HOME/.config/omarchy/hooks/post-update.d/omarchy-workspace-dots.hook" \
      "$HOME/.config/omarchy/hooks/post-boot.d/omarchy-workspace-dots.hook"

# --- 4. state file, its temp files, the drop log, the lock -------------------
say "Removing $state_dir/agent-alerts.json"
rm -f "$state_dir/agent-alerts.json" "$state_dir"/.agent-alerts.* "$state_dir"/agent-alert.log* "$lock"

omarchy restart shell >/dev/null 2>&1 || true
if [ ${#old_root[@]} -gt 0 ]; then
  warn "an older install left root-owned files. Remove them with:
  sudo rm -rf ${old_root[*]}"
fi
echo "Removed. The plugin folder $plugins/$plugin_id is still there;"
echo "remove the plugin itself with: omarchy plugin remove $plugin_id"
