# shellcheck shell=bash disable=SC2034  # read by lib/install-common.sh
# Grok Build's part of install.sh and uninstall.sh (lib/install-common.sh:
# load_agent). Definitions only, as an adapter: it may print, never write.
# Grok loads every *.json in ~/.grok/hooks without a trust step; ours is a
# file of its own there, which Grok does not rewrite.
LABEL="Grok Build"
# The events whose hooks can decide a tool call, and why ours are wired on
# the ones we wire. Our hooks print nothing and exit 0: they decide nothing.
DECIDING=(PreToolUse)
DECIDING_NEEDED=(
  "PreToolUse:white again when the next tool starts after a prompt that ended without an event"
)
