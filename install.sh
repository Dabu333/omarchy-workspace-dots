#!/bin/bash
# ai_dots — installer. Idempotent; safe to re-run.
# Asks before it changes settings.json (--yes answers yes; "no" leaves the
# file alone and installs the rest).
# settings.json is backed up as <file>.bak.<epoch> next to the file it
# resolves to, only when the merge changes it; the newest two are kept.
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib/install-common.sh
. "$here/lib/install-common.sh"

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

# The plugin comes from `omarchy plugin add`, which clones this repo into
# ~/.config/omarchy/plugins/<id>. Everything runs from that folder (helper,
# sounds, widget builder); this installer builds the widget and wires up the
# hooks. It copies nothing out of the folder and needs no sudo.
read_plugin_id "$here/manifest.json"
plugin_root="$plugins/$plugin_id"
plugin_dir="$plugin_root/build"
[ -f "$plugin_root/manifest.json" ] ||
  fail "the plugin $plugin_id is not installed; run 'omarchy plugin add https://github.com/Dabu333/omarchy-workspace-dots' first, then this installer from $plugin_root"
# The hooks call the helper in the plugin folder, so that folder is what gets
# installed: a copy of this installer elsewhere would wire up other files.
[ "$(readlink -f "$here")" = "$(readlink -f "$plugin_root")" ] ||
  fail "run the installer of the installed plugin: $plugin_root/install.sh (this one is in $here)"
helper="$plugin_root/bin/omarchy-agent-alert"
[ -x "$helper" ] || fail "$helper is missing or not executable; run 'omarchy plugin update $plugin_id'"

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

# --- 1. leftovers of older installs ------------------------------------------
# Up to v1.4.0 the helper, the builder and the sounds were root-owned copies in
# /usr/local, and before that the helper lay in ~/.local/bin. Nothing uses them
# once the hooks point at the plugin folder (step 3). Removing the root-owned
# ones takes sudo, which this installer does not use: name the command.
rm -f "$HOME/.local/bin/omarchy-agent-alert" "$HOME/.local/bin/omarchy-agent-alert.bak."*
old_root=()
for f in /usr/local/bin/omarchy-agent-alert /usr/local/bin/omarchy-workspace-dots-sync /usr/local/share/omarchy-workspace-dots; do
  [ ! -e "$f" ] || old_root+=("$f")
done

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
  rm -rf -- "${old_plugin_dir:?}"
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
  # group with ours stays.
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
Each one runs $helper, which sets the dot of that session's workspace.
Your other settings and hooks stay as they are.
ASK
  if [ -f "$target" ]; then echo "A backup is written first: $target.bak.$ts"; fi
  if [ "$assume_yes" = 1 ]; then echo "Adding the hooks (--yes)."; return 0; fi
  read -r -p "Add the hooks? [y/N] " answer || answer=
  case $answer in y|Y|yes|Yes|YES) return 0 ;; *) return 1 ;; esac
}
# The file as it is now with our hooks merged in, into $merged.
merge_now() {
  if [ -f "$target" ]; then merged=$(merge_hooks <"$target"); else merged=$(merge_hooks <<<'{}'); fi ||
    fail "could not merge hooks; settings.json untouched"
  jq -e . <<<"$merged" >/dev/null || fail "generated settings.json is not valid JSON; settings.json untouched"
}
merge_now
hooks_added=1
if [ -f "$target" ] && [ "$(jq -cS . <<<"$merged")" = "$(jq -cS . "$target")" ]; then
  # Nothing to add: keep the file as it is (formatting included).
  chmod 600 "$target"
  say "$settings already holds the hooks; left as it is"
elif confirm_hooks; then
  # Claude Code or the user may have written the file while the question
  # waited: merge into what is there now, not into what was read before.
  merge_now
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

