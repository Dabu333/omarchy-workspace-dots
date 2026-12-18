# shellcheck shell=bash disable=SC2034,SC2154  # read by lib/install-common.sh, which sets AGENT_PATH, AGENT_TARGET, helper and here
# Claude Code's part of install.sh and uninstall.sh (lib/install-common.sh:
# load_agent). Definitions only, as an adapter: it may print, never write.
LABEL="Claude Code"
# Installs before v1.4 left plain backups beside a linked settings.json
# (lib/install-common.sh: legacy_backups).
LEGACY_BACKUPS=1
# The events whose hooks can decide a tool call, and why ours are wired on
# the ones we wire. Our hooks print nothing and exit 0: they decide nothing.
DECIDING=(PreToolUse PermissionRequest)
DECIDING_NEEDED=(
  "PreToolUse:white again once a prompt was answered (an approval fires no event of its own)"
  "PermissionRequest:yellow while a permission prompt waits"
)

# The hook set relies on PermissionRequest / StopFailure / PostCompact, which
# exist from Claude Code 2.1.241. An older Claude Code installs fine but would
# never light yellow or red, so say so instead of failing.
install_check() {
  local min=2.1.241 ver
  ver=$(claude --version 2>/dev/null | grep -oE '^[0-9]+(\.[0-9]+)+' || true)
  if [ -z "$ver" ]; then
    warn "'claude' not found on PATH; hooks are installed anyway but need Claude Code $min or newer"
  elif [ "$(printf '%s\n' "$min" "$ver" | sort -V | head -n1)" != "$min" ]; then
    warn "Claude Code $ver is older than $min: PermissionRequest/StopFailure/PostCompact hooks will not fire (no yellow/red dots) until you update it"
  fi
  return 0
}

install_question() {
  cat <<ASK

Dots and sounds need $(jq '[.[][].hooks[]] | length' "$WIRING") hooks in $AGENT_PATH, one for each of these Claude Code events:
  $(jq -r 'keys_unsorted | join(", ")' "$WIRING")
Each one runs $helper, which sets the dot of that session's workspace.
Your other settings and hooks stay as they are.
ASK
}

install_note() {
  cat <<DONE

Claude Code sessions that were already running pick the hooks up via the
settings watcher; if unsure, run /hooks inside them or restart them.

Test: in a Claude session on workspace N, ask something trivial. Pill N gets a
white pulsing dot top-left at once and a green one when the turn ends; the
green dot goes away once you have been on workspace N and leave it. Ask for
something that needs permission: the dot turns yellow, and white again the
moment you approve. Dots follow a window you move to another workspace.
DONE
}

install_declined() {
  cat <<NOHOOKS

Dots and sounds need these hooks, and you chose not to add them. To add them
later, put this under "hooks" in $AGENT_PATH, or re-run install.sh and answer y:

$(cat "$WIRING")
NOHOOKS
}
