# shellcheck shell=bash disable=SC2034  # read by lib/install-common.sh
# Antigravity's part of install.sh and uninstall.sh (lib/install-common.sh:
# load_agent). Definitions only, as an adapter: it may print, never write.
# Hooks in the user's own hooks.json run without a review or trust step.
LABEL=Antigravity
# The events whose hooks can decide a tool call. We wire none of them:
# PreInvocation and Stop mark running and done, and our hooks print nothing,
# so they inject no step and keep no turn going.
DECIDING=(PreToolUse)
DECIDING_NEEDED=()

# The record is keyed by rootConversationId, which the payload carries from
# Antigravity CLI 1.5.22 on; an older CLI's hooks write nothing (no dot).
# Both process names are checked: an old `agy` can sit on PATH next to a
# current `antigravity`.
install_check() {
  local min=1.5.22 name ver
  for name in agy antigravity; do
    hash "$name" 2>/dev/null || continue
    ver=$(timeout -k 1 5 "$name" --version </dev/null 2>/dev/null | grep -oE '[0-9]+(\.[0-9]+)+' | head -n1 || true)
    if [ -z "$ver" ]; then
      warn "cannot read the version of '$name'; its hooks need Antigravity CLI $min or newer"
    elif [ "$(printf '%s\n' "$min" "$ver" | sort -V | head -n1)" != "$min" ]; then
      warn "'$name' is Antigravity CLI $ver, older than $min: its sessions show no dot until you update it"
    fi
  done
  return 0
}