# --- 3b. Codex hooks ----------------------------------------------------------
# Only when Codex is installed. hooks.json is the user's: one group of ours is
# appended to the end of each event's list, and only where that exact group is
# not there yet. Codex remembers its review of a hook by the hook's place in
# the list, so nothing that is not ours is moved or rewritten, and a file this
# cannot read as a hooks file is left exactly as it is. Codex runs a hook only
# after the user has confirmed it in Codex's own review; nothing here touches
# that.
codex_state=absent
merge_codex() { # merge_codex < hooks.json  > hooks.json with our entries
  jq --slurpfile ours "$here/hooks/codex-hooks.json" "$codex_jq"'
  if codex_hooks_ok | not then error("not a hooks file") else . end
  | .hooks = (reduce ($ours[0] | to_entries[]) as $e (
      (.hooks // {}) | strip_events($ours[0] | keys);
      .[$e.key] = ((.[$e.key] // []) | if any(.[]; . == $e.value[0]) then . else strip + $e.value end)))'
}
if command -v codex >/dev/null 2>&1; then
  say "Checking the Codex hooks in $codex_hooks"
  codex_target=$(readlink -f "$codex_hooks" 2>/dev/null) || codex_target=$codex_hooks
  merge_codex_now() {
    if [ -f "$codex_target" ]; then codex_merged=$(merge_codex <"$codex_target" 2>/dev/null); else codex_merged=$(merge_codex <<<'{}'); fi
  }
  if ! merge_codex_now; then
    codex_state=unreadable
    warn "$codex_hooks is not a hooks file this installer can read; left exactly as it is, no Codex hooks added"
  elif [ -f "$codex_target" ] && [ "$(jq -cS . <<<"$codex_merged")" = "$(jq -cS . "$codex_target")" ]; then
    codex_state=added
    say "$codex_hooks already holds the hooks; left as it is"
  else
    cat <<ASK

Dots for Codex sessions need $(jq '[.[][].hooks[]] | length' "$here/hooks/codex-hooks.json") hooks in $codex_hooks, one for each of these Codex events:
  $(jq -r 'keys_unsorted | join(", ")' "$here/hooks/codex-hooks.json")
Each one runs $helper. Your other hooks stay as they are, in their places.
ASK
    if [ -f "$codex_target" ]; then echo "A backup is written first: $codex_target.bak.$ts"; fi
    if [ "$assume_yes" = 1 ]; then echo "Adding the hooks (--yes)."; answer=y; else read -r -p "Add the hooks? [y/N] " answer || answer=; fi
    case $answer in
    y|Y|yes|Yes|YES)
      # Merge into the file as it is now, not as it was before the question.
      if merge_codex_now; then
        mkdir -p "$(dirname "$codex_target")"
        tmp=$(mktemp "$(dirname "$codex_target")/.hooks.json.XXXXXX")
        printf '%s\n' "$codex_merged" >"$tmp"
        chmod 600 "$tmp"
        if [ -f "$codex_target" ]; then backup_settings "$codex_target"; say "backup: $codex_target.bak.$ts"; fi
        mv -f "$tmp" "$codex_target"
        codex_state=added
        say "Added the hooks to $codex_hooks"
      else
        codex_state=unreadable
        warn "$codex_hooks changed into something this installer cannot read; left exactly as it is"
      fi ;;
    *) codex_state=declined; say "Left $codex_hooks as it is" ;;
    esac
  fi
fi

# --- 4. state -----------------------------------------------------------------
# The state file and the .agent-alerts.* files next to it belong to the
# helpers of the live sessions, of whatever version: the installer deletes and
# overwrites nothing there, so there is nothing to coordinate with them. A
# record an older version wrote is read by this one, and the helper prunes
# dead and expired records on its own. Only a missing state file is created:
# staged under a name no helper uses, then linked into place, which fails
# instead of overwriting when a helper has created the file meanwhile.
state_dir="${XDG_STATE_HOME:-$HOME/.local/state}/omarchy"
state="$state_dir/agent-alerts.json"
mkdir -p "$state_dir"
if [ ! -e "$state" ]; then
  say "Creating $state"
  tmp=$(mktemp "$state_dir/.agent-alerts.new.XXXXXX")
  printf '{"sessions":{}}\n' >"$tmp"
  chmod 600 "$tmp"
  ln "$tmp" "$state" 2>/dev/null || true
  rm -f "$tmp"
fi

# --- 5. build the widget, restart the shell, check it loaded ----------------
say "Building $plugin_dir/Workspaces.qml and restarting the Omarchy shell"
sync_rc=0
"$plugin_root/bin/omarchy-workspace-dots-sync" --force || sync_rc=$?
case $sync_rc in
0) ;;
3) warn "the dots patch does not fit this Omarchy's workspace widget; the bar runs the stock widget without dots (details: $plugin_root/bin/omarchy-workspace-dots-sync --check)" ;;
*) fail "could not build the workspace widget (omarchy-workspace-dots-sync exit $sync_rc)" ;;
esac

if [ "$hooks_added" = 1 ]; then hooks_line=$settings; else hooks_line="not added to $settings (see below)"; fi
cat <<DONE

Installed ai_dots v1.7.0.
  plugin : $plugin_root  (id $plugin_id; helper, sounds and widget builder run from here)
  widget : $plugin_dir  (built from the stock widget + workspaces-dots.patch)
  sync   : $omarchy_hooks/{post-update,post-boot}.d/omarchy-workspace-dots.hook  (rebuild the widget after an Omarchy update)
  hooks  : $hooks_line
  state  : $state   (kept as it is)
DONE

if [ ${#old_root[@]} -gt 0 ]; then
  warn "an older install left root-owned files that are no longer used. Remove them with:
  sudo rm -rf ${old_root[*]}"
fi

if [ "$codex_state" = added ]; then
  cat <<CODEX

Codex runs a hook only once you have confirmed it: at its next start Codex
asks you to review the new hooks (later: /hooks inside Codex). They are the
nine entries titled "ai_dots: update the workspace dot". Until then Codex
sessions show no dot.
CODEX
fi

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
