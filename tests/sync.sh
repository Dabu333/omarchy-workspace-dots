#!/bin/bash
# bin/omarchy-workspace-dots-sync against a scratch home, without touching the
# system: what happens to the bar when Omarchy updates its workspace widget.
#
#   (a) Contract: the dots patch applies to the stock widget installed on this
#       machine. Red here means upstream moved an anchor line, before the user
#       notices (skipped when Omarchy is not installed).
#   (b) First run: Workspaces.qml = stock + patch, our three files beside it,
#       stamp "<sha> dots", one shell restart.
#   (c) Nothing changed: exit 0, no restart, no notification.
#   (d) Upstream changed the widget away from our anchors: rebuilt, one restart.
#   (e) Upstream changed an anchor line: exit 3, the stock widget unchanged in
#       the plugin folder (never a broken bar), one notification. Next run
#       (e.g. at login): still exit 3, a reminder, no rebuild, no restart.
#   (f) The patched widget logs a QML error after the restart: exit 3, stock
#       widget installed, a second restart, a notification naming the error.
#   (g) Not installed (no plugin folder): exit 0, nothing written.
#
# `omarchy`, `notify-send` and `quickshell` are fakes on PATH that log their
# calls; the fake quickshell prints $T/qs.log as the shell's log.
set -u
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
need patch sha256sum jq
REPO=$(cd "$WSDOTS_TESTS_DIR/.." && pwd)
SYNC="$REPO/bin/omarchy-workspace-dots-sync"
FIXTURE="$WSDOTS_TESTS_DIR/fixtures/stock-Workspaces-4.5.0.qml"

T=$(mktemp -d "${TMPDIR:-/tmp}/wsdots-sync.XXXXXX")
trap 'rm -rf "$T"' EXIT
export HOME="$T/home" USER=wsdots WSDOTS_SHARE="$REPO" WSDOTS_STOCK="$T/stock/Workspaces.qml" WSDOTS_SETTLE=0
ID=$(jq -r .id "$REPO/manifest.json")
# The sync script names the plugin itself; it must be the manifest's id.
grep -qx "plugin_id=$ID # = \"id\" in manifest.json" "$REPO/bin/omarchy-workspace-dots-sync" ||
  fail "bin/omarchy-workspace-dots-sync does not use the manifest's plugin id $ID"
PLUGIN="$HOME/.config/omarchy/plugins/$ID"
PD="$PLUGIN/build"
LOG="$T/calls.log"; : >"$LOG"; : >"$T/qs.log"
mkdir -p "$T/fake" "$T/stock" "$PLUGIN"

