#!/bin/bash
# ai_dots — installer. Idempotent; safe to re-run.
# Asks before it changes an agent's hooks file (--yes answers yes; "no" leaves
# the file alone and installs the rest), and, separately, before it replaces
# another workspace widget in the bar (--replace-widget answers yes; "no", or
# --yes without --replace-widget, keeps that widget). A hooks file is
# backed up as <file>.ai-dots.bak.<epoch> next to the file it resolves to,
# only when the merge changes it; the newest two are kept.
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib/install-common.sh
. "$here/lib/install-common.sh"

assume_yes=0 replace_widget=0
for arg in "$@"; do
  case $arg in
  --yes|-y) assume_yes=1 ;;
  --replace-widget) replace_widget=1 ;;
  -h|--help)
    cat <<USAGE
Usage: install.sh [--yes] [--replace-widget]
  --yes, -y          add the hooks of every agent found, and ask nothing
  --replace-widget   replace another workspace widget in the bar (your own
                     clone of it, or Omarchy's own next to ai_dots) without
                     asking
Without a terminal, --yes is needed. With --yes, another workspace widget
stays in the bar unless --replace-widget is given.
USAGE
    exit 0 ;;
  *) fail "unknown option: $arg (see install.sh --help)" ;;
  esac
done

# --- 0. preflight -----------------------------------------------------------
# Step 3 asks before it changes an agent's hooks file. With nobody to ask,
# stop here, before anything is installed.
[ "$assume_yes" = 1 ] || [ -t 0 ] ||
  fail "no terminal to ask on before changing the agents' hooks files; run 'install.sh --yes' to add the hooks without being asked (--replace-widget is a separate answer: add it only to also replace another workspace widget in the bar)"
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

# Each detected agent's own check (lib/agents/<agent>.install.sh:
# install_check, e.g. Claude Code's version), before anything is installed.
check_agents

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
#
# Two workspace widgets in the bar is never the goal. Enabling this plugin
# takes the stock widget's place only when the stock widget is in the bar;
# when another clone of it (the user's own "My Workspaces") holds that place,
# Omarchy appends this plugin instead, and the bar shows two number rows.
# So another clone is replaced first, after asking: disabling it puts the
# stock widget back in its place, and enabling this plugin takes that place.
# Its folder stays; it is the user's. Only --replace-widget or a yes on the
# terminal replaces it. --yes is the hooks' answer and never this one: a run
# with --yes asks nothing (it may have no one watching the prompt, in a pty
# or with stderr in a file), so without --replace-widget the widget stays.
ask_replace() { # ask_replace <question>: 0 = replace
  local answer
  if [ "$replace_widget" = 1 ]; then say "$1 Yes (--replace-widget)"; return 0; fi
  if [ "$assume_yes" = 1 ] || [ ! -t 0 ]; then say "$1 No (--yes does not answer this; --replace-widget does)"; return 1; fi
  read -r -p "$1 [Y/n] " answer || answer=n
  case $answer in ''|[Yy]*) return 0 ;; *) return 1 ;; esac
}
old_plugin_dir="$plugins/$old_plugin_id"
if [ -n "$old_plugin_id" ] && [ -f "$old_plugin_dir/.dots-sync" ]; then
  # An older install: swap its clone for this plugin at the same
  # place in the bar. Disabling a clone puts the stock widget back where the
  # clone was, and enabling this plugin (also a clone of it) takes that place.
  say "Replacing the old plugin $old_plugin_id with $plugin_id, at the same place in the bar"
  if plugin_enabled "$plugin_id"; then omarchy plugin disable "$plugin_id" || true; fi
  omarchy plugin disable "$old_plugin_id" || true
  rm -rf -- "${old_plugin_dir:?}"
  omarchy plugin enable "$plugin_id" || fail "could not enable $plugin_id"
fi
# After either branch (an old install can sit next to the user's own clone):
# every other clone in the bar, asked one by one. This plugin leaves the bar
# first, so the last clone's place is where it comes back. A clone that does
# not go stays (said below), and this plugin is enabled again in any case.
clones=() replace=() kept=()
while IFS=$'\t' read -r id name; do
  [ "$id" = omarchy.workspaces ] || clones+=("$id"$'\t'"$name")
