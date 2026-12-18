#!/bin/bash
# Shared helpers for the omarchy-workspace-dots test scripts. Source it.
#
#   WSDOTS_HELPER   helper under test (default: this checkout's bin/omarchy-agent-alert;
#                   the one in ~/.config/omarchy/plugins/dabu333.workspace-dots/bin tests the installed one)
#   XDG_STATE_HOME  where the helper writes agent-alerts.json (leave unset to
#                   test against the real bar)
#
# The scratch window is a `foot` window (app id wsdots-test) that opens
# directly on a workspace no monitor shows, so it never shows on the user's
# screen. Its shell runs a tiny queue: the test drops "<sid> <state>" into a
# file and the window's own shell feeds it to the helper, so the helper
# resolves *that* window through its process tree, exactly as it does for a
# Claude session. A line starting with "!" is run by that shell as a command
# instead (real sessions launched from the window). Nothing here touches the
# user's focus.

WSDOTS_STATE="${XDG_STATE_HOME:-$HOME/.local/state}/omarchy/agent-alerts.json"
WSDOTS_THEME="$HOME/.local/state/omarchy/current/theme"
WSDOTS_RUN="${XDG_RUNTIME_DIR:-/tmp}/wsdots-test"
WSDOTS_APP_ID=wsdots-test
WSDOTS_TESTS_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
WSDOTS_HELPER=${WSDOTS_HELPER:-$(cd "$WSDOTS_TESTS_DIR/.." && pwd)/bin/omarchy-agent-alert}
# No test rings: neither the helper under test nor the installed one, which
# the hooks of the real sessions some tests start call. tests/helper.sh turns
# the sound on for its own sound cases only.
export AGENT_ALERT_SOUND=off

fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
ok()   { printf 'ok: %s\n' "$*"; }
note() { printf '   %s\n' "$*"; }

need() {
  local c
  for c in "$@"; do
    command -v "$c" >/dev/null 2>&1 || fail "missing command: $c"
  done
}

# Poll "$@" (a command) every 100 ms until it succeeds or $1 seconds pass.
# Leaves the elapsed time in ms in WAITED_MS. wait_for <secs> <what> cmd...
# shellcheck disable=SC2034  # the suites read WAITED_MS
wait_for() {
  local secs=$1 start now
  shift 2
  start=$(date +%s%N)
  while :; do
    if "$@"; then
      now=$(date +%s%N)
      WAITED_MS=$(((now - start) / 1000000))
      return 0
    fi
    now=$(date +%s%N)
    if [ $(((now - start) / 1000000)) -ge $((secs * 1000)) ]; then
      WAITED_MS=$(((now - start) / 1000000))
      return 1
    fi
    sleep 0.1
  done
}

# Theme colour by key from colors.toml, e.g. theme_color green -> #9ece6a.
theme_color() {
  local hex
  hex=$(sed -nE "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*[\"']?(#[0-9A-Fa-f]{6}).*/\1/p" "$WSDOTS_THEME/colors.toml" | head -1)
  [ -n "$hex" ] || case $1 in
    yellow) hex="#e0af68" ;; green) hex="#9ece6a" ;; red) hex="#f7768e" ;;
    foreground) hex="#a9b1d6" ;; background) hex="#1a1b26" ;; *) hex="#000000" ;;
  esac
  printf '%s\n' "$hex"
}

# jq, for the repo's wiring (hooks/<agent>-hooks.json): helper_sub is the
# helper's subcommand in a hook command, what stands between the helper's
# name and "||", or the end of a command that runs without a shell.
# tests/capture.sh, tests/replay.sh, tests/codex.sh and tests/adapters.sh
# prepend it.
# shellcheck disable=SC2034  # the suites read it
WSDOTS_HELPER_SUB='def helper_sub: capture("omarchy-agent-alert (?<sub>[a-z-][^|]*?) *(\\|\\||$)").sub;'

# --- state file -------------------------------------------------------------

# The record of Claude Code session $1: under its key "claude:<sid>", or under
# the bare session id (a record written up to v1.6.2).
record() { jq -c --arg s "$1" '.sessions["claude:" + $s] // .sessions[$s] // empty' "$WSDOTS_STATE" 2>/dev/null; }
has_record() { [ -n "$(record "$1")" ]; }
no_record() { [ -z "$(record "$1")" ]; }

