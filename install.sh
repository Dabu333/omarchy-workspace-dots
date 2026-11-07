#!/bin/bash
# Omarchy Workspace Dots — installer. Idempotent; safe to re-run.
# Everything it touches is backed up as <file>.bak.<epoch> first.
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
plugin_id="${USER:-$(id -un)}.workspaces"
plugin_dir="$HOME/.config/omarchy/plugins/$plugin_id"
settings="$HOME/.claude/settings.json"
ts=$(date +%s)
# What the bar plugin is built from (see bin/omarchy-workspace-dots-sync).
plugin_files=(AgentAlerts.js AgentAlertState.qml AgentDot.qml workspaces-dots.patch)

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
# The widget builder and what it builds from, root-owned like the helper: the
# bar runs this code.
share=/usr/local/share/omarchy-workspace-dots
say "Installing /usr/local/bin/omarchy-workspace-dots-sync and $share/plugin (root-owned; sudo)"
sudo install -o root -g root -m 755 "$here/bin/omarchy-workspace-dots-sync" /usr/local/bin/omarchy-workspace-dots-sync
sudo install -D -o root -g root -m 644 -t "$share/plugin" "${plugin_files[@]/#/$here/plugin/}"

# --- 2. bar plugin ----------------------------------------------------------
# The plugin folder holds no hand-kept widget: omarchy-workspace-dots-sync
# builds Workspaces.qml from the installed stock widget plus
# plugin/workspaces-dots.patch (step 5), and the Omarchy hooks rebuild it
# after every update.
if [ ! -d "$plugin_dir" ]; then
  say "Cloning built-in omarchy.workspaces -> $plugin_id (this also enables it in place of the built-in)"
  omarchy plugin clone omarchy.workspaces
else
  say "Plugin $plugin_id already exists; its Workspaces.qml is rebuilt below"
  cp "$plugin_dir/Workspaces.qml" "$plugin_dir/Workspaces.qml.bak.$ts" 2>/dev/null || true
fi
if ! omarchy plugin list --json | jq -e --arg id "$plugin_id" 'any(.[]; .id == $id and .enabled == true)' >/dev/null 2>&1; then
  say "Enabling $plugin_id"
  omarchy plugin enable "$plugin_id" left || true
fi
omarchy_hooks="$HOME/.config/omarchy/hooks"
for event in post-update post-boot; do
  say "Installing $omarchy_hooks/$event.d/omarchy-workspace-dots.hook"
  install -D -m 755 "$here/hooks/omarchy-workspace-dots.hook" "$omarchy_hooks/$event.d/omarchy-workspace-dots.hook"
done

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

# --- 5. build the widget, restart the shell, check it loaded ----------------
# Run from this checkout (same files as the copies installed in step 1), so
# the result does not depend on sudo having worked.
say "Building $plugin_dir/Workspaces.qml and restarting the Omarchy shell"
sync_rc=0
WSDOTS_SHARE="$here" "$here/bin/omarchy-workspace-dots-sync" --force || sync_rc=$?
case $sync_rc in
0) ;;
3) warn "the dots patch does not fit this Omarchy's workspace widget; the bar runs the stock widget without dots (details: omarchy-workspace-dots-sync --check)" ;;
*) fail "could not build the workspace widget (omarchy-workspace-dots-sync exit $sync_rc)" ;;
esac

cat <<DONE

Installed Omarchy Workspace Dots v1.3.0.
  helper : /usr/local/bin/omarchy-agent-alert (root-owned)
  sounds : $sounds (root-owned)
  plugin : $plugin_dir  (id $plugin_id; built from the stock widget + workspaces-dots.patch)
  sync   : /usr/local/bin/omarchy-workspace-dots-sync, run by $omarchy_hooks/{post-update,post-boot}.d/omarchy-workspace-dots.hook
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
