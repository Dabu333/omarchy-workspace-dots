#!/bin/bash
# Omarchy Workspace Dots — installer. Idempotent; safe to re-run.
# Everything it touches is backed up as <file>.bak.<epoch> first.
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
plugin_id="${USER:-$(id -un)}.workspaces"
plugin_dir="$HOME/.config/omarchy/plugins/$plugin_id"
settings="$HOME/.claude/settings.json"
ts=$(date +%s)

say()  { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
fail() { printf '\033[1;31merror:\033[0m %s\n' "$*" >&2; exit 1; }

# --- 0. preflight -----------------------------------------------------------
for c in omarchy hyprctl jq flock ss; do
  command -v "$c" >/dev/null 2>&1 || fail "missing '$c' (jq/flock/iproute2 are needed; is this Omarchy?)"
done
omarchy plugin list >/dev/null 2>&1 || fail "'omarchy plugin' not available — needs Omarchy with the Quickshell bar (4.x)"

# --- 1. helper --------------------------------------------------------------
# Root-owned so no process running as the user can rewrite a script that every
# Claude Code hook executes (hardening ticket 06). Needs sudo once per install.
say "Installing /usr/local/bin/omarchy-agent-alert (root-owned; sudo)"
sudo install -o root -g root -m 755 "$here/bin/omarchy-agent-alert" /usr/local/bin/omarchy-agent-alert
# Older installs put a user-writable copy in ~/.local/bin; remove it and its backups.
rm -f "$HOME/.local/bin/omarchy-agent-alert" "$HOME/.local/bin/omarchy-agent-alert.bak."*

# --- 2. bar plugin ----------------------------------------------------------
if [ ! -d "$plugin_dir" ]; then
  say "Cloning built-in omarchy.workspaces -> $plugin_id (this also enables it in place of the built-in)"
  omarchy plugin clone omarchy.workspaces
else
  say "Plugin $plugin_id already exists; updating its Workspaces.qml"
  cp "$plugin_dir/Workspaces.qml" "$plugin_dir/Workspaces.qml.bak.$ts" 2>/dev/null || true
fi
install -m 644 "$here/plugin/Workspaces.qml" "$plugin_dir/Workspaces.qml"
if ! omarchy plugin list --json | jq -e --arg id "$plugin_id" 'any(.[]; .id == $id and .enabled == true)' >/dev/null 2>&1; then
  say "Enabling $plugin_id"
  omarchy plugin enable "$plugin_id" left || true
fi

# --- 3. Claude Code hooks ---------------------------------------------------
say "Merging hooks into $settings"
mkdir -p "$(dirname "$settings")"
[ -f "$settings" ] || echo '{}' > "$settings"
cp "$settings" "$settings.bak.$ts"
tmp=$(mktemp)
# Strip every hook group of ours (any command mentioning omarchy-agent-alert)
# from every event, then append the current set. An upgrade therefore never
# keeps a stale event wiring; hooks that are not ours are left untouched.
jq --slurpfile ours "$here/hooks/claude-hooks.json" '
  .hooks = (
    ((.hooks // {})
      | with_entries(.value |= map(select((.hooks // []) | any(.command | tostring | test("omarchy-agent-alert")) | not)))) as $cur
    | reduce ($ours[0] | to_entries[]) as $e ($cur; .[$e.key] = ((.[$e.key] // []) + $e.value))
    | with_entries(select(.value | length > 0)))' "$settings" > "$tmp"
jq -e . "$tmp" >/dev/null || fail "generated settings.json is not valid JSON; original untouched (backup at $settings.bak.$ts)"
mv "$tmp" "$settings"

# --- 4. state + reload ------------------------------------------------------
mkdir -p "${XDG_STATE_HOME:-$HOME/.local/state}/omarchy"
say "Restarting the Omarchy shell so the widget loads"
omarchy restart shell >/dev/null 2>&1 || true

cat <<DONE

Installed.
  helper : /usr/local/bin/omarchy-agent-alert (root-owned)
  plugin : $plugin_dir  (id $plugin_id)
  hooks  : $settings   (backup $settings.bak.$ts)

Claude Code sessions that were already running pick the hooks up via the
settings watcher; if unsure, run /hooks inside them or restart them.

Test: in a Claude session on workspace N, ask something trivial. Pill N gets a
white pulsing dot top-left at once, green when the turn ends; the green dot goes
away once you have been on workspace N and leave it.
DONE