cat >"$T/fake/omarchy" <<FAKE
#!/bin/bash
printf 'omarchy %s\n' "\$*" >>'$LOG'
FAKE
cat >"$T/fake/notify-send" <<FAKE
#!/bin/bash
printf 'notify-send %s\n' "\$*" >>'$LOG'
FAKE
cat >"$T/fake/quickshell" <<FAKE
#!/bin/bash
cat '$T/qs.log'
FAKE
chmod +x "$T"/fake/*
export PATH="$T/fake:$PATH"

restarts() { grep -c '^omarchy restart shell$' "$LOG"; }
notifications() { grep -c '^notify-send ' "$LOG"; }
run_sync() { : >"$LOG"; "$SYNC" "$@" >"$T/out" 2>&1; RC=$?; }
expect_rc() { [ "$RC" = "$1" ] || fail "$2: exit $RC, want $1:
$(cat "$T/out")"; }

# --- (a) contract with the installed Omarchy --------------------------------
installed=${OMARCHY_PATH:-/usr/share/omarchy}/shell/plugins/bar/widgets/Workspaces.qml
if [ -f "$installed" ]; then
  WSDOTS_STOCK="$installed" "$SYNC" --check >"$T/out" 2>&1 ||
    fail "(a) the dots patch does not apply to the installed $installed:
$(cat "$T/out")"
  ok "(a) the dots patch applies to the installed stock widget ($(sha256sum "$installed" | cut -c1-12))"
  cmp -s "$installed" "$FIXTURE" ||
    note "the installed stock widget differs from tests/fixtures/stock-Workspaces-4.5.0.qml; refresh the fixture once verified"
else
  note "(a) skipped: no Omarchy at $installed"
fi

# --- (b) first run ----------------------------------------------------------
cp "$FIXTURE" "$WSDOTS_STOCK"
run_sync
expect_rc 0 "(b)"
patch --fuzz=0 -s -o "$T/expected.qml" "$WSDOTS_STOCK" <"$REPO/plugin/workspaces-dots.patch" >/dev/null
cmp -s "$T/expected.qml" "$PD/Workspaces.qml" || fail "(b) Workspaces.qml is not stock + patch"
for f in AgentAlerts.js AgentAlertState.qml AgentDot.qml; do cmp -s "$REPO/plugin/$f" "$PD/$f" || fail "(b) $f missing or stale"; done
grep -qE '^[0-9a-f]{64} dots$' "$PD/.dots-sync" || fail "(b) stamp is '$(cat "$PD/.dots-sync")'"
[ "$(restarts)" = 1 ] && [ "$(notifications)" = 0 ] || fail "(b) restarts $(restarts), notifications $(notifications); want 1, 0"
ok "(b) first run: stock + patch + our three files, stamp 'dots', one restart"

# --- (c) nothing changed ----------------------------------------------------
before=$(stat -c %Y.%N "$PD/Workspaces.qml")
run_sync
expect_rc 0 "(c)"
[ "$(restarts)" = 0 ] && [ "$(notifications)" = 0 ] || fail "(c) restarts $(restarts), notifications $(notifications); want 0, 0"
[ "$(stat -c %Y.%N "$PD/Workspaces.qml")" = "$before" ] || fail "(c) Workspaces.qml was rewritten"
ok "(c) unchanged stock widget: nothing rewritten, no restart"

# --- (d) upstream change away from the anchors -------------------------------
printf '// an upstream change somewhere else\n' >>"$WSDOTS_STOCK"
run_sync
expect_rc 0 "(d)"
grep -q 'an upstream change somewhere else' "$PD/Workspaces.qml" || fail "(d) the upstream change did not come along"
grep -q 'AgentDot {' "$PD/Workspaces.qml" || fail "(d) the dots are gone"
[ "$(restarts)" = 1 ] || fail "(d) restarts $(restarts), want 1"
ok "(d) upstream change elsewhere: comes along automatically, dots kept, one restart"

# --- (e) upstream change at an anchor -----------------------------------------
sed -i 's/^        required property int modelData$/        required property var modelData/' "$WSDOTS_STOCK"
grep -q 'required property var modelData' "$WSDOTS_STOCK" || fail "(e) could not prepare the drifted stock widget"
run_sync
expect_rc 3 "(e)"
cmp -s "$WSDOTS_STOCK" "$PD/Workspaces.qml" || fail "(e) the plugin folder does not hold the unchanged stock widget"
grep -qE '^[0-9a-f]{64} stock$' "$PD/.dots-sync" || fail "(e) stamp is '$(cat "$PD/.dots-sync")'"
[ "$(restarts)" = 1 ] && [ "$(notifications)" = 1 ] || fail "(e) restarts $(restarts), notifications $(notifications); want 1, 1"
grep -q 'Workspace dots are off' "$LOG" || fail "(e) the notification does not say the dots are off: $(grep notify-send "$LOG")"
run_sync
expect_rc 3 "(e, next login)"
[ "$(restarts)" = 0 ] && [ "$(notifications)" = 1 ] || fail "(e, next login) restarts $(restarts), notifications $(notifications); want 0, 1"
WSDOTS_STOCK="$WSDOTS_STOCK" "$SYNC" --check >/dev/null 2>&1; [ $? = 3 ] || fail "(e) --check does not report the drift"
ok "(e) anchor changed upstream: stock widget (no dots, never broken), notification; at the next login a reminder only"

# --- (f) the patched widget fails to load --------------------------------------
cp "$FIXTURE" "$WSDOTS_STOCK"
printf '  WARN scene: file://%s/Workspaces.qml:12: ReferenceError: agents is not defined\n' "$PD" >"$T/qs.log"
run_sync
expect_rc 3 "(f)"
cmp -s "$WSDOTS_STOCK" "$PD/Workspaces.qml" || fail "(f) the plugin folder does not hold the stock widget"
[ "$(restarts)" = 2 ] && [ "$(notifications)" = 1 ] || fail "(f) restarts $(restarts), notifications $(notifications); want 2, 1"
grep -q 'ReferenceError' "$LOG" || fail "(f) the notification does not name the error"
# The two warnings every plugin gets are not errors.
printf '  WARN quickshell.qmlscanner: Module path "%s" is outside of the config folder.\n  WARN scene: QML ShellIpc at file://%s/Workspaces.qml[238:3]: Handler was registered but will not be used because another handler is registered for target omarchy.workspaces\n' "$PD" "$PD" >"$T/qs.log"
run_sync --force
expect_rc 0 "(f, harmless warnings)"
ok "(f) QML error after the restart: back to the stock widget, notification names it; the usual plugin warnings do not count"

# --- (g) not installed -------------------------------------------------------
rm -rf "$PLUGIN"
run_sync
expect_rc 0 "(g)"
[ ! -e "$PLUGIN" ] && [ "$(restarts)" = 0 ] || fail "(g) wrote $PLUGIN or restarted the shell"
ok "(g) no plugin folder: nothing to do"

echo PASS