# Pipe a payload with session id $1 into the helper with subcommand $2..
# from *this* process (the helper resolves this process's window).
helper_here() {
  local sid=$1
  shift
  printf '{"session_id":"%s"}' "$sid" | "$WSDOTS_HELPER" "$@"
}

# --- hyprland ---------------------------------------------------------------

focused_ws() { hyprctl -j activeworkspace | jq -r '.id'; }
focused_monitor() { hyprctl -j monitors | jq -r '.[] | select(.focused) | .name'; }
# What every monitor shows: "<monitor> <ws>" per line. A special workspace
# (scratchpad) covers a monitor without replacing its workspace.
monitor_workspaces() { hyprctl -j monitors | jq -r '.[] | "\(.name) \(.activeWorkspace.id)"'; }
client_ws() { hyprctl -j clients | jq -r --arg a "$1" '.[] | select(.address == $a) | .workspace.id'; }
client_exists() { [ -n "$(client_ws "$1")" ]; }
client_gone() { [ -z "$(client_ws "$1")" ]; }
# Quickshell form of a hyprctl address: lower-case hex without 0x.
qs_addr() { printf '%s\n' "${1#0x}" | tr 'A-F' 'a-f'; }
# Since Omarchy 4.5 every monitor has its own block of ten workspaces: block
# 0 is 1-10, block 1 is 11-20, ... Its bar shows that block as pills 1-10.
# The block of monitor $1 (default: the focused one), from the file Omarchy
# keeps the assignment in ("<block>\t<connector>\t<description>" per line),
# else from the workspace the monitor shows, as the stock widget does.
monitor_block() {
  local mon=${1:-$(focused_monitor)} block ws
  block=$(awk -F'\t' -v m="$mon" '$2 == m { print $1; exit }' "${XDG_STATE_HOME:-$HOME/.local/state}/omarchy/monitor-workspaces" 2>/dev/null)
  if [ -z "$block" ]; then
    ws=$(hyprctl -j monitors | jq -r --arg m "$mon" '.[] | select(.name == $m) | .activeWorkspace.id')
    block=$(((${ws:-1} - 1) / 10))
  fi
  echo "$block"
}
# The first five workspaces of monitor $1's block (default: the focused
# monitor) that no monitor shows, empty ones first, one per line. Moving a
# window onto any of them changes nothing on the user's screen.
candidate_workspaces() {
  local used shown i base ids
  base=$(($(monitor_block "${1:-}") * 10))
  ids=$(seq $((base + 1)) $((base + 5)))
  used=$(hyprctl -j clients | jq -r '.[].workspace.id' | sort -un)
  shown=$(monitor_workspaces | awk '{ print $2 }')
  for i in $ids; do ! grep -qx "$i" <<<"$shown" && ! grep -qx "$i" <<<"$used" && echo "$i"; done
  for i in $ids; do ! grep -qx "$i" <<<"$shown" && grep -qx "$i" <<<"$used" && echo "$i"; done
}
# A fullscreen window covers the bar of monitor $1 (default: the focused
# one), on its workspace or on a special workspace shown over it.
fullscreen_active() {
  local shown
  # By name: Hyprland 0.57 dropped .specialWorkspace.id, and "" (no special workspace open) names none.
  shown=$(hyprctl -j monitors | jq -c --arg m "${1:-}" '[.[] | select(if $m == "" then .focused else .name == $m end) | .activeWorkspace.name, .specialWorkspace.name]')
  hyprctl -j workspaces | jq -e --argjson s "$shown" 'any(.[]; (.name | IN($s[])) and .hasfullscreen)' >/dev/null
}

# Never act on the user's active window: every dispatcher call names the window.
move_window() { # move_window <addr> <ws>
  hyprctl dispatch "hl.dsp.window.move({ window = \"address:$1\", workspace = \"$2\", follow = false })" >/dev/null
}
close_window() { hyprctl dispatch "hl.dsp.window.close({ window = \"address:$1\" })" >/dev/null; }
# Start a command whose window opens directly on workspace $1, silently: it
# never shows on the user's screen and the focus stays. Hyprland starts it
# with its own environment. exec_on <ws> <command without double quotes>
exec_on() { hyprctl dispatch "hl.dsp.exec_cmd(\"$2\", { workspace = \"$1 silent\" })" >/dev/null; }

# --- scratch window ---------------------------------------------------------

