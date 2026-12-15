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
  # group with ours stays.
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

# --- 1b. our Codex hooks -------------------------------------------------------
# Exactly our entries go; everything else in hooks.json keeps its place. A
# file that held nothing but ours is removed. What Codex noted about its
# review of the hooks stays in its config.toml: that file is Codex's.
if [ -f "$codex_hooks" ]; then
  say "Removing our hooks from $codex_hooks"
  codex_target=$(readlink -f "$codex_hooks")
  if left=$(jq "$codex_jq"'
      if codex_hooks_ok | not then error("not a hooks file") else . end
      | if .hooks then (.hooks | strip_events([])) as $h
          | if $h == .hooks then . elif $h == {} then del(.hooks) else .hooks = $h end else . end' "$codex_target" 2>/dev/null); then
    if [ "$(jq -cS . <<<"$left")" = "$(jq -cS . "$codex_target")" ]; then
      say "$codex_hooks holds none of our hooks; left as it is"
    elif [ "$(jq -c . <<<"$left")" = '{}' ]; then
      rm -f -- "$codex_target"
      say "$codex_hooks held nothing else; removed"
    else
      tmp=$(mktemp "$(dirname "$codex_target")/.hooks.json.XXXXXX")
      printf '%s\n' "$left" >"$tmp"
      chmod 600 "$tmp"
      backup_settings "$codex_target"
      mv -f "$tmp" "$codex_target"
      say "backup: $codex_target.bak.$ts"
    fi
  else
    warn "$codex_hooks is not a hooks file this script can read; left exactly as it is. If it holds hooks that call omarchy-agent-alert, remove them by hand"
  fi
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