done < <(other_workspace_widgets "$plugin_id")
for c in "${clones[@]}"; do
  if ask_replace "Your bar has another workspace widget, \"${c#*$'\t'}\" (${c%%$'\t'*}). Replace it with $plugin_id, at its place?"; then
    replace+=("${c%%$'\t'*}")
  else
    kept+=("${c%%$'\t'*}")
  fi
done
if [ ${#replace[@]} -gt 0 ] && plugin_enabled "$plugin_id"; then
  omarchy plugin disable "$plugin_id" || true
fi
for id in "${replace[@]}"; do
  say "Disabling $id (its folder stays; 'omarchy plugin enable $id' brings it back)"
  omarchy plugin disable "$id" || { warn "could not disable $id"; kept+=("$id"); }
done
if ! plugin_enabled "$plugin_id"; then
  say "Enabling $plugin_id in place of Omarchy's workspace widget"
  omarchy plugin enable "$plugin_id" || fail "could not enable $plugin_id"
fi
for id in "${kept[@]}"; do
  warn "kept $id: the bar shows two workspace widgets. To keep only $plugin_id: omarchy plugin disable $id (or run this installer again with --replace-widget)"
done
# The stock widget next to this plugin (added back by hand, or left by an
# older Omarchy): the same question, for the same reason.
if plugin_enabled "$plugin_id" && plugin_enabled omarchy.workspaces; then
  if ask_replace "Your bar also shows Omarchy's own workspace widget (omarchy.workspaces). Remove it, so only $plugin_id shows the workspaces?"; then
    say "Disabling omarchy.workspaces ('omarchy plugin enable omarchy.workspaces' brings it back)"
    omarchy plugin disable omarchy.workspaces || fail "could not disable omarchy.workspaces"
  else
    warn "kept omarchy.workspaces: the bar shows two workspace widgets. To keep only $plugin_id: omarchy plugin disable omarchy.workspaces (or run this installer again with --replace-widget)"
  fi
fi
omarchy_hooks="$HOME/.config/omarchy/hooks"
for event in post-update post-boot; do
  say "Installing $omarchy_hooks/$event.d/omarchy-workspace-dots.hook"
  install -D -m 755 "$here/hooks/omarchy-workspace-dots.hook" "$omarchy_hooks/$event.d/omarchy-workspace-dots.hook"
done

# --- 3. the agents' hooks ---------------------------------------------------
# One pass per row of lib/agents/registry (lib/install-common.sh:
# install_agent): an agent whose detect names no program on PATH is skipped;
# a hooks file is the user's, so what the merge would add is said and asked
# first, and a file this installer cannot read is left exactly as it is.
# settings.json may be a symlink (e.g. into an encrypted drive shared between
# machines): the file it points at is written, so the link survives.
for a in "${AGENTS[@]}"; do install_agent "$a"; done
[ ${#REG_BAD[@]} = 0 ] || warn "lib/agents/registry: line(s) ${REG_BAD[*]} are not valid rows; ignored"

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

hooks_lines=""
for a in "${AGENTS[@]}"; do
  case ${AGENT_STATE[$a]} in
  added | present) hooks_lines+="  hooks  : ${AGENT_PATHS[$a]}"$'\n' ;;
  declined) hooks_lines+="  hooks  : not added to ${AGENT_PATHS[$a]} (see below)"$'\n' ;;
  unreadable) hooks_lines+="  hooks  : not added to ${AGENT_PATHS[$a]} (see above)"$'\n' ;;
  esac
done
cat <<DONE

Installed ai_dots v1.8.2.
  plugin : $plugin_root  (id $plugin_id; helper, sounds and widget builder run from here)
  widget : $plugin_dir  (built from the stock widget + workspaces-dots.patch)
  sync   : $omarchy_hooks/{post-update,post-boot}.d/omarchy-workspace-dots.hook  (rebuild the widget after an Omarchy update)
${hooks_lines}  state  : $state   (kept as it is)
DONE

if [ ${#old_root[@]} -gt 0 ]; then
  warn "an older install left root-owned files that are no longer used. Remove them with:
  sudo rm -rf ${old_root[*]}"
fi

# Per agent: what to do next once this run has added its hooks (hooks that
# were already there need no next step), or how to add them later.
for a in "${AGENTS[@]}"; do
  load_agent "$a"
  case ${AGENT_STATE[$a]} in
  added) if declare -F install_note >/dev/null; then install_note; fi ;;
  declined) if declare -F install_declined >/dev/null; then install_declined; fi ;;
  esac
done
