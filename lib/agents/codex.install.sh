# shellcheck shell=bash disable=SC2034  # read by lib/install-common.sh
# Codex's part of install.sh and uninstall.sh (lib/install-common.sh:
# load_agent). Definitions only, as an adapter: it may print, never write.
# Codex runs a hook only after the user has confirmed it in Codex's own
# review; nothing here touches that. What Codex noted about its review stays
# in its config.toml: that file is Codex's.
LABEL=Codex
# The events whose hooks can decide a tool call, and why ours are wired on
# the ones we wire. Our hooks print nothing and exit 0: they decide nothing.
DECIDING=(PreToolUse PermissionRequest)
DECIDING_NEEDED=(
  "PreToolUse:white again once a prompt was answered; a question of the main thread is yellow"
  "PermissionRequest:yellow while an approval prompt waits"
)

install_note() {
  cat <<CODEX

Codex runs a hook only once you have confirmed it: at its next start Codex
asks you to review the new hooks (later: /hooks inside Codex). They are the
nine entries titled "ai_dots: update the workspace dot". Until then Codex
sessions show no dot.
CODEX
}
