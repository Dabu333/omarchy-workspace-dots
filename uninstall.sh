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
# Every row of lib/agents/registry, whatever its detect says
# (lib/install-common.sh: uninstall_agent): exactly our hooks go, everything
# else keeps its place. The file a symlink points at is replaced, never the
# link, and only after a backup next to it. A file that held nothing but ours
# is removed (after that backup) where the row says rm-empty; settings.json
# always stays. What an agent noted about its own review of the hooks (Codex:
# config.toml) is that agent's.
for a in "${AGENTS[@]}"; do uninstall_agent "$a"; done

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
# Only a stock widget that this uninstall brings back (not in the bar now,
# in the bar after the disables below) may go again further down. One in
# the bar before it is the user's choice (answered n at install, added back
# by hand, or put back by Omarchy when the user disabled this plugin) and
# stays.
stock_before=0
if plugin_enabled omarchy.workspaces; then stock_before=1; fi
omarchy plugin disable "$plugin_id" 2>/dev/null || true
if [ -n "$old_plugin_id" ] && [ -f "$plugins/$old_plugin_id/.dots-sync" ]; then
  omarchy plugin disable "$old_plugin_id" 2>/dev/null || true
  rm -rf -- "${plugins:?}/$old_plugin_id"
fi
# That restore already happened in place. Enabling it again with a section
# would move it to that section's end (after a spacer, say), so it is
# enabled only when no workspace widget is left in the bar at all. When the
# user's own clone stayed next to this plugin (answered n at install), the
# stock widget that only this uninstall brought back would be a second row
# beside it: it goes again. One the user had in the bar before stays.
left=$(other_workspace_widgets "$plugin_id")
if [ -z "$left" ]; then
  omarchy plugin enable omarchy.workspaces left 2>/dev/null || true
elif [ "$stock_before" = 0 ] && grep -q $'^omarchy\.workspaces\t' <<<"$left" && grep -qv $'^omarchy\.workspaces\t' <<<"$left"; then
  say "Your own workspace widget is in the bar: the restored omarchy.workspaces goes again ('omarchy plugin enable omarchy.workspaces' brings it back)"
  omarchy plugin disable omarchy.workspaces 2>/dev/null || true
fi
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