SCRATCH_ADDR=""
scratch_addr() { hyprctl -j clients | jq -r --arg c "$WSDOTS_APP_ID" '.[] | select(.class == $c) | .address' | head -1; }

# Open the scratch window directly on workspace $1, one that no monitor
# shows, and wait for Hyprland to list it there. Sets SCRATCH_ADDR.
scratch_open() {
  need foot
  [ -z "$(scratch_addr)" ] || fail "a $WSDOTS_APP_ID window is already open; close it first"
  mkdir -p "$WSDOTS_RUN"
  rm -f "$WSDOTS_RUN/queue" "$WSDOTS_RUN/done" "$WSDOTS_RUN/scratch.sh"
  : >"$WSDOTS_RUN/done"
  # The queue loop: each line "<sid> <state>" is fed to the helper ("!<cmd>"
  # is eval'd instead), then the line is echoed to the done file so the
  # caller can wait for it. Commands that end in & stay children of this
  # shell, so a helper run from them still resolves this window.
  # The helper writes only below a process of its agent (the identity guard,
  # docs/design.md), and keeps one record per such process. No agent runs
  # here, so each seeded session gets a process of its own to stand for its
  # agent (a sleep, named to the helper through the AGENT_ALERT_AGENT_PID
  # seam); it ends with the window. A real session started through "!<cmd>"
  # has its own agent process and takes no part in this.
  local loop ws
  loop="declare -A host=()
  while :; do
    if [ -s '$WSDOTS_RUN/queue' ]; then
      line=\$(head -1 '$WSDOTS_RUN/queue'); sed -i 1d '$WSDOTS_RUN/queue'
      case \$line in
      '!'*) eval \"\${line#!}\" ;;
      *) set -- \$line
         [ -n \"\${host[\$1]:-}\" ] || { sleep infinity & host[\$1]=\$!; }
         printf '{\"session_id\":\"%s\"}' \"\$1\" | AGENT_ALERT_AGENT_PID=\${host[\$1]} '$WSDOTS_HELPER' \"\$2\" ;;
      esac
      echo \"\$line\" >> '$WSDOTS_RUN/done'
    fi
    sleep 0.05
  done"
  # Hyprland starts the window with its own environment (exec_on), so the
  # loop's script first takes the test's working directory (a relative
  # WSDOTS_HELPER), PATH (claude), AGENT_ALERT_SOUND (silent) and
  # XDG_STATE_HOME (the state file).
  {
    printf 'cd %q || exit 1\nexport PATH=%q AGENT_ALERT_SOUND=off\n' "$PWD" "$PATH"
    if [ -n "${XDG_STATE_HOME:-}" ]; then printf 'export XDG_STATE_HOME=%q\n' "$XDG_STATE_HOME"; else echo 'unset XDG_STATE_HOME'; fi
    printf '%s\n' "$loop"
  } >"$WSDOTS_RUN/scratch.sh"
  exec_on "$1" "foot --app-id $WSDOTS_APP_ID --title 'wsdots test window' -e bash '$WSDOTS_RUN/scratch.sh'"
  wait_for 5 "scratch window" sh -c '[ -n "$(hyprctl -j clients | jq -r --arg c "$1" ".[] | select(.class == \$c) | .address")" ]' _ "$WSDOTS_APP_ID" ||
    fail "the scratch window did not appear within 5 s"
  SCRATCH_ADDR=$(scratch_addr)
  ws=$(client_ws "$SCRATCH_ADDR")
  [ "$ws" = "$1" ] || { close_window "$SCRATCH_ADDR"; fail "the scratch window opened on workspace $ws, not on $1"; }
}

# Run the helper inside the scratch window: scratch_seed <sid> <state>
scratch_seed() {
  local n
  n=$(wc -l <"$WSDOTS_RUN/done" 2>/dev/null || echo 0)
  printf '%s %s\n' "$1" "$2" >>"$WSDOTS_RUN/queue"
  wait_for 5 "seed $1 $2" sh -c '[ "$(wc -l < "$1" 2>/dev/null || echo 0)" -gt "$2" ]' _ "$WSDOTS_RUN/done" "$n" ||
    fail "the scratch window did not run the helper for '$1 $2' within 5 s"
}

