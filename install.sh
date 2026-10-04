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
warn() { printf '\033[1;33mwarning:\033[0m %s\n' "$*" >&2; }
fail() { printf '\033[1;31merror:\033[0m %s\n' "$*" >&2; exit 1; }

# --- 0. preflight -----------------------------------------------------------
for c in omarchy hyprctl; do
  command -v "$c" >/dev/null 2>&1 || fail "missing '$c' — is this Omarchy?"
done
# 'omarchy plugin list' asks the running shell, so this also proves the bar is
# up: run the installer from a terminal inside your Omarchy session.
omarchy plugin list >/dev/null 2>&1 || fail "'omarchy plugin' not available — needs Omarchy 4.x with the Quickshell bar, and the shell must be running"

# Tools a package can supply are installed rather than being fatal.
missing=()
command -v jq    >/dev/null 2>&1 || missing+=(jq)
command -v flock >/dev/null 2>&1 || missing+=(util-linux)
command -v ss    >/dev/null 2>&1 || missing+=(iproute2)
if [ ${#missing[@]} -gt 0 ]; then
  say "Installing missing packages: ${missing[*]} (sudo)"
  omarchy pkg add "${missing[@]}" || fail "could not install: ${missing[*]}"
fi

# The hook set relies on PermissionRequest / StopFailure / PostCompact, which
# exist from Claude Code 2.1.241. An older Claude Code installs fine but would
# never light yellow or red, so say so instead of failing.
claude_min=2.1.241
claude_ver=$(claude --version 2>/dev/null | grep -oE '^[0-9]+(\.[0-9]+)+' || true)
if [ -z "$claude_ver" ]; then
  warn "'claude' not found on PATH; hooks are installed anyway but need Claude Code >= $claude_min"
elif [ "$(printf '%s\n' "$claude_min" "$claude_ver" | sort -V | head -n1)" != "$claude_min" ]; then
  warn "Claude Code $claude_ver is older than $claude_min: PermissionRequest/StopFailure/PostCompact hooks will not fire (no yellow/red dots) until you update it"
fi

# plugin/Workspaces.qml is the stock widget plus the dots. If an Omarchy update
# changed the stock widget, the clone still loads but may be missing that change.
stock_qml="${OMARCHY_PATH:-/usr/share/omarchy}/shell/plugins/bar/widgets/Workspaces.qml"
stock_sha=d0509e734d76d3c8cb68502a657ebae52e66bcc06988f2930567d67004f28325   # Omarchy 4.0.1
if [ -f "$stock_qml" ] && [ "$(sha256sum "$stock_qml" | cut -d' ' -f1)" != "$stock_sha" ]; then
  warn "the stock Workspaces.qml differs from the one this plugin was built on (Omarchy 4.0.1); port any upstream change: diff $stock_qml $here/plugin/Workspaces.qml"
fi

# --- 1. helper --------------------------------------------------------------
# Root-owned so no process running as the user can rewrite a script that every
# Claude Code hook executes (hardening ticket 06). Needs sudo once per install.
say "Installing /usr/local/bin/omarchy-agent-alert (root-owned; sudo)"
sudo install -o root -g root -m 755 "$here/bin/omarchy-agent-alert" /usr/local/bin/omarchy-agent-alert
# Older installs put a user-writable copy in ~/.local/bin; remove it and its backups.
rm -f "$HOME/.local/bin/omarchy-agent-alert" "$HOME/.local/bin/omarchy-agent-alert.bak."*
# herdr's two sounds, which the helper plays; root-owned like the helper.
sounds=/usr/local/share/omarchy-workspace-dots/sounds
say "Installing $sounds (root-owned; sudo)"
sudo install -D -o root -g root -m 644 -t "$sounds" "$here/assets/sounds/done.mp3" "$here/assets/sounds/request.mp3"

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
# settings.json may be a symlink (e.g. into an encrypted drive shared between
# machines): write to the file it points at, so the link survives, and build
# the new file next to it so the final mv is an atomic rename.
target=$(readlink -f "$settings")
tmp=$(mktemp "$(dirname "$target")/.settings.json.XXXXXX")
# Strip every hook group of ours (any command mentioning omarchy-agent-alert)
# from every event, then append the current set. An upgrade therefore never
# keeps a stale event wiring; hooks that are not ours are left untouched.
jq --slurpfile ours "$here/hooks/claude-hooks.json" '
  .hooks = (
    ((.hooks // {})
      | with_entries(.value |= map(select((.hooks // []) | any(.command | tostring | test("omarchy-agent-alert")) | not)))) as $cur
    | reduce ($ours[0] | to_entries[]) as $e ($cur; .[$e.key] = ((.[$e.key] // []) + $e.value))
    | with_entries(select(.value | length > 0)))' "$settings" > "$tmp" ||
  { rm -f "$tmp"; fail "could not merge hooks; original untouched (backup at $settings.bak.$ts)"; }
jq -e . "$tmp" >/dev/null ||
  { rm -f "$tmp"; fail "generated settings.json is not valid JSON; original untouched (backup at $settings.bak.$ts)"; }
chmod 600 "$tmp"   # the file holds hook commands: keep it private, as Claude Code does
mv -f "$tmp" "$target"

# --- 4. state + reload ------------------------------------------------------
# The state file format changed in v1.1 (records are per session, not per
# workspace), so start from an empty v1.1 document. Live sessions write
# themselves back on their next hook event. Done under the helper's lock so an
# event landing right now is not torn, and its leftovers (.agent-alerts.*
# temp files from a killed helper) go with it.
state_dir="${XDG_STATE_HOME:-$HOME/.local/state}/omarchy"
state="$state_dir/agent-alerts.json"
lock="${XDG_RUNTIME_DIR:-/tmp}/omarchy-agent-alert.lock"
say "Resetting $state"
mkdir -p "$state_dir"
(
  flock -w 2 9 || warn "state file busy; resetting it anyway"
  rm -f "$state_dir"/.agent-alerts.*
  tmp=$(mktemp "$state_dir/.agent-alerts.XXXXXX")
  printf '{"sessions":{}}\n' > "$tmp"
  chmod 600 "$tmp"
  mv -f "$tmp" "$state"
) 9>"$lock"

say "Restarting the Omarchy shell so the widget loads"
omarchy restart shell >/dev/null 2>&1 || true

cat <<DONE

Installed Omarchy Workspace Dots v1.2.0.
  helper : /usr/local/bin/omarchy-agent-alert (root-owned)
  sounds : $sounds (root-owned)
  plugin : $plugin_dir  (id $plugin_id)
  hooks  : $settings   (backup $settings.bak.$ts)
  state  : $state   (reset; live sessions repopulate it on their next event)

Claude Code sessions that were already running pick the hooks up via the
settings watcher; if unsure, run /hooks inside them or restart them.

Test: in a Claude session on workspace N, ask something trivial. Pill N gets a
white pulsing dot top-left at once and a green one when the turn ends; the
green dot goes away once you have been on workspace N and leave it. Ask for
something that needs permission: the dot turns yellow, and white again the
moment you approve. Dots follow a window you move to another workspace.
DONE
