#!/bin/bash
# Omarchy Workspace Dots — remove everything install.sh added.
set -euo pipefail
plugin_id="${USER:-$(id -un)}.workspaces"
settings="$HOME/.claude/settings.json"
state_dir="${XDG_STATE_HOME:-$HOME/.local/state}/omarchy"
lock="${XDG_RUNTIME_DIR:-/tmp}/omarchy-agent-alert.lock"
ts=$(date +%s)

say()  { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
fail() { printf '\033[1;31merror:\033[0m %s\n' "$*" >&2; exit 1; }

# --- 1. hooks first, so no session calls the helper once it is gone ----------
if [ -f "$settings" ]; then
  say "Removing our hooks from $settings"
  cp "$settings" "$settings.bak.$ts"
  # Same symlink-safe write as install.sh: replace the file the link points
  # at, never the link itself.
  target=$(readlink -f "$settings")
  tmp=$(mktemp "$(dirname "$target")/.settings.json.XXXXXX")
  jq '
    if .hooks then
      .hooks |= with_entries(
        .value |= map(select((.hooks // []) | any(.command | tostring | test("omarchy-agent-alert")) | not))
        | select(.value | length > 0))
      | if .hooks == {} then del(.hooks) else . end
    else . end' "$settings" > "$tmp" ||
    { rm -f "$tmp"; fail "could not edit hooks; settings untouched (backup at $settings.bak.$ts)"; }
  jq -e . "$tmp" >/dev/null ||
    { rm -f "$tmp"; fail "generated settings.json is not valid JSON; settings untouched (backup at $settings.bak.$ts)"; }
  chmod 600 "$tmp"
  mv -f "$tmp" "$target"
fi

# --- 2. helper and sounds (root-owned, so sudo), old user-writable copies ----
say "Removing /usr/local/bin/omarchy-agent-alert, omarchy-workspace-dots-sync and /usr/local/share/omarchy-workspace-dots (sudo)"
sudo rm -f /usr/local/bin/omarchy-agent-alert /usr/local/bin/omarchy-workspace-dots-sync
sudo rm -rf /usr/local/share/omarchy-workspace-dots
rm -f "$HOME/.local/bin/omarchy-agent-alert" "$HOME/.local/bin/omarchy-agent-alert.bak."*

# --- 3. bar plugin and its Omarchy hooks: back to the stock widget ----------
say "Restoring the built-in omarchy.workspaces widget"
omarchy plugin disable "$plugin_id" 2>/dev/null || true
omarchy plugin enable omarchy.workspaces left 2>/dev/null || true
rm -rf "$HOME/.config/omarchy/plugins/$plugin_id"
rm -f "$HOME/.config/omarchy/hooks/post-update.d/omarchy-workspace-dots.hook" \
      "$HOME/.config/omarchy/hooks/post-boot.d/omarchy-workspace-dots.hook"

# --- 4. state file, its temp files, the drop log, the lock -------------------
say "Removing $state_dir/agent-alerts.json"
rm -f "$state_dir/agent-alerts.json" "$state_dir"/.agent-alerts.* "$state_dir"/agent-alert.log* "$lock"

omarchy restart shell >/dev/null 2>&1 || true
echo "Removed. settings.json backup: $settings.bak.$ts"
