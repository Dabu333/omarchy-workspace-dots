#!/bin/bash
# Omarchy Workspace Dots — installer. Idempotent; safe to re-run.
# Asks before it changes settings.json (--yes answers yes; "no" leaves the
# file alone and installs the rest).
# settings.json is backed up as <file>.bak.<epoch> next to the file it
# resolves to, only when the merge changes it; the newest two are kept.
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
plugins="$HOME/.config/omarchy/plugins"
# Older installs cloned the stock widget into this plugin instead.
old_plugin_id="${USER:-$(id -un)}.workspaces"
settings="$HOME/.claude/settings.json"
ts=$(date +%s)
# What the bar plugin is built from (see bin/omarchy-workspace-dots-sync).
plugin_files=(AgentAlerts.js AgentAlertState.qml AgentDot.qml workspaces-dots.patch)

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

assume_yes=0
for arg in "$@"; do
  case $arg in
  --yes|-y) assume_yes=1 ;;
  -h|--help)
    cat <<USAGE
Usage: install.sh [--yes]
  --yes, -y   add the Claude Code hooks to $settings without asking
USAGE
    exit 0 ;;
  *) fail "unknown option: $arg (see install.sh --help)" ;;
  esac
done

# --- 0. preflight -----------------------------------------------------------
# Step 3 asks before it changes settings.json. With nobody to ask, stop here,
# before anything is installed.
[ "$assume_yes" = 1 ] || [ -t 0 ] ||
  fail "no terminal to ask on before changing $settings; run 'install.sh --yes' to add the Claude Code hooks without being asked"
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

# The bar plugin itself comes from `omarchy plugin add`, which clones this repo
# into ~/.config/omarchy/plugins/<id>; this installer only builds it and wires
# up the rest.
plugin_id=$(jq -r .id "$here/manifest.json") || fail "cannot read the plugin id from $here/manifest.json"
plugin_root="$plugins/$plugin_id"
plugin_dir="$plugin_root/build"
[ -f "$plugin_root/manifest.json" ] ||
  fail "the plugin $plugin_id is not installed; run 'omarchy plugin add https://github.com/Dabu333/omarchy-workspace-dots' first, then this installer from $plugin_root"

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
# Its herdr support, sourced only for sessions that may run in herdr.
sudo install -D -o root -g root -m 644 "$here/lib/herdr.sh" /usr/local/share/omarchy-workspace-dots/herdr.sh
# Older installs put a user-writable copy in ~/.local/bin; remove it and its backups.
rm -f "$HOME/.local/bin/omarchy-agent-alert" "$HOME/.local/bin/omarchy-agent-alert.bak."*
# herdr's two sounds, which the helper plays; root-owned like the helper.
sounds=/usr/local/share/omarchy-workspace-dots/sounds
say "Installing $sounds (root-owned; sudo)"
sudo install -D -o root -g root -m 644 -t "$sounds" "$here/assets/sounds/done.mp3" "$here/assets/sounds/request.mp3"
# The widget builder and what it builds from, root-owned like the helper, so
# the Omarchy hooks rebuild from sources no user process can rewrite. The bar
# itself loads the user-owned copies the builder writes into $plugin_dir.
share=/usr/local/share/omarchy-workspace-dots
say "Installing /usr/local/bin/omarchy-workspace-dots-sync and $share/plugin (root-owned; sudo)"
sudo install -o root -g root -m 755 "$here/bin/omarchy-workspace-dots-sync" /usr/local/bin/omarchy-workspace-dots-sync
sudo install -D -o root -g root -m 644 -t "$share/plugin" "${plugin_files[@]/#/$here/plugin/}"

# --- 2. bar plugin ----------------------------------------------------------
# The plugin's committed Workspaces.qml only loads build/Workspaces.qml, which
# omarchy-workspace-dots-sync builds from the installed stock widget plus
# plugin/workspaces-dots.patch (step 5); the Omarchy hooks rebuild it after
# every update. build/ is git-ignored, so `omarchy plugin update` stays clean.
plugin_enabled() { # plugin_enabled <id>
  omarchy plugin list --json | jq -e --arg id "$1" 'any(.[]; .id == $id and .enabled == true)' >/dev/null 2>&1
}
old_plugin_dir="$plugins/$old_plugin_id"
if [ -f "$old_plugin_dir/.dots-sync" ]; then
  # An older install: swap its clone for this plugin at the same
  # place in the bar. Disabling a clone puts the stock widget back where the
  # clone was, and enabling this plugin (also a clone of it) takes that place.
  say "Replacing the old plugin $old_plugin_id with $plugin_id, at the same place in the bar"
  if plugin_enabled "$plugin_id"; then omarchy plugin disable "$plugin_id" || true; fi
  omarchy plugin disable "$old_plugin_id" || true
  rm -rf -- "$old_plugin_dir"
  omarchy plugin enable "$plugin_id" || fail "could not enable $plugin_id"
elif ! plugin_enabled "$plugin_id"; then
  say "Enabling $plugin_id in place of Omarchy's workspace widget"
  omarchy plugin enable "$plugin_id" || fail "could not enable $plugin_id"
fi
omarchy_hooks="$HOME/.config/omarchy/hooks"
for event in post-update post-boot; do
  say "Installing $omarchy_hooks/$event.d/omarchy-workspace-dots.hook"
  install -D -m 755 "$here/hooks/omarchy-workspace-dots.hook" "$omarchy_hooks/$event.d/omarchy-workspace-dots.hook"
done

