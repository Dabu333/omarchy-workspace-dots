#!/bin/bash
# Omarchy Workspace Dots — remove everything install.sh added.
set -euo pipefail
plugin_id="${USER:-$(id -un)}.workspaces"
settings="$HOME/.claude/settings.json"
ts=$(date +%s)

omarchy plugin disable "$plugin_id" 2>/dev/null || true
omarchy plugin enable omarchy.workspaces left 2>/dev/null || true
rm -rf "$HOME/.config/omarchy/plugins/$plugin_id"
sudo rm -f /usr/local/bin/omarchy-agent-alert
rm -f "$HOME/.local/bin/omarchy-agent-alert" "$HOME/.local/bin/omarchy-agent-alert.bak."*
rm -f "${XDG_STATE_HOME:-$HOME/.local/state}/omarchy/agent-alerts.json"

if [ -f "$settings" ]; then
  cp "$settings" "$settings.bak.$ts"
  tmp=$(mktemp)
  jq '
    if .hooks then
      .hooks |= with_entries(
        .value |= map(select((.hooks // []) | any(.command | tostring | test("omarchy-agent-alert")) | not))
        | select(.value | length > 0))
      | if .hooks == {} then del(.hooks) else . end
    else . end' "$settings" > "$tmp" && mv "$tmp" "$settings"
fi
omarchy restart shell >/dev/null 2>&1 || true
echo "Removed. settings.json backup: $settings.bak.$ts"