# Run a command from the scratch window's shell: scratch_run <command...>
# (one line; end it with & to leave it running in the background there).
scratch_run() {
  local n
  n=$(wc -l <"$WSDOTS_RUN/done" 2>/dev/null || echo 0)
  printf '!%s\n' "$*" >>"$WSDOTS_RUN/queue"
  wait_for 5 "run $*" sh -c '[ "$(wc -l < "$1" 2>/dev/null || echo 0)" -gt "$2" ]' _ "$WSDOTS_RUN/done" "$n" ||
    fail "the scratch window did not run '$*' within 5 s"
}

scratch_close() {
  local a
  a=$(scratch_addr)
  [ -n "$a" ] || return 0
  close_window "$a"
  wait_for 5 "scratch window closed" client_gone "$a" || true
}

# Remove the scratch window and every record it left. Safe to call twice.
scratch_cleanup() {
  scratch_close
  local sid
  for sid in "$@"; do helper_here "$sid" clear; done
  rm -f "$WSDOTS_RUN/queue" "$WSDOTS_RUN/done" "$WSDOTS_RUN/scratch.sh"
}

# --- claude -----------------------------------------------------------------

# An interactive claude in a fresh directory shows the trust dialog; the flag
# lives in ~/.claude.json. Set it for directory $1 only, and remove it again.
claude_trust() {
  local cj="$HOME/.claude.json" tmp
  tmp=$(mktemp)
  jq --arg p "$1" '.projects[$p] = ((.projects[$p] // {}) + {hasTrustDialogAccepted: true})' "$cj" >"$tmp" && cat "$tmp" >"$cj"
  rm -f "$tmp"
}
claude_untrust() {
  local cj="$HOME/.claude.json" tmp
  tmp=$(mktemp)
  [ -f "$cj" ] && jq --arg p "$1" 'del(.projects[$p])' "$cj" >"$tmp" && cat "$tmp" >"$cj"
  rm -f "$tmp"
}

# --- scratch state dir (unit tests) -----------------------------------------

# Point the helper at a throw-away XDG_STATE_HOME. The helper's lock is a
# flock on the state directory in it, so live sessions are not held up.
scratch_state() {
  export XDG_STATE_HOME
  XDG_STATE_HOME=$(mktemp -d "${TMPDIR:-/tmp}/wsdots-state.XXXXXX")
  WSDOTS_STATE="$XDG_STATE_HOME/omarchy/agent-alerts.json"
}
scratch_state_cleanup() { [ -n "${XDG_STATE_HOME:-}" ] && rm -rf "$XDG_STATE_HOME"; }

# Modification time with nanoseconds, so two writes in one second differ.
file_mtime() { stat -c %.9Y "$1" 2>/dev/null || echo 0; }
# Move record $1, and every prompt open in it, $2 seconds into the past
# (simulates an old record).
age() {
  local tmp
  tmp=$(mktemp) && jq --arg s "$1" --argjson d "$2" \
    '(if .sessions | has("claude:" + $s) then "claude:" + $s else $s end) as $k
     | .sessions[$k] |= (.at -= $d | if .open then .open |= map(.at -= $d) else . end)' \
    "$WSDOTS_STATE" >"$tmp" && mv "$tmp" "$WSDOTS_STATE"
}

# --- agent host -------------------------------------------------------------

# The helper writes only below a process of the agent it is called for (the
# identity guard, docs/design.md). A suite that calls it without the
# AGENT_ALERT_AGENT_PID seam runs again, once, as the child of a host named
# claude (bash under that name, as tests/helper.sh case 12b runs herdr), the
# way Claude Code runs its hooks. The host stands above the suite's own
# shell, and so above the window the suite's client map gives that shell:
# the walk that finds the window stops below it. Call it before anything
# else: claude_host "$@"
claude_host() {
  [ -z "${WSDOTS_CLAUDE_HOST:-}" ] || return 0
  local d rc
  d=$(mktemp -d "${TMPDIR:-/tmp}/wsdots-host.XXXXXX") || fail "no temp dir for the claude host"
  ln -s "$BASH" "$d/claude"
  # Two commands per -c, so each bash runs the next as its child instead of
  # exec'ing it; a plain shell between host and suite, so that the suite's
  # parent is no agent (tests/helper.sh takes $PPID for another process).
  WSDOTS_CLAUDE_HOST=$d "$d/claude" -c '"$@"; rc=$?; exit $rc' _ \
    "$BASH" -c '"$@"; rc=$?; exit $rc' _ "$BASH" "$0" "$@"
  rc=$?
  rm -rf "$d"
  exit "$rc"
}
