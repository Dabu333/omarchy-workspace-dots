#!/bin/bash
# ai_dots — remove everything install.sh added. The plugin
# folder itself came from `omarchy plugin add` and stays: remove it with
# `omarchy plugin remove <id>`.
set -euo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib/install-common.sh
. "$here/lib/install-common.sh"
read_plugin_id "$here/manifest.json"
state_dir="${XDG_STATE_HOME:-$HOME/.local/state}/omarchy"

# --- 1. hooks first, so no session calls the helper once it is gone ----------
# Exactly our hooks go (lib/install-common.sh: owned_commands); everything
# else keeps its place. The file a symlink points at is replaced, never the
# link, and only after a backup next to it. A Codex hooks.json that held
# nothing but ours is removed (after that backup); settings.json always stays.
# What Codex noted about its review of the hooks stays in its config.toml:
# that file is Codex's.
remove_ours() { # remove_ours <file> <agent>
  local target left tmp
  [ -f "$1" ] || return 0
  say "Removing our hooks from $1"
  target=$(readlink -f "$1")
  if ! left=$(jq --argjson owned "$(owned_commands "$2")" "$hooks_jq"'
      if hooks_file_ok | not then error("not a hooks file") else . end
      | if .hooks then (.hooks | strip_events([])) as $h
          | if $h == .hooks then . elif $h == {} then del(.hooks) else .hooks = $h end else . end' "$target" 2>/dev/null); then
    warn "$1 is not a hooks file this script can read; left exactly as it is. If it holds hooks that call omarchy-agent-alert, remove them by hand"
    return 0
  fi
  if [ "$(jq -cS . <<<"$left")" = "$(jq -cS . "$target")" ]; then
    chmod 600 "$target"
    say "$1 holds none of our hooks; left as it is"
    return 0
  fi
  backup_settings "$target"
  say "backup: $target.bak.$ts"
  if [ "$2" = codex ] && [ "$(jq -c . <<<"$left")" = '{}' ]; then
    rm -f -- "$target"
    say "$1 held nothing else; removed"
    return 0
  fi
  tmp=$(mktemp "$(dirname "$target")/.hooks.XXXXXX")
  printf '%s\n' "$left" >"$tmp"
  chmod 600 "$tmp"   # the file holds hook commands: keep it private, as Claude Code does
  mv -f "$tmp" "$target"
}
[ ! -f "$settings" ] || legacy_backups
remove_ours "$settings" claude
remove_ours "$codex_hooks" codex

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
rm -rf -- "${plugins:?}/${plugin_id:?}/build"
rm -f "$HOME/.config/omarchy/hooks/post-update.d/omarchy-workspace-dots.hook" \
      "$HOME/.config/omarchy/hooks/post-boot.d/omarchy-workspace-dots.hook"

# --- 4. state file, its temp files, the drop log -----------------------------
# Under the helpers' lock (a flock on the state directory itself), so a helper
# that is between staging its file and renaming it finishes first. The hooks
# are gone since step 1, so no new helper starts; one already running holds
# the lock for well under a second. Without the lock nothing is removed.
if [ -d "$state_dir" ]; then
  say "Removing $state_dir/agent-alerts.json"
  (
    flock -w 10 9 || exit 1
    rm -f "$state_dir/agent-alerts.json" "$state_dir"/.agent-alerts.* "$state_dir"/agent-alert.log*
  ) 9<"$state_dir" || {
    q=$(printf '%q' "$state_dir")
    warn "$state_dir is busy; nothing removed there. Once no Claude Code session is writing, remove the files with:
  rm -f $q/agent-alerts.json $q/.agent-alerts.* $q/agent-alert.log*"
  }
fi

omarchy restart shell >/dev/null 2>&1 || true
if [ ${#old_root[@]} -gt 0 ]; then
  warn "an older install left root-owned files. Remove them with:
  sudo rm -rf ${old_root[*]}"
fi
echo "Removed. The plugin folder $plugins/$plugin_id is still there;"
echo "remove the plugin itself with: omarchy plugin remove $plugin_id"