# --- 3. Claude Code hooks ---------------------------------------------------
# settings.json is the user's: work out what the merge would write, and when
# that differs from what is there, say what is added and ask first.
say "Checking the Claude Code hooks in $settings"
legacy_backups
# settings.json may be a symlink (e.g. into an encrypted drive shared between
# machines): write to the file it points at, so the link survives.
target=$(readlink -f "$settings" 2>/dev/null) || target=$settings
# Strip every hook group of ours (any command mentioning omarchy-agent-alert)
# from every event, then append the current set. An upgrade therefore never
# keeps a stale event wiring; hooks that are not ours are left untouched.
merge_hooks() { # merge_hooks < settings  > settings with our hooks
  jq --slurpfile ours "$here/hooks/claude-hooks.json" '
  def ours: .command | tostring | test("omarchy-agent-alert");
  # Our hooks out of every group, a group that held only ours out of every
  # event, an event left empty out of .hooks; a foreign hook that shares a
  # group with ours stays (review F2).
  def strip_ours: with_entries(.value |= map(
      if (.hooks | type) == "array" and any(.hooks[]; ours)
      then .hooks |= map(select(ours | not)) | select(.hooks | length > 0)
      else . end))
    | with_entries(select(.value | length > 0));
  .hooks = (
    ((.hooks // {}) | strip_ours) as $cur
    | reduce ($ours[0] | to_entries[]) as $e ($cur; .[$e.key] = ((.[$e.key] // []) + $e.value)))'
}
# Say what would be added and ask; Enter means no. --yes answers for the user.
confirm_hooks() {
  local answer
  cat <<ASK

Dots and sounds need $(jq '[.[][].hooks[]] | length' "$here/hooks/claude-hooks.json") hooks in $settings, one for each of these Claude Code events:
  $(jq -r 'keys_unsorted | join(", ")' "$here/hooks/claude-hooks.json")
Each one runs /usr/local/bin/omarchy-agent-alert, which sets the dot of that session's workspace.
Your other settings and hooks stay as they are.
ASK
  if [ -f "$target" ]; then echo "A backup is written first: $target.bak.$ts"; fi
  if [ "$assume_yes" = 1 ]; then echo "Adding the hooks (--yes)."; return 0; fi
  read -r -p "Add the hooks? [y/N] " answer || answer=
  case $answer in y|Y|yes|Yes|YES) return 0 ;; *) return 1 ;; esac
}
if [ -f "$target" ]; then merged=$(merge_hooks <"$target"); else merged=$(merge_hooks <<<'{}'); fi ||
  fail "could not merge hooks; settings.json untouched"
jq -e . <<<"$merged" >/dev/null || fail "generated settings.json is not valid JSON; settings.json untouched"
hooks_added=1
if [ -f "$target" ] && [ "$(jq -cS . <<<"$merged")" = "$(jq -cS . "$target")" ]; then
  # Nothing to add: keep the file as it is (formatting included).
  chmod 600 "$target"
  say "$settings already holds the hooks; left as it is"
elif confirm_hooks; then
  # Build the new file next to the target so the final mv is an atomic rename.
  mkdir -p "$(dirname "$settings")"
  tmp=$(mktemp "$(dirname "$target")/.settings.json.XXXXXX")
  printf '%s\n' "$merged" >"$tmp"
  chmod 600 "$tmp"   # the file holds hook commands: keep it private, as Claude Code does
  if [ -f "$target" ]; then backup_settings "$target"; say "backup: $target.bak.$ts"; fi
  mv -f "$tmp" "$target"
  say "Added the hooks to $settings"
else
  hooks_added=0
  say "Left $settings as it is"
fi

# --- 4. state + reload ------------------------------------------------------
# The state file format changed in v1.1 (records are per session, not per
# workspace), so start from an empty v1.1 document. Live sessions write
# themselves back on their next hook event. Done under the helper's lock so an
# event landing right now is not torn, and its leftovers (.agent-alerts.*
# temp files from a killed helper) go with it.
state_dir="${XDG_STATE_HOME:-$HOME/.local/state}/omarchy"
state="$state_dir/agent-alerts.json"
# The helper's lock (see LOCK there): per user, also without XDG_RUNTIME_DIR.
if [ -n "${XDG_RUNTIME_DIR:-}" ]; then lock=$XDG_RUNTIME_DIR/omarchy-agent-alert.lock; else lock=/tmp/omarchy-agent-alert.$UID.lock; fi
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

if [ "$hooks_added" = 1 ]; then hooks_line=$settings; else hooks_line="not added to $settings (see below)"; fi
cat <<DONE

Installed Omarchy Workspace Dots v1.4.0.
  helper : /usr/local/bin/omarchy-agent-alert, herdr support in /usr/local/share/omarchy-workspace-dots/herdr.sh (root-owned)
  sounds : $sounds (root-owned)
  plugin : $plugin_root  (id $plugin_id; widget built into build/ from the stock widget + workspaces-dots.patch)
  sync   : /usr/local/bin/omarchy-workspace-dots-sync, run by $omarchy_hooks/{post-update,post-boot}.d/omarchy-workspace-dots.hook
  hooks  : $hooks_line
  state  : $state   (reset; live sessions repopulate it on their next event)
DONE

if [ "$hooks_added" = 0 ]; then
  cat <<NOHOOKS

Dots and sounds need these hooks, and you chose not to add them. To add them
later, put this under "hooks" in $settings, or re-run install.sh and answer y:

$(cat "$here/hooks/claude-hooks.json")
NOHOOKS
  exit 0
fi

cat <<DONE

Claude Code sessions that were already running pick the hooks up via the
settings watcher; if unsure, run /hooks inside them or restart them.

Test: in a Claude session on workspace N, ask something trivial. Pill N gets a
white pulsing dot top-left at once and a green one when the turn ends; the
green dot goes away once you have been on workspace N and leave it. Ask for
something that needs permission: the dot turns yellow, and white again the
moment you approve. Dots follow a window you move to another workspace.
DONE
