#!/bin/bash
# tests/run-headless.sh — the suites that need no bar, no window and no
# agent session, one after the other, against the checkout's helper (or
# $WSDOTS_HELPER): the fixed ones, then tests/adapters.sh, then
# tests/<agent>.sh for every row of lib/agents/registry that has one. Stops
# at the first that fails. About 140 s at load ~4.
#
#   tests/run-headless.sh
#   WSDOTS_HELPER=~/.config/omarchy/plugins/dabu333.workspace-dots/bin/omarchy-agent-alert tests/run-headless.sh   # the installed copy
set -u
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
need node jq flock patch
export WSDOTS_HELPER
cd "$WSDOTS_TESTS_DIR/.." || exit 1
echo "helper under test: $WSDOTS_HELPER"
# For developers only: installing and using the plugin never needs shellcheck.
if command -v shellcheck >/dev/null; then
  shellcheck bin/omarchy-agent-alert bin/omarchy-workspace-dots-sync hooks/omarchy-workspace-dots.hook install.sh uninstall.sh lib/herdr.sh lib/registry.sh lib/agents/*.sh lib/install-common.sh tests/*.sh || fail shellcheck
  ok shellcheck
else
  note "shellcheck is not installed: skipped"
fi
# shellcheck source=../lib/registry.sh
. lib/registry.sh
registry_rows lib/agents/registry
suites=("node --test tests/agent-alerts.test.js" tests/sync.sh tests/install.sh tests/helper.sh tests/stress.sh tests/replay.sh tests/calibration.sh tests/adapters.sh)
for a in "${AGENTS[@]}"; do
  [ ! -f "tests/$a.sh" ] || suites+=("tests/$a.sh")
done
for suite in "${suites[@]}"; do
  t0=$SECONDS
  out=$($suite 2>&1) || { printf '%s\n' "$out" | tail -20; fail "$suite"; }
  ok "$suite ($((SECONDS - t0)) s)"
done
echo "PASS: tests/run-headless.sh (${#suites[@]} suites)"
