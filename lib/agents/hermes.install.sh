# shellcheck shell=bash disable=SC2034  # read by lib/install-common.sh
# Hermes's part of install.sh and uninstall.sh (lib/install-common.sh:
# load_agent). Definitions only, as an adapter: it may print, never write.
# Hermes runs a shell hook only after the user has allowed it at a terminal
# prompt, once per pair of event and command, and keeps the answers in its
# own allowlist. Nothing here touches that list or any switch that skips
# the prompt.
LABEL=Hermes
# The event whose shell hook can decide a tool call (its output or exit code
# can block the tool), and why ours is wired on it: for the clarify tool
# alone (the entry's matcher). Our hook prints nothing and exits 0: it
# decides nothing. What Hermes itself does with a pre_tool_call hook that is
# still at work when another session's tool call starts: docs/agents/hermes.md,
# "Limits".
DECIDING=(pre_tool_call)
DECIDING_NEEDED=(
  "pre_tool_call:yellow while a clarify question waits for you; no other event comes when the question opens"
)

install_note() {
  cat <<HERMES

Hermes runs a shell hook only once you have allowed it: the next time you
start hermes in a terminal, it asks "Allow this hook to run? [y/N]" once for
each of the ten new hooks, all of them running omarchy-agent-alert
--agent hermes. Answer y to each. Until then, and in a Hermes session that
was already running before this install, no dot shows. The TUI, the desktop
app and the gateway never ask: they skip a hook that was not allowed yet, so
start hermes once in a terminal first.
HERMES
}
