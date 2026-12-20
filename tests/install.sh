#!/bin/bash
# shellcheck disable=SC2012  # ls only counts backup files the test named itself
# install.sh / uninstall.sh against a scratch home, without touching the system.
#
# HOME, XDG_STATE_HOME and XDG_RUNTIME_DIR point into a temp dir; `sudo`,
# `omarchy`, `hyprctl` and `claude` are fakes on PATH that log their calls
# (the fake omarchy keeps a tiny plugin registry, so enable/disable behave).
# The plugin folder that `omarchy plugin add` makes is pre-created as a copy
# of this repo's installed files, and the installer is run from there. The scratch settings.json is a symlink into a second directory, as
# on the desktop machine, and starts with a foreign hook plus a stale v1.0
# wiring of ours (plain command form, an event we no longer use). Asserts,
# after one and after two installer runs: the link is still a link, the file
# it points at is mode 0600, exactly the ten events of hooks/claude-hooks.json
# carry exactly one hook of ours each in the hardened form, the foreign hook
# and everything else in the file survive, the state file is {"sessions":{}}
# (created, mode 600) with no temp files next to it, an old ~/.local/bin copy is gone, the
# plugin's build/ holds the stock widget patched with the dots plus our three files,
# the two Omarchy hooks that rebuild it after an update are in place, the
# hooks name the helper in the plugin folder, and sudo was never called. Then
# the uninstaller: our hooks gone, foreign hook and the rest intact, link
# still a link, no sudo, stock widget
# re-enabled, build/ / Omarchy hooks / state file / temp files gone, no
# lock file in the runtime directory, a live state and a staged file left byte
# for byte by the installer, a busy state left alone by the uninstaller, the
# plugin folder itself kept (that is `omarchy plugin remove`), a settings
# backup left behind. Then: the installer refuses without the plugin folder
# and from a folder that is not the plugin folder, and it swaps an old <user>.workspaces clone for the plugin. Before all that,
# the question the installer asks before it changes settings.json: refused
# without a terminal unless --yes (--replace-widget alone is no answer to
# it); n and Enter leave the file alone (none is created) and print the block
# to paste; y adds the hooks; a run with nothing to add asks nothing. Another
# workspace widget in the bar is replaced only on --replace-widget or a yes on
# the terminal, never on --yes alone (which asks nothing, on a terminal too),
# and uninstall takes away only a stock widget it brought back itself. At the end: a backup that cannot be written stops both
# scripts before the original changes. Exit 0 when everything holds.
set -u
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
need jq flock script
REPO=$(cd "$WSDOTS_TESTS_DIR/.." && pwd)

T=$(mktemp -d "${TMPDIR:-/tmp}/wsdots-install.XXXXXX")
trap 'rm -rf "$T"' EXIT
export HOME="$T/home" XDG_STATE_HOME="$T/home/.local/state" XDG_RUNTIME_DIR="$T/run" USER=wsdots
# The stock widget the dots patch is built against: a copy of the one this
# repo was last verified on (the test does not depend on the installed Omarchy).
export WSDOTS_STOCK="$WSDOTS_TESTS_DIR/fixtures/stock-Workspaces-4.5.0.qml"
mkdir -p "$HOME/.claude" "$HOME/.local/bin" "$T/drive" "$T/run" "$T/fake"
WSDOTS_STATE="$XDG_STATE_HOME/omarchy/agent-alerts.json"
LOG="$T/calls.log"; : >"$LOG"

# --- fakes ------------------------------------------------------------------
cat >"$T/fake/sudo" <<FAKE
#!/bin/bash
printf 'sudo %s\n' "\$*" >>'$LOG'
FAKE
cat >"$T/fake/hyprctl" <<FAKE
#!/bin/bash
printf 'hyprctl %s\n' "\$*" >>'$LOG'
FAKE
cat >"$T/fake/claude" <<FAKE
#!/bin/bash
echo '2.1.258 (Claude Code)'
FAKE
REG="$T/plugins.json"
ID=$(jq -r .id "$REPO/manifest.json")
PLUGIN="$HOME/.config/omarchy/plugins/$ID"
mkdir -p "$PLUGIN" && cp -r "$REPO"/{manifest.json,install.sh,uninstall.sh,Workspaces.qml,bin,lib,hooks,plugin,assets} "$PLUGIN/"
printf '[{"id":"omarchy.workspaces","enabled":true},{"id":"%s","enabled":false,"clonedFrom":"omarchy.workspaces"}]\n' "$ID" >"$REG"
cat >"$T/fake/omarchy" <<FAKE
#!/bin/bash
printf 'omarchy %s\n' "\$*" >>'$LOG'
reg='$REG'
# Omarchy's clone rules (PluginRegistry.qml): enabling a clone takes its
# source's place when the source is in the bar (the source leaves), else it
# is added next to it; enabling a built-in puts an active clone of it away;
# disabling an active clone brings its source back in its place.
[ "\$1 \$2" = "plugin disable" ] && grep -qxF -- "\$3" '$T/fail-disable' 2>/dev/null && exit 1
reg_jq() { jq --arg id "\$1" "\$2" "\$reg" >"\$reg.tmp" && mv "\$reg.tmp" "\$reg"; }
case "\$1 \$2" in
  "plugin list") [ "\${3:-}" = --json ] && cat "\$reg"; exit 0 ;;
  "plugin enable") reg_jq "\$3" '(map(select(.id == \$id))[0].clonedFrom // "") as \$src
    | map(if .id == \$id then .enabled = true
          elif \$src != "" and .id == \$src then .enabled = false
          elif (\$id | startswith("omarchy.")) and (.clonedFrom // "") == \$id then .enabled = false
          else . end)' ;;
  "plugin disable") reg_jq "\$3" '(map(select(.id == \$id and .enabled))[0].clonedFrom // "") as \$src
    | map(if .id == \$id then .enabled = false
          elif \$src != "" and .id == \$src then .enabled = true
          else . end)' ;;
  "restart shell"|"pkg add") ;;
  *) echo "fake omarchy: unexpected: \$*" >&2; exit 1 ;;
esac
FAKE
chmod +x "$T"/fake/*
# No other agent until its part at the end: an agent of the registry found
# on this machine's PATH (codex, say) would add a question to every run
# above it. A PATH folder that holds one of the registry's detect programs
# is replaced by one of links to all else in it.
unset CODEX_HOME
DETECT=$(. "$REPO/lib/registry.sh"; registry_rows "$REPO/lib/agents/registry"
  for a in "${AGENTS[@]}"; do [ "${REG_DETECT[$a]}" = - ] || tr ',' '\n' <<<"${REG_DETECT[$a]}"; done)
PATH=$(n=0; tr ':' '\n' <<<"$PATH" | while IFS= read -r d; do
  hit=""
  for p in $DETECT; do [ ! -x "$d/$p" ] || hit=1; done
  if [ -n "$hit" ]; then
    n=$((n + 1)); mkdir "$T/path$n"; cp -s "$d"/* "$T/path$n/" 2>/dev/null
    for p in $DETECT; do rm -f "$T/path$n/$p"; done
    d="$T/path$n"
  fi
  printf '%s\n' "$d"
done | paste -sd:)
export PATH="$T/fake:$PATH"

# --- scratch settings: symlink, foreign hooks, stale wirings of ours --------
# The stale ones are forms older releases wrote; the hook that wraps the
# helper in a command of the user's own is foreign and must stay.
cat >"$T/drive/settings.json" <<'JSON'
{
  "model": "opus",
  "permissions": { "allow": ["Bash(ls:*)"] },
  "hooks": {
    "SessionStart": [ { "hooks": [ { "type": "command", "command": "bash /home/u/.claude/hooks/herdr-agent-state.sh session" },
                                   { "type": "command", "command": "my-wrapper && /usr/local/bin/omarchy-agent-alert running" } ] } ],
    "Notification": [ { "hooks": [ { "type": "command", "command": "/usr/local/bin/omarchy-agent-alert input", "timeout": 10 },
                                   { "type": "command", "command": "notify-send foreign" } ] } ],
    "SubagentStop": [ { "hooks": [ { "type": "command", "command": "~/.local/bin/omarchy-agent-alert done" } ] },
                     { "hooks": [ { "type": "command", "command": "[ -x /usr/local/bin/omarchy-agent-alert ] && /usr/local/bin/omarchy-agent-alert done || true" } ] } ]
  }
}
JSON
chmod 644 "$T/drive/settings.json"
ln -s "$T/drive/settings.json" "$HOME/.claude/settings.json"
SETTINGS="$HOME/.claude/settings.json"
echo old >"$HOME/.local/bin/omarchy-agent-alert"; echo old >"$HOME/.local/bin/omarchy-agent-alert.bak.1"
# Backups of the user's own next to the real file: never the installer's to prune.
echo '{"mine":1}' >"$T/drive/settings.json.bak.mine"; echo '{"mine":2}' >"$T/drive/settings.json.bak.original"
# A backup an installer up to v1.7.2 wrote (<file>.bak.<epoch>): not pruned.
echo '{"old":1}' >"$T/drive/settings.json.bak.200"
# A backup a pre-v1.4 installer left beside the link, outside the drive.
echo '{}' >"$SETTINGS.bak.100"
# No state file yet: the first installer run creates it.

EXPECTED=$(jq -r 'keys_unsorted[]' "$REPO/hooks/claude-hooks.json" | sort)
# shellcheck disable=SC2088  # the hook text holds a literal ~
HELPER_IN_HOOK="~/.config/omarchy/plugins/$ID/bin/omarchy-agent-alert"
HARDENED="^\\[ -x $HELPER_IN_HOOK \\] && $HELPER_IN_HOOK (running|input|done|error|clear) \\|\\| true\$"
ours() { jq -r '[.hooks // {} | to_entries[] | .key as $e | .value[] | .hooks[] | select(.command | test("omarchy-agent-alert") and (test("^my-wrapper") | not)) | "\($e)\t\(.command)"] | .[]' "$SETTINGS"; }
WRAPPER='[{"type":"command","command":"bash /home/u/.claude/hooks/herdr-agent-state.sh session"},{"type":"command","command":"my-wrapper && /usr/local/bin/omarchy-agent-alert running"}]'


check_installed() {
  local run=$1 lines
  [ -L "$SETTINGS" ] || fail "run $run: settings.json is no longer a symlink"
  [ "$(readlink -f "$SETTINGS")" = "$T/drive/settings.json" ] || fail "run $run: symlink target changed"
  [ "$(stat -c %a "$T/drive/settings.json")" = 600 ] || fail "run $run: settings mode is $(stat -c %a "$T/drive/settings.json"), want 600"
  lines=$(ours)
  [ "$(printf '%s\n' "$lines" | cut -f1 | sort)" = "$EXPECTED" ] || fail "run $run: our hooks are on the wrong events:
$lines"
  [ "$(printf '%s\n' "$lines" | wc -l)" = 10 ] || fail "run $run: expected 10 hooks of ours, got $(printf '%s\n' "$lines" | wc -l)"
  while IFS=$'\t' read -r ev cmd; do
    [[ $cmd =~ $HARDENED ]] || fail "run $run: $ev hook is not in the hardened form: $cmd"
  done <<<"$lines"
  jq -e '.hooks.Notification[] | select(.hooks[].command | test("omarchy-agent-alert")) | .matcher | test("permission_prompt")' "$SETTINGS" >/dev/null || fail "run $run: Notification hook lost its matcher"
  [ "$(jq -c '.hooks.SessionStart[0].hooks' "$SETTINGS")" = "$WRAPPER" ] || fail "run $run: foreign SessionStart hooks changed (the wrapper of the helper is the user's): $(jq -c .hooks.SessionStart "$SETTINGS")"
  [ "$(jq -r '.model, .permissions.allow[0]' "$SETTINGS" | paste -sd,)" = "opus,Bash(ls:*)" ] || fail "run $run: other settings changed"
  [ "$(jq -c . "$WSDOTS_STATE")" = '{"sessions":{}}' ] || fail "run $run: state file is $(cat "$WSDOTS_STATE")"
  [ "$(stat -c %a "$WSDOTS_STATE")" = 600 ] || fail "run $run: state file mode is $(stat -c %a "$WSDOTS_STATE")"
  ! compgen -G "$XDG_STATE_HOME/omarchy/.agent-alerts.*" >/dev/null || fail "run $run: temp files left in state dir"
  [ ! -e "$HOME/.local/bin/omarchy-agent-alert" ] && [ ! -e "$HOME/.local/bin/omarchy-agent-alert.bak.1" ] || fail "run $run: old ~/.local/bin helper copies remain"
  local pd="$PLUGIN/build" f
  patch --fuzz=0 -s -o "$T/expected.qml" "$WSDOTS_STOCK" <"$REPO/plugin/workspaces-dots.patch" >/dev/null || fail "run $run: the patch does not apply to the fixture"
  cmp -s "$T/expected.qml" "$pd/Workspaces.qml" || fail "run $run: build/ does not hold the patched stock widget"
  for f in AgentAlerts.js AgentAlertState.qml AgentDot.qml; do
    cmp -s "$REPO/plugin/$f" "$pd/$f" || fail "run $run: build/ lacks the current $f"
  done
  grep -q ' dots$' "$pd/.dots-sync" || fail "run $run: sync stamp is '$(cat "$pd/.dots-sync" 2>/dev/null)', want '<sha> dots'"
  for f in post-update post-boot; do
    [ -x "$HOME/.config/omarchy/hooks/$f.d/omarchy-workspace-dots.hook" ] || fail "run $run: Omarchy $f hook missing or not executable"
  done
  jq -e --arg id "$ID" 'any(.[]; .id == $id and .enabled)' "$REG" >/dev/null || fail "run $run: plugin not enabled"
  ! grep -q '^sudo' "$LOG" || fail "run $run: the installer called sudo: $(grep '^sudo' "$LOG")"
  [ -x "$PLUGIN/bin/omarchy-agent-alert" ] && [ -f "$PLUGIN/lib/herdr.sh" ] && [ -f "$PLUGIN/lib/agents/claude.sh" ] && [ -f "$PLUGIN/assets/sounds/done.mp3" ] || fail "run $run: the plugin folder lacks the helper, its herdr support, the Claude Code adapter or the sounds"
  grep -q "^  plugin : $PLUGIN " "$T/install.$run.out" || fail "run $run: the summary does not name the plugin folder"
  # install.sh names its version in plain text: it must be manifest.json's
  # (the line whole; `script` ends it with a carriage return)
  tr -d '\r' <"$T/install.$run.out" | grep -qxF "Installed ai_dots v$(jq -r .version "$REPO/manifest.json")." ||
    fail "run $run: the version install.sh names is not manifest.json's ($(jq -r .version "$REPO/manifest.json")): $(grep 'Installed ai_dots' "$T/install.$run.out")"
  [ "$(ls "$T/drive"/settings.json.ai-dots.bak.[0-9]* 2>/dev/null | wc -l)" = 1 ] || fail "run $run: expected 1 backup next to the link target, got: $(ls "$T/drive")"
  [ "$(ls -d "$HOME/.claude"/settings.json.bak.* | paste -sd' ')" = "$SETTINGS.bak.100" ] || fail "run $run: a backup was written beside the link: $(ls "$HOME/.claude")"
  [ -f "$SETTINGS.bak.100" ] || fail "run $run: the pre-v1.4 backup beside the link was removed"
  grep -q "older backups of your linked settings.json" "$T/install.$run.out" || fail "run $run: no warning about the pre-v1.4 backup beside the link"
  [ "$(jq -r '[.hooks.Notification[].hooks[].command | select(test("notify-send"))] | length' "$SETTINGS")" = 1 ] ||
    fail "run $run: the foreign hook that shared a group with ours is gone: $(jq -c .hooks.Notification "$SETTINGS")"
  ok "install run $run: symlink kept, mode 600, 10 hardened hooks, foreign hook intact, state file empty and private, plugin built from stock + patch, update hooks in place, no sudo"
}

# --- no terminal to ask on, and no --yes: refuse before changing anything ------
cp "$T/drive/settings.json" "$T/before.json"
if "$PLUGIN/install.sh" </dev/null >"$T/install.notty.out" 2>&1; then fail "install.sh ran without a terminal and without --yes"; fi
grep -q -- '--yes' "$T/install.notty.out" || fail "no terminal: the error does not name --yes:
$(cat "$T/install.notty.out")"
cmp -s "$T/before.json" "$T/drive/settings.json" || fail "no terminal: settings.json changed"
[ ! -s "$LOG" ] || fail "no terminal: the installer already acted: $(cat "$LOG")"
[ -f "$HOME/.local/bin/omarchy-agent-alert" ] || fail "no terminal: the old helper copy was already removed"
[ -z "$(ls "$T/drive"/settings.json.ai-dots.bak.[0-9]* 2>/dev/null)" ] || fail "no terminal: a backup was written"
ok "no terminal and no --yes: refused before any change, pointing at --yes"
# --replace-widget is consent for the widget only, never for the hooks.
if "$PLUGIN/install.sh" --replace-widget </dev/null >"$T/install.notty2.out" 2>&1; then fail "install.sh ran without a terminal on --replace-widget alone"; fi
grep -q -- '--yes' "$T/install.notty2.out" || fail "no terminal, --replace-widget alone: the error does not name --yes"
[ ! -s "$LOG" ] || fail "no terminal, --replace-widget alone: the installer already acted: $(cat "$LOG")"
"$PLUGIN/install.sh" --help | grep -q -- '--replace-widget' || fail "--help does not name --replace-widget"
ok "no terminal, --replace-widget alone: refused before any change; --help names it"

# --- asked on a terminal, answered n: settings.json stays, the rest installs --
# `script` gives the installer a terminal on stdin and types the answer.
printf 'n\n' | script -qec "'$PLUGIN/install.sh'" /dev/null >"$T/install.no.out" 2>&1 || fail "install.sh answered n failed:
$(cat "$T/install.no.out")"
grep -q 'Add the hooks? \[y/N\]' "$T/install.no.out" || fail "answer n: the question was not asked:
$(cat "$T/install.no.out")"
grep -q '10 hooks' "$T/install.no.out" || fail "answer n: the text before the question does not say how many hooks"
grep -q 'UserPromptSubmit, PreToolUse, PostToolUse, PostToolUseFailure, PermissionRequest, Notification, Stop, StopFailure, PostCompact, SessionEnd' "$T/install.no.out" ||
  fail "answer n: the text before the question does not name the ten events"
grep -q "runs $PLUGIN/bin/omarchy-agent-alert" "$T/install.no.out" || fail "answer n: the text does not say what the hooks run"
grep -q "backup.*$T/drive/settings.json.ai-dots.bak\." "$T/install.no.out" || fail "answer n: the text does not name the backup"
cmp -s "$T/before.json" "$T/drive/settings.json" || fail "answer n: settings.json changed"
[ "$(stat -c %a "$T/drive/settings.json")" = 644 ] || fail "answer n: settings mode changed"
[ -z "$(ls "$T/drive"/settings.json.ai-dots.bak.[0-9]* 2>/dev/null)" ] || fail "answer n: a backup was written"
[ "$(jq -c . "$WSDOTS_STATE")" = '{"sessions":{}}' ] && [ -f "$PLUGIN/build/Workspaces.qml" ] || fail "answer n: the install did not carry on (state, widget)"
grep -q 're-run install.sh and answer y' "$T/install.no.out" || fail "answer n: the end does not say how to add the hooks later"
# The block to paste: hooks/claude-hooks.json as it is, after that hint.
tr -d '\r' <"$T/install.no.out" | sed -n '/re-run install.sh and answer y/,$p' | grep -Fxq -f "$REPO/hooks/claude-hooks.json" || fail "answer n: hooks/claude-hooks.json is not printed"
[ "$(tr -d '\r' <"$T/install.no.out" | grep -Fx -f "$REPO/hooks/claude-hooks.json" | grep -c 'omarchy-agent-alert')" = 10 ] || fail "answer n: the printed block does not hold the ten hook commands"
ok "answer n: asked with count, events, command and backup; settings.json byte-identical, no backup, install carried on, block to paste printed"

for run in 1 2; do
  [ "$run" = 2 ] && sleep 1   # distinct backup timestamp
  # Run 1 is asked on a terminal and answers y. Run 2 has nothing to add, so
  # it must not ask: its `script` gets no answer to give.
  if [ "$run" = 1 ]; then answer='y\n'; else answer=''; fi
  printf '%b' "$answer" | script -qec "'$PLUGIN/install.sh'" /dev/null >"$T/install.$run.out" 2>&1 || fail "install.sh run $run failed:
$(cat "$T/install.$run.out")"
  if [ "$run" = 1 ]; then
    grep -q 'Add the hooks? \[y/N\]' "$T/install.1.out" || fail "run 1: the question was not asked"
    grep -q 'settings watcher' "$T/install.1.out" || fail "run 1: no note on the hooks just added"
  else
    ! grep -q 'Add the hooks?' "$T/install.2.out" || fail "run 2: asked although nothing would change"
    # nothing added, so nothing to do next: no note, but the summary names the hooks
    ! grep -q 'settings watcher' "$T/install.2.out" || fail "run 2: the note for newly added hooks is printed although none were added"
    grep -q "^  hooks  : $SETTINGS" "$T/install.2.out" || fail "run 2: the summary does not name the hooks"
  fi
  check_installed "$run"
  [ "$run" = 1 ] && cp "$T/drive/settings.json" "$T/after-run-1.json"
done
cmp -s "$T/after-run-1.json" "$T/drive/settings.json" || fail "second run changed settings.json:
$(diff "$T/after-run-1.json" "$T/drive/settings.json")"
ok "second run: settings.json byte-identical to the first"

! grep -q '^omarchy plugin clone' "$LOG" || fail "the installer still clones the stock plugin"
[ "$(grep -c "^omarchy plugin enable $ID\$" "$LOG")" = 1 ] || fail "the plugin was not enabled exactly once over three runs"
[ "$(grep -c '^omarchy restart shell$' "$LOG")" = 3 ] || fail "shell not restarted once per run (answer n, run 1, run 2)"

# --- the installer never deletes or overwrites state ---------------------------
# No lock is held. A file a helper has staged and a state file with a live
# session in it are both the helpers': the installer leaves them byte for byte.
echo staged >"$XDG_STATE_HOME/omarchy/.agent-alerts.999"
echo '{"sessions":{"live":{"state":"running","ws":[2],"at":1}}}' >"$WSDOTS_STATE"
cp "$WSDOTS_STATE" "$T/state.before"
"$PLUGIN/install.sh" --yes >"$T/install.keep.out" 2>&1 || fail "install.sh over a live state failed:
$(cat "$T/install.keep.out")"
cmp -s "$T/state.before" "$WSDOTS_STATE" || fail "live state: the installer changed the state file: $(cat "$WSDOTS_STATE")"
[ "$(cat "$XDG_STATE_HOME/omarchy/.agent-alerts.999" 2>/dev/null)" = staged ] || fail "live state: the installer removed or changed a helper's staged file"
[ "$(cd "$XDG_STATE_HOME/omarchy" && compgen -G '.agent-alerts.*' | paste -sd' ')" = .agent-alerts.999 ] ||
  fail "live state: the installer left a file of its own: $(ls -A "$XDG_STATE_HOME/omarchy")"
grep -q "state  : $WSDOTS_STATE   (kept as it is)" "$T/install.keep.out" || fail "live state: the summary does not say the state is kept:
$(grep 'state  :' "$T/install.keep.out")"
! grep -qiE 'reset|busy' "$T/install.keep.out" || fail "live state: the installer still talks of a reset or a busy state:
$(grep -iE 'reset|busy' "$T/install.keep.out")"
ok "live state: staged file and state file byte-identical after an install, nothing of the installer's left"
# A missing state file is created empty, mode 600; the staged file stays.
rm -f "$WSDOTS_STATE"
"$PLUGIN/install.sh" --yes >"$T/install.new.out" 2>&1 || fail "install.sh without a state file failed:
$(cat "$T/install.new.out")"
[ "$(cat "$WSDOTS_STATE" 2>/dev/null)" = '{"sessions":{}}' ] || fail "no state file: the installer wrote '$(cat "$WSDOTS_STATE" 2>/dev/null)'"
[ "$(stat -c %a "$WSDOTS_STATE")" = 600 ] || fail "no state file: created with mode $(stat -c %a "$WSDOTS_STATE")"
[ "$(cd "$XDG_STATE_HOME/omarchy" && compgen -G '.agent-alerts.*' | paste -sd' ')" = .agent-alerts.999 ] ||
  fail "no state file: staged files are now: $(ls -A "$XDG_STATE_HOME/omarchy")"
ok "no state file: created as {\"sessions\":{}}, mode 600; the staged file stays"
rm -f "$XDG_STATE_HOME/omarchy/.agent-alerts.999"

# The uninstaller must also remove temp files a killed helper left behind.
echo garbage >"$XDG_STATE_HOME/omarchy/.agent-alerts.left"   # for the uninstaller to remove
: >"$LOG"; sleep 1
"$PLUGIN/uninstall.sh" >"$T/uninstall.out" 2>&1 || fail "uninstall.sh failed:
$(cat "$T/uninstall.out")"
[ -L "$SETTINGS" ] || fail "uninstall: settings.json is no longer a symlink"
[ "$(stat -c %a "$T/drive/settings.json")" = 600 ] || fail "uninstall: settings mode is $(stat -c %a "$T/drive/settings.json")"
[ -z "$(ours)" ] || fail "uninstall: our hooks remain:
$(ours)"
[ "$(jq -c '.hooks.SessionStart' "$SETTINGS")" = "[{\"hooks\":$WRAPPER}]" ] || fail "uninstall: foreign SessionStart hooks changed: $(jq -c .hooks.SessionStart "$SETTINGS")"
[ "$(jq -r '.hooks | keys | join(",")' "$SETTINGS")" = Notification,SessionStart ] || fail "uninstall: leftover empty events: $(jq -c '.hooks | keys' "$SETTINGS")"
[ "$(jq -c '.hooks.Notification' "$SETTINGS")" = '[{"hooks":[{"type":"command","command":"notify-send foreign"}]}]' ] ||
  fail "uninstall: the foreign hook in our group: $(jq -c '.hooks.Notification' "$SETTINGS")"
[ "$(jq -r '.model, .permissions.allow[0]' "$SETTINGS" | paste -sd,)" = "opus,Bash(ls:*)" ] || fail "uninstall: other settings changed"
! grep -q '^sudo' "$LOG" || fail "uninstall: called sudo: $(grep '^sudo' "$LOG")"
[ -x "$PLUGIN/bin/omarchy-agent-alert" ] || fail "uninstall: removed the helper from the plugin folder"
! grep -q '^omarchy plugin enable omarchy.workspaces' "$LOG" || fail "uninstall: enabled the stock widget again, which moves it from its restored place"
jq -e --arg id "$ID" 'any(.[]; .id == "omarchy.workspaces" and .enabled) and any(.[]; .id == $id and (.enabled | not))' "$REG" >/dev/null || fail "uninstall: plugin registry: $(cat "$REG")"
[ ! -e "$PLUGIN/build" ] || fail "uninstall: build/ remains"
[ -f "$PLUGIN/manifest.json" ] || fail "uninstall: removed the plugin folder; that is omarchy plugin remove's job"
grep -q "omarchy plugin remove $ID" "$T/uninstall.out" || fail "uninstall: does not point at omarchy plugin remove"
[ -z "$(ls "$HOME/.config/omarchy/hooks"/*.d/omarchy-workspace-dots.hook 2>/dev/null)" ] || fail "uninstall: Omarchy hooks remain"
[ ! -e "$WSDOTS_STATE" ] || fail "uninstall: state file remains"
! compgen -G "$XDG_STATE_HOME/omarchy/.agent-alerts.*" >/dev/null || fail "uninstall: temp files remain"
! compgen -G "$XDG_RUNTIME_DIR/omarchy-agent-alert*" >/dev/null || fail "a lock file was created in the runtime directory"
[ "$(ls "$T/drive"/settings.json.ai-dots.bak.[0-9]* | wc -l)" = 2 ] || fail "uninstall: expected 2 backups next to the link target (run 1, uninstall), got $(ls "$T/drive")"
# A third change keeps the newest two. A name that only starts like ours
# (a blank and more after the epoch) is not pruned either.
echo '{"mine":3}' >"$T/drive/settings.json.ai-dots.bak.1 2"
sleep 1; "$PLUGIN/install.sh" --yes >"$T/install.x.out" 2>&1 || fail "re-install failed: $(cat "$T/install.x.out")"
n=0; for b in "$T/drive"/settings.json.ai-dots.bak.[0-9]*; do [[ ${b##*.bak.} =~ ^[0-9]+$ ]] && n=$((n + 1)); done
[ "$n" = 2 ] || fail "a third change: expected the newest 2 backups, got $(ls "$T/drive")"
[ "$(cat "$T/drive/settings.json.bak.mine" "$T/drive/settings.json.bak.original" "$T/drive/settings.json.bak.200" "$T/drive/settings.json.ai-dots.bak.1 2" 2>/dev/null | paste -sd' ')" = '{"mine":1} {"mine":2} {"old":1} {"mine":3}' ] ||
  fail "pruning the backups removed a .bak file that is not the installer's: $(ls "$T/drive")"
rm -f "$T/drive/settings.json.ai-dots.bak.1 2"
"$PLUGIN/uninstall.sh" >"$T/uninstall.out" 2>&1 || fail "uninstall.sh failed: $(cat "$T/uninstall.out")"
grep -q '^omarchy restart shell$' "$LOG" || fail "uninstall: shell not restarted"
ok "uninstall: our hooks gone, foreign hooks intact (own group, shared group, a wrapper of the helper), symlink kept, no sudo, build/Omarchy hooks/state/temp removed, no lock file, plugin folder kept, backups next to the target, newest 2 kept, the user's own .bak files left"

# --- the uninstaller removes state only under the helpers' lock ----------------
# A helper holding the lock (a flock on the state directory) has its staged
# file there. The uninstaller waits 10 s for the lock; without it, it removes
# nothing there, says so and names the command.
"$PLUGIN/install.sh" --yes >"$T/install.y.out" 2>&1 || fail "re-install failed: $(cat "$T/install.y.out")"
echo staged >"$XDG_STATE_HOME/omarchy/.agent-alerts.999"
echo '{"sessions":{"live":{"state":"running","ws":[2],"at":1}}}' >"$WSDOTS_STATE"
echo dropped >"$XDG_STATE_HOME/omarchy/agent-alert.log"
( flock 9; exec sleep 60 ) 9<"$XDG_STATE_HOME/omarchy" & HOLD=$!   # exec: killing it frees the lock
sleep 0.3
"$PLUGIN/uninstall.sh" >"$T/uninstall.busy.out" 2>&1 || fail "uninstall.sh with a busy state failed:
$(cat "$T/uninstall.busy.out")"
kill "$HOLD" 2>/dev/null; wait "$HOLD" 2>/dev/null
[ "$(cat "$XDG_STATE_HOME/omarchy/.agent-alerts.999" 2>/dev/null)" = staged ] || fail "busy state: the uninstaller removed a helper's staged file"
jq -e '.sessions.live.state == "running"' "$WSDOTS_STATE" >/dev/null 2>&1 || fail "busy state: the uninstaller removed the state file"
[ -f "$XDG_STATE_HOME/omarchy/agent-alert.log" ] || fail "busy state: the uninstaller removed the drop log"
grep -q "is busy; nothing removed there" "$T/uninstall.busy.out" || fail "busy state: no warning:
$(cat "$T/uninstall.busy.out")"
grep -Fq "rm -f $XDG_STATE_HOME/omarchy/agent-alerts.json" "$T/uninstall.busy.out" || fail "busy state: the warning does not name the rm command:
$(cat "$T/uninstall.busy.out")"
[ -z "$(ours)" ] || fail "busy state: the uninstaller did not remove the hooks"
ok "uninstall with a busy state: staged file, state file and drop log untouched, warned with the rm command, the rest removed"
# The lock is free again: all three kinds go.
"$PLUGIN/uninstall.sh" >"$T/uninstall.free.out" 2>&1 || fail "uninstall.sh failed: $(cat "$T/uninstall.free.out")"
[ -z "$(ls -A "$XDG_STATE_HOME/omarchy")" ] || fail "free lock: left in the state directory: $(ls -A "$XDG_STATE_HOME/omarchy")"
! grep -q 'is busy' "$T/uninstall.free.out" || fail "free lock: warned of a busy state"
ok "uninstall with the lock free: state file, staged file and drop log removed"
# No state directory at all: nothing to remove, nothing created, no warning.
rmdir "$XDG_STATE_HOME/omarchy"
"$PLUGIN/uninstall.sh" >"$T/uninstall.nodir.out" 2>&1 || fail "uninstall.sh without a state directory failed:
$(cat "$T/uninstall.nodir.out")"
[ ! -e "$XDG_STATE_HOME/omarchy" ] || fail "no state directory: the uninstaller created one"
! grep -qE 'is busy|No such file' "$T/uninstall.nodir.out" || fail "no state directory: $(cat "$T/uninstall.nodir.out")"
ok "uninstall without a state directory: skipped"
# A manifest without an id: the uninstaller stops before it removes anything
# (its rm -rf paths are built from the id).
mkdir -p "$HOME/.config/omarchy/plugins/build" "$HOME/.config/omarchy/plugins/null/build"
cp "$PLUGIN/manifest.json" "$T/manifest.keep"
for id in '""' null; do
  jq --argjson id "$id" '.id = $id' "$T/manifest.keep" >"$PLUGIN/manifest.json"
  if "$PLUGIN/uninstall.sh" >"$T/uninstall.noid.out" 2>&1; then fail "uninstall.sh ran with the manifest id $id"; fi
  grep -q 'cannot read the plugin id' "$T/uninstall.noid.out" || fail "manifest id $id: $(cat "$T/uninstall.noid.out")"
done
[ -d "$HOME/.config/omarchy/plugins/build" ] && [ -d "$HOME/.config/omarchy/plugins/null/build" ] || fail "a manifest without an id: the uninstaller removed a folder that is not the plugin's"
cp "$T/manifest.keep" "$PLUGIN/manifest.json"
rm -rf "$HOME/.config/omarchy/plugins/build" "$HOME/.config/omarchy/plugins/null"
ok "uninstall with a manifest that has no id: refused, nothing removed"

# --- the settings file is a plain file (laptop) ------------------------------
rm -f "$SETTINGS"; echo '{}' >"$SETTINGS"; chmod 644 "$SETTINGS"
"$PLUGIN/install.sh" --yes >"$T/install.3.out" 2>&1 || fail "install.sh on a plain settings file failed:
$(cat "$T/install.3.out")"
[ ! -L "$SETTINGS" ] && [ -f "$SETTINGS" ] || fail "plain file: settings.json changed type"
[ "$(stat -c %a "$SETTINGS")" = 600 ] || fail "plain file: mode is $(stat -c %a "$SETTINGS")"
[ "$(ours | wc -l)" = 10 ] || fail "plain file: expected 10 hooks, got $(ours | wc -l)"
ok "install on a plain settings file: mode 600, 10 hooks"

# --- settings.json changes while the question waits ----------------------------
# Claude Code (or the user) writes the file between the installer's first read
# and the answer: the hooks are merged into the file as it is then.
echo '{"model":"opus"}' >"$SETTINGS"
# shellcheck disable=SC2094  # on purpose: the left side waits for the question in the output
( until grep -q 'Add the hooks?' "$T/install.race.out" 2>/dev/null; do sleep 0.1; done
  echo '{"model":"sonnet","added":"meanwhile"}' >"$SETTINGS"; printf 'y\n' ) |
  script -qec "'$PLUGIN/install.sh'" /dev/null >"$T/install.race.out" 2>&1 || fail "install.sh with a changing settings file failed:
$(cat "$T/install.race.out")"
[ "$(jq -r '.model, .added' "$SETTINGS" | paste -sd,)" = sonnet,meanwhile ] || fail "a change made while the question waited was overwritten: $(jq -c 'del(.hooks)' "$SETTINGS")"
[ "$(ours | wc -l)" = 10 ] || fail "changing settings: expected 10 hooks, got $(ours | wc -l)"
ok "settings.json changed while the question waited: the change is kept, 10 hooks added"

# --- no settings file at all --------------------------------------------------
rm -f "$SETTINGS"
"$PLUGIN/install.sh" --yes >"$T/install.4.out" 2>&1 || fail "install.sh without a settings file failed:
$(cat "$T/install.4.out")"
[ "$(ours | wc -l)" = 10 ] && [ "$(stat -c %a "$SETTINGS")" = 600 ] || fail "no settings file: hooks or mode wrong"
ok "install without a settings file: created with mode 600, 10 hooks"

# --- no settings file, asked, answered with Enter: none is created -------------
rm -f "$SETTINGS"
printf '\n' | script -qec "'$PLUGIN/install.sh'" /dev/null >"$T/install.enter.out" 2>&1 || fail "install.sh answered with Enter failed:
$(cat "$T/install.enter.out")"
grep -q 'Add the hooks? \[y/N\]' "$T/install.enter.out" || fail "Enter: the question was not asked"
[ ! -e "$SETTINGS" ] || fail "Enter: a settings.json was created: $(cat "$SETTINGS")"
grep -q 're-run install.sh and answer y' "$T/install.enter.out" || fail "Enter: the end does not say how to add the hooks later"
ok "no settings file, Enter: taken as no, no settings.json created"

# --- an option the installer does not know -----------------------------------
if "$PLUGIN/install.sh" --yse >"$T/install.opt.out" 2>&1; then fail "install.sh accepted --yse"; fi
ok "unknown option: refused"

# --- without `omarchy plugin add` first --------------------------------------
cp -r "$PLUGIN" "$T/elsewhere"
if "$T/elsewhere/install.sh" --yes >"$T/install.else.out" 2>&1; then fail "install.sh ran from a folder that is not the plugin folder"; fi
grep -q "run the installer of the installed plugin: $PLUGIN/install.sh" "$T/install.else.out" ||
  fail "outside the plugin folder: the error does not name the installed installer:
$(cat "$T/install.else.out")"
ok "install from another folder: refused, pointing at the plugin folder's install.sh"
mv "$PLUGIN" "$T/plugin.away"
if "$T/elsewhere/install.sh" --yes >"$T/install.5.out" 2>&1; then fail "install.sh ran without the plugin folder"; fi
grep -q "omarchy plugin add https://github.com/Dabu333/omarchy-workspace-dots" "$T/install.5.out" ||
  fail "no plugin folder: the error does not say to run omarchy plugin add:
$(cat "$T/install.5.out")"
mv "$T/plugin.away" "$PLUGIN"
ok "install without the plugin folder: refused, pointing at omarchy plugin add"

# --- an old install: the <user>.workspaces clone gives way --------------------
OLD="$HOME/.config/omarchy/plugins/wsdots.workspaces"
mkdir -p "$OLD"; echo '// old build' >"$OLD/Workspaces.qml"; echo 'abc dots' >"$OLD/.dots-sync"
printf '[{"id":"omarchy.workspaces","enabled":false},{"id":"wsdots.workspaces","enabled":true,"clonedFrom":"omarchy.workspaces"},{"id":"%s","enabled":true,"clonedFrom":"omarchy.workspaces"}]\n' "$ID" >"$REG"
: >"$LOG"
"$PLUGIN/install.sh" --yes >"$T/install.6.out" 2>&1 || fail "install.sh over an old clone failed:
$(cat "$T/install.6.out")"
[ ! -e "$OLD" ] || fail "migration: the old clone is still there"
[ "$(grep '^omarchy plugin \(enable\|disable\)' "$LOG" | paste -sd'|')" = "omarchy plugin disable $ID|omarchy plugin disable wsdots.workspaces|omarchy plugin enable $ID" ] ||
  fail "migration: wrong enable/disable order: $(grep '^omarchy plugin' "$LOG" | paste -sd'|')"
jq -e --arg id "$ID" 'any(.[]; .id == $id and .enabled) and any(.[]; .id == "wsdots.workspaces" and (.enabled | not))' "$REG" >/dev/null ||
  fail "migration: plugin registry: $(cat "$REG")"
cmp -s "$T/expected.qml" "$PLUGIN/build/Workspaces.qml" || fail "migration: build/ does not hold the patched stock widget"
# A <user>.workspaces folder that is not ours stays.
mkdir -p "$OLD"; echo '// the user'"'"'s own clone' >"$OLD/Workspaces.qml"
: >"$LOG"
"$PLUGIN/install.sh" --yes >"$T/install.7.out" 2>&1 || fail "install.sh next to a foreign clone failed"
[ -f "$OLD/Workspaces.qml" ] || fail "migration: removed a <user>.workspaces clone that was not ours"
! grep -q '^omarchy plugin disable wsdots.workspaces' "$LOG" || fail "migration: disabled a clone that was not ours"
ok "old install: the <user>.workspaces clone holding .dots-sync is disabled and removed, the plugin takes its place; a foreign clone stays"

# --- another workspace widget in the bar: replaced after asking (issue #41) ---
# "My Workspaces", the user's own clone of the stock widget, holds the stock
# widget's place: enabled as is, the plugin would be added next to it.
MINE="$HOME/.config/omarchy/plugins/wsdots.mine"
mkdir -p "$MINE"; echo '// the user'"'"'s own clone' >"$MINE/Workspaces.qml"
two_rows() { printf '[{"id":"omarchy.workspaces","enabled":false},{"id":"wsdots.mine","name":"My \\u001b[31mWorkspaces","enabled":true,"clonedFrom":"omarchy.workspaces"},{"id":"%s","enabled":%s,"clonedFrom":"omarchy.workspaces"}]\n' "$ID" "$1" >"$REG"; }
two_rows false; : >"$LOG"
"$PLUGIN/install.sh" --yes --replace-widget >"$T/install.8.out" 2>&1 || fail "install.sh next to My Workspaces failed:
$(cat "$T/install.8.out")"
[ "$(grep '^omarchy plugin \(enable\|disable\)' "$LOG" | paste -sd'|')" = "omarchy plugin disable wsdots.mine|omarchy plugin enable $ID" ] ||
  fail "other clone: wrong enable/disable order: $(grep '^omarchy plugin' "$LOG" | paste -sd'|')"
jq -e --arg id "$ID" '[.[] | select(.enabled) | .id] == [$id]' "$REG" >/dev/null || fail "other clone: plugin registry: $(cat "$REG")"
[ -f "$MINE/Workspaces.qml" ] || fail "other clone: its folder is gone"
grep -qF '"My [31mWorkspaces" (wsdots.mine)' "$T/install.8.out" || fail "other clone: the question does not name it:
$(cat "$T/install.8.out")"
! grep -q $'\033\[31m' "$T/install.8.out" || fail "other clone: a control character of its name reached the terminal"
# Both already in the bar (an install before this fix): the plugin moves to
# the clone's place, the stock widget does not stay.
two_rows true; : >"$LOG"
"$PLUGIN/install.sh" --yes --replace-widget >"$T/install.9.out" 2>&1 || fail "install.sh with two rows failed"
[ "$(grep '^omarchy plugin \(enable\|disable\)' "$LOG" | paste -sd'|')" = "omarchy plugin disable $ID|omarchy plugin disable wsdots.mine|omarchy plugin enable $ID" ] ||
  fail "two rows: wrong enable/disable order: $(grep '^omarchy plugin' "$LOG" | paste -sd'|')"
jq -e --arg id "$ID" '[.[] | select(.enabled) | .id] == [$id]' "$REG" >/dev/null || fail "two rows: plugin registry: $(cat "$REG")"
# --yes alone, no terminal: --yes is the hooks' answer, not the widget's.
# The clone stays, no question, the plugin is enabled next to it, and the
# warning names the command and --replace-widget.
two_rows false; : >"$LOG"
"$PLUGIN/install.sh" --yes </dev/null >"$T/install.8n.out" 2>&1 || fail "install.sh --yes next to My Workspaces failed:
$(cat "$T/install.8n.out")"
! grep -q '^omarchy plugin disable' "$LOG" || fail "--yes alone: disabled something: $(grep '^omarchy plugin' "$LOG" | paste -sd'|')"
jq -e --arg id "$ID" '[.[] | select(.enabled) | .id] == ["wsdots.mine", $id]' "$REG" >/dev/null || fail "--yes alone: plugin registry: $(cat "$REG")"
grep -q 'omarchy plugin disable wsdots.mine' "$T/install.8n.out" || fail "--yes alone: no command to remove it later"
grep -q -- '--replace-widget' "$T/install.8n.out" || fail "--yes alone: --replace-widget not named"
! grep -q 'Yes (--yes)' "$T/install.8n.out" || fail "--yes alone: a widget question was answered by --yes"
# --yes on a terminal: asks nothing (a pty or a log file may hide the
# prompt), the clone stays.
two_rows false; : >"$LOG"
printf 'y\n' | timeout 60 script -qec "'$PLUGIN/install.sh' --yes" /dev/null >"$T/install.8t.out" 2>&1 || fail "install.sh --yes on a terminal next to My Workspaces failed"
! grep -q '\[Y/n\]' "$T/install.8t.out" || fail "--yes on a terminal: asked about the widget"
! grep -q '^omarchy plugin disable' "$LOG" || fail "--yes on a terminal: disabled something: $(grep '^omarchy plugin' "$LOG" | paste -sd'|')"
# On a terminal without --yes, answered with Enter: replaced (the default).
two_rows false; : >"$LOG"
printf '\n' | script -qec "'$PLUGIN/install.sh'" /dev/null >"$T/install.8y.out" 2>&1 || fail "install.sh, My Workspaces answered Enter, failed"
jq -e --arg id "$ID" '[.[] | select(.enabled) | .id] == [$id]' "$REG" >/dev/null || fail "answered Enter: plugin registry: $(cat "$REG")"
# Answered n: the clone stays, the plugin is enabled, the warning names the command.
two_rows false; : >"$LOG"
printf 'n\n' | script -qec "'$PLUGIN/install.sh'" /dev/null >"$T/install.10.out" 2>&1 || fail "install.sh, My Workspaces answered n, failed"
! grep -q '^omarchy plugin disable' "$LOG" || fail "answered n: disabled something: $(grep '^omarchy plugin' "$LOG" | paste -sd'|')"
jq -e --arg id "$ID" '[.[] | select(.enabled) | .id] == ["wsdots.mine", $id]' "$REG" >/dev/null || fail "answered n: plugin registry: $(cat "$REG")"
grep -q 'omarchy plugin disable wsdots.mine' "$T/install.10.out" || fail "answered n: no command to remove it later"
# The stock widget next to the plugin, --yes alone: kept, command named.
printf '[{"id":"omarchy.workspaces","enabled":true},{"id":"%s","enabled":true,"clonedFrom":"omarchy.workspaces"}]\n' "$ID" >"$REG"; : >"$LOG"
"$PLUGIN/install.sh" --yes </dev/null >"$T/install.11n.out" 2>&1 || fail "install.sh --yes next to the stock widget failed"
! grep -q '^omarchy plugin disable' "$LOG" || fail "stock next to it, --yes alone: disabled something: $(grep '^omarchy plugin' "$LOG" | paste -sd'|')"
jq -e --arg id "$ID" '[.[] | select(.enabled) | .id] == ["omarchy.workspaces", $id]' "$REG" >/dev/null || fail "stock next to it, --yes alone: plugin registry: $(cat "$REG")"
grep -q 'omarchy plugin disable omarchy.workspaces' "$T/install.11n.out" || fail "stock next to it, --yes alone: no command named"
# The stock widget next to the plugin, --replace-widget: removed.
printf '[{"id":"omarchy.workspaces","enabled":true},{"id":"%s","enabled":true,"clonedFrom":"omarchy.workspaces"}]\n' "$ID" >"$REG"; : >"$LOG"
"$PLUGIN/install.sh" --yes --replace-widget >"$T/install.11.out" 2>&1 || fail "install.sh next to the stock widget failed"
[ "$(grep '^omarchy plugin \(enable\|disable\)' "$LOG" | paste -sd'|')" = "omarchy plugin disable omarchy.workspaces" ] ||
  fail "stock next to it: $(grep '^omarchy plugin' "$LOG" | paste -sd'|')"
# Uninstall with My Workspaces back in the bar: the stock widget is not added.
printf '[{"id":"omarchy.workspaces","enabled":false},{"id":"wsdots.mine","enabled":true,"clonedFrom":"omarchy.workspaces"},{"id":"%s","enabled":false,"clonedFrom":"omarchy.workspaces"}]\n' "$ID" >"$REG"; : >"$LOG"
"$PLUGIN/uninstall.sh" >/dev/null 2>&1 || fail "uninstall.sh next to My Workspaces failed"
! grep -q '^omarchy plugin enable omarchy.workspaces' "$LOG" || fail "uninstall: added the stock widget next to My Workspaces"
# Uninstall with My Workspaces kept next to the plugin (answered n): the
# stock widget that disabling the plugin brings back goes again.
two_rows true; : >"$LOG"
"$PLUGIN/uninstall.sh" >/dev/null 2>&1 || fail "uninstall.sh next to a kept My Workspaces failed"
jq -e '[.[] | select(.enabled) | .id] == ["wsdots.mine"]' "$REG" >/dev/null || fail "uninstall, clone kept: plugin registry: $(cat "$REG")"
# Uninstall with My Workspaces and the stock widget both kept next to the
# plugin (both answered n): the user's stock widget is not disabled.
printf '[{"id":"omarchy.workspaces","enabled":true},{"id":"wsdots.mine","enabled":true,"clonedFrom":"omarchy.workspaces"},{"id":"%s","enabled":true,"clonedFrom":"omarchy.workspaces"}]\n' "$ID" >"$REG"; : >"$LOG"
"$PLUGIN/uninstall.sh" >/dev/null 2>&1 || fail "uninstall.sh next to a kept My Workspaces and stock widget failed"
! grep -q '^omarchy plugin disable omarchy.workspaces' "$LOG" || fail "uninstall: disabled the stock widget the user kept"
jq -e '[.[] | select(.enabled) | .id] == ["omarchy.workspaces", "wsdots.mine"]' "$REG" >/dev/null || fail "uninstall, clone and stock kept: plugin registry: $(cat "$REG")"
# Uninstall after the plugin was disabled by hand next to My Workspaces
# (Omarchy put the stock widget back in its place, or it was kept there):
# this uninstall brought nothing back, so it takes nothing away.
printf '[{"id":"omarchy.workspaces","enabled":true},{"id":"wsdots.mine","enabled":true,"clonedFrom":"omarchy.workspaces"},{"id":"%s","enabled":false,"clonedFrom":"omarchy.workspaces"}]\n' "$ID" >"$REG"; : >"$LOG"
"$PLUGIN/uninstall.sh" >/dev/null 2>&1 || fail "uninstall.sh after a disable by hand failed"
! grep -q '^omarchy plugin disable omarchy.workspaces' "$LOG" || fail "uninstall after a disable by hand: disabled the stock widget"
jq -e '[.[] | select(.enabled) | .id] == ["omarchy.workspaces", "wsdots.mine"]' "$REG" >/dev/null || fail "uninstall after a disable by hand: plugin registry: $(cat "$REG")"
# Uninstall of an old install of ours kept next to My Workspaces: the stock
# widget that disabling it brings back goes again.
mkdir -p "$OLD"; echo 'abc dots' >"$OLD/.dots-sync"
printf '[{"id":"omarchy.workspaces","enabled":false},{"id":"wsdots.workspaces","enabled":true,"clonedFrom":"omarchy.workspaces"},{"id":"wsdots.mine","enabled":true,"clonedFrom":"omarchy.workspaces"},{"id":"%s","enabled":false,"clonedFrom":"omarchy.workspaces"}]\n' "$ID" >"$REG"; : >"$LOG"
"$PLUGIN/uninstall.sh" >/dev/null 2>&1 || fail "uninstall.sh of an old install next to My Workspaces failed"
jq -e '[.[] | select(.enabled) | .id] == ["wsdots.mine"]' "$REG" >/dev/null || fail "uninstall, old install next to My Workspaces: plugin registry: $(cat "$REG")"
# A clone that cannot be disabled: the plugin is enabled all the same, the
# rest is installed, and the warning names the command.
two_rows true; echo wsdots.mine >"$T/fail-disable"; : >"$LOG"
"$PLUGIN/install.sh" --yes --replace-widget >"$T/install.12.out" 2>&1 || fail "install.sh with a clone that cannot be disabled failed:
$(cat "$T/install.12.out")"
rm -f "$T/fail-disable"
jq -e --arg id "$ID" 'any(.[]; .id == $id and .enabled)' "$REG" >/dev/null || fail "failed disable: plugin not enabled: $(cat "$REG")"
grep -q 'omarchy plugin disable wsdots.mine' "$T/install.12.out" || fail "failed disable: no command named"
[ -f "$PLUGIN/build/Workspaces.qml" ] || fail "failed disable: the rest was not installed"
# An old install of ours and My Workspaces, all three in the bar: both give way.
mkdir -p "$OLD"; echo 'abc dots' >"$OLD/.dots-sync"
printf '[{"id":"omarchy.workspaces","enabled":false},{"id":"wsdots.workspaces","enabled":true,"clonedFrom":"omarchy.workspaces"},{"id":"wsdots.mine","enabled":true,"clonedFrom":"omarchy.workspaces"},{"id":"%s","enabled":true,"clonedFrom":"omarchy.workspaces"}]\n' "$ID" >"$REG"; : >"$LOG"
"$PLUGIN/install.sh" --yes --replace-widget >"$T/install.13.out" 2>&1 || fail "install.sh, old install and My Workspaces, failed"
jq -e --arg id "$ID" '[.[] | select(.enabled) | .id] == [$id]' "$REG" >/dev/null || fail "old install and My Workspaces: plugin registry: $(cat "$REG")"
# Names and ids from third-party manifests reach the terminal clean: an id
# that is no plain folder name is skipped, control and format characters
# leave the name.
printf '[{"id":"omarchy.workspaces","enabled":false},{"id":"evil\\u001b]0;x\\u0007.ws","enabled":true,"clonedFrom":"omarchy.workspaces"},{"id":"wsdots.mine","name":"My \\u202eWorkspaces","enabled":true,"clonedFrom":"omarchy.workspaces"},{"id":"%s","enabled":true,"clonedFrom":"omarchy.workspaces"}]\n' "$ID" >"$REG"; : >"$LOG"
"$PLUGIN/install.sh" --yes --replace-widget >"$T/install.14.out" 2>&1 || fail "install.sh next to an odd id failed"
! grep -q 'evil' "$T/install.14.out" "$LOG" || fail "odd id: printed or acted on"
grep -q '"My Workspaces" (wsdots.mine)' "$T/install.14.out" || fail "odd name: the format character stayed: $(grep -a wsdots.mine "$T/install.14.out")"
"$PLUGIN/install.sh" --yes >/dev/null 2>&1 || fail "re-install after the clone tests failed"
rm -rf "$MINE"
ok "another workspace widget in the bar: replaced at its place only on --replace-widget or a yes on the terminal, also after an old install; kept on --yes alone (no question, on a terminal too), on n or a failed disable, with the command named; the stock one next to the plugin removed; uninstall leaves one row; odd ids and names stay off the terminal"

# --- Codex: hooks.json in the Codex home ----------------------------------------
# Without codex on PATH (every run above) the installer touches no Codex file.
[ ! -e "$HOME/.codex" ] || fail "without codex on PATH the installer made $HOME/.codex"
printf '#!/bin/bash\necho codex-cli 0.175.0\n' >"$T/fake/codex"; chmod +x "$T/fake/codex"
CX="$HOME/.codex/hooks.json"
OURS_CX="$REPO/hooks/codex-hooks.json"
# Ours: a command equal to one in hooks/codex-hooks.json; a hook that only
# mentions or wraps the helper is the user's.
CX_CMDS=$(jq -c '[.[][].hooks[].command] | unique' "$OURS_CX")
CXCMD=$(jq -r '.UserPromptSubmit[0].hooks[0].command' "$OURS_CX")
cx_ours() { jq --argjson c "$CX_CMDS" '[.hooks // {} | .[][] | .hooks[]? | select(.command | IN($c[]))] | length' "$1"; }
# no hooks.json yet: created, mode 600, the nine entries and nothing else
"$PLUGIN/install.sh" --yes >"$T/cx.1.out" 2>&1 || fail "install.sh with codex failed: $(cat "$T/cx.1.out")"
[ "$(jq -cS .hooks "$CX")" = "$(jq -cS . "$OURS_CX")" ] || fail "codex, no file: hooks.json is $(cat "$CX")"
[ "$(jq -c 'keys' "$CX")" = '["hooks"]' ] || fail "codex: top-level keys $(jq -c keys "$CX") (Codex drops a file with any but description and hooks)"
[ "$(stat -c %a "$CX")" = 600 ] || fail "codex: hooks.json mode is $(stat -c %a "$CX")"
grep -q 'review the new hooks' "$T/cx.1.out" || fail "codex: the end does not name Codex's review"
ok "codex, no hooks.json: created with the nine entries, mode 600; the review in Codex is named"
# a foreign file: entries before ours-to-be, a matcher group, an entry of ours
# out of its place, entries of ours on an event we do not wire (alone, and
# sharing a group), a hook of the user's that wraps the helper, a description
cat >"$CX" <<JSON
{
  "description": "mine",
  "hooks": {
    "Stop": [ { "hooks": [ { "type": "command", "command": "notify-send stop" } ] } ],
    "PreToolUse": [ { "matcher": "Bash", "hooks": [ { "type": "command", "command": "audit", "timeout": 5 } ] },
                    { "hooks": [ { "type": "command", "command": "$CXCMD", "timeout": 10 } ] },
                    { "hooks": [ { "type": "command", "command": "wrap && $CXCMD" } ] },
                    { "hooks": [ { "type": "command", "command": "later" } ] } ],
    "SessionStart": [ { "hooks": [ { "type": "command", "command": "$CXCMD" },
                                   { "type": "command", "command": "greet" } ] } ],
    "PreCompact": [ { "hooks": [ { "type": "command", "command": "$CXCMD" } ] } ],
    "PostCompact": []
  }
}
JSON
"$PLUGIN/install.sh" --yes >"$T/cx.2.out" 2>&1 || fail "install.sh over a foreign hooks.json failed: $(cat "$T/cx.2.out")"
cx_foreign() { # the file's foreign entries, in their order
  jq -c --argjson c "$CX_CMDS" '[.description, (.hooks.Stop[0]), (.hooks.PreToolUse | map(select(.hooks[0].command | IN($c[]) | not))),
          .hooks.SessionStart, .hooks.PostCompact]' "$1"; }
WANT_FOREIGN=$(jq -nc --arg w "wrap && $CXCMD" '["mine",{"hooks":[{"type":"command","command":"notify-send stop"}]},[{"matcher":"Bash","hooks":[{"type":"command","command":"audit","timeout":5}]},{"hooks":[{"type":"command","command":$w}]},{"hooks":[{"type":"command","command":"later"}]}],[{"hooks":[{"type":"command","command":"greet"}]}],[]]')
[ "$(cx_foreign "$CX")" = "$WANT_FOREIGN" ] || fail "codex: foreign entries changed: $(cx_foreign "$CX")"
[ "$(jq -c '[.hooks.Stop[0].hooks[0].command, .hooks.PreToolUse[0].matcher]' "$CX")" = '["notify-send stop","Bash"]' ] || fail "codex: a foreign entry lost its place at the head of its list"
for e in $(jq -r 'keys[]' "$OURS_CX"); do
  [ "$(jq -c --arg e "$e" '.hooks[$e][-1]' "$CX")" = "$(jq -c --arg e "$e" '.[$e][0]' "$OURS_CX")" ] || fail "codex: the last $e entry is not ours: $(jq -c --arg e "$e" '.hooks[$e]' "$CX")"
done
[ "$(cx_ours "$CX")" = 9 ] || fail "codex: $(cx_ours "$CX") hooks of ours, want 9 (stale ones out)"
jq -e '.hooks | has("PreCompact") | not' "$CX" >/dev/null || fail "codex: an event that held only a stale hook of ours stayed"
ls "$CX".ai-dots.bak.* >/dev/null 2>&1 || fail "codex: no backup of the changed hooks.json"
ok "codex, foreign hooks.json: ours appended last on nine events, misplaced ones of ours out, foreign entries (a wrapper of the helper too) and their places kept, backup written"
cp "$CX" "$T/cx.before"
"$PLUGIN/install.sh" --yes >"$T/cx.3.out" 2>&1 || fail "second install.sh with codex failed"
cmp -s "$CX" "$T/cx.before" || fail "codex, second run: hooks.json changed"
grep -q 'already holds the hooks' "$T/cx.3.out" || fail "codex, second run: not reported as already there"
! grep -q 'review the new hooks' "$T/cx.3.out" || fail "codex, second run: announces a review of hooks it did not add"
ok "codex, second run: hooks.json byte-identical, nothing added twice"
# asked on a terminal: Claude Code's hooks are in place, so the one question is Codex's
rm -f "$CX"
printf 'n\n' | script -qec "'$PLUGIN/install.sh'" /dev/null >"$T/cx.no.out" 2>&1 || fail "install.sh, codex answered n, failed"
[ ! -e "$CX" ] || fail "codex, answer n: hooks.json was created"
printf 'y\n' | script -qec "'$PLUGIN/install.sh'" /dev/null >"$T/cx.yes.out" 2>&1 || fail "install.sh, codex answered y, failed"
[ "$(cx_ours "$CX")" = 9 ] || fail "codex, answer y: $(cx_ours "$CX") hooks"
ok "codex, asked: n leaves no hooks.json, y adds the nine entries"
# a file the installer cannot read as a hooks file: byte-identical afterwards
for bad in '{ "hooks": { "Stop": [ ' '{"hooks":[]}' '{"hooks":{"Stop":{}}}' '{"hooks":{"Stop":["x"]}}' '[]'; do
  printf '%s' "$bad" >"$CX"; cp "$CX" "$T/cx.bad"
  "$PLUGIN/install.sh" --yes >"$T/cx.bad.out" 2>&1 || fail "install.sh failed over the hooks.json '$bad'"
  cmp -s "$CX" "$T/cx.bad" || fail "codex: the installer changed the unreadable hooks.json '$bad'"
  grep -q 'left exactly as it is' "$T/cx.bad.out" || fail "codex: no warning for '$bad'"
  "$PLUGIN/uninstall.sh" >"$T/cx.bad.out" 2>&1 || fail "uninstall.sh failed over the hooks.json '$bad'"
  cmp -s "$CX" "$T/cx.bad" || fail "codex: the uninstaller changed the unreadable hooks.json '$bad'"
  grep -q 'left exactly as it is' "$T/cx.bad.out" || fail "codex: no uninstall warning for '$bad'"
done
ok "codex, a hooks.json that is no hooks file: installer and uninstaller leave it byte-identical and say so"
# the uninstaller: exactly ours go
cp "$T/cx.before" "$CX"
"$PLUGIN/uninstall.sh" >"$T/cx.un.out" 2>&1 || fail "uninstall.sh with codex failed: $(cat "$T/cx.un.out")"
[ "$(cx_ours "$CX")" = 0 ] || fail "codex, uninstall: $(cx_ours "$CX") hooks of ours left"
[ "$(cx_foreign "$CX")" = "$WANT_FOREIGN" ] || fail "codex, uninstall: foreign entries changed: $(cx_foreign "$CX")"
[ "$(jq -c '.hooks | keys' "$CX")" = '["PostCompact","PreToolUse","SessionStart","Stop"]' ] || fail "codex, uninstall: events left: $(jq -c '.hooks | keys' "$CX")"
ok "codex, uninstall: our entries gone, foreign entries and their order kept"
rm -f "$CX" "$CX".ai-dots.bak.*
"$PLUGIN/install.sh" --yes >/dev/null 2>&1 || fail "re-install with codex failed"
cp "$CX" "$T/cx.only"
"$PLUGIN/uninstall.sh" >"$T/cx.un2.out" 2>&1 || fail "uninstall.sh with codex failed"
[ ! -e "$CX" ] || fail "codex, uninstall: a hooks.json that held only ours stayed: $(cat "$CX")"
{ [ "$(ls "$CX".ai-dots.bak.* 2>/dev/null | wc -l)" = 1 ] && cmp -s "$CX".ai-dots.bak.* "$T/cx.only"; } || fail "codex, uninstall: no backup of the removed hooks.json"
rm -f "$CX".ai-dots.bak.*
ok "codex, uninstall: a hooks.json that held only ours is removed, after a backup"
# a hooks.json that holds only a hook of the user's wrapping the helper is not ours
jq -n --arg w "wrap && $CXCMD" '{hooks:{Stop:[{hooks:[{type:"command",command:$w}]}]}}' >"$CX"; cp "$CX" "$T/cx.wrap"
"$PLUGIN/uninstall.sh" >/dev/null 2>&1 || fail "uninstall.sh with a wrapping codex hook failed"
cmp -s "$CX" "$T/cx.wrap" || fail "codex, uninstall: removed or changed a hook of the user's that wraps the helper: $(cat "$CX" 2>/dev/null)"
rm -f "$CX"
ok "codex, uninstall: a hook of the user's that wraps the helper stays"
# a hooks.json of the user's that holds no hook at all is not ours to remove
printf '{"hooks":{}}\n' >"$CX"
"$PLUGIN/uninstall.sh" >/dev/null 2>&1 || fail "uninstall.sh with an empty codex hooks.json failed"
[ "$(cat "$CX")" = '{"hooks":{}}' ] || fail "codex, uninstall: a hooks.json without any hook was removed or changed"
rm -f "$CX"
ok "codex, uninstall: a hooks.json that holds no hook stays as it is"
# CODEX_HOME names the home
CODEX_HOME="$T/cxhome" "$PLUGIN/install.sh" --yes >/dev/null 2>&1 || fail "install.sh with CODEX_HOME failed"
{ [ "$(cx_ours "$T/cxhome/hooks.json")" = 9 ] && [ ! -e "$CX" ]; } || fail "codex: CODEX_HOME not honoured"
CODEX_HOME="$T/cxhome" "$PLUGIN/uninstall.sh" >/dev/null 2>&1 || fail "uninstall.sh with CODEX_HOME failed"
[ ! -e "$T/cxhome/hooks.json" ] || fail "codex: the uninstaller left \$CODEX_HOME/hooks.json"
ok "codex: \$CODEX_HOME names the home for installer and uninstaller"

# --- no backup, no change -----------------------------------------------------
# The backup fails (a cp that refuses to write a backup of one of these two files;
# every other copy runs). Installer and uninstaller must then stop with an
# error before they change, replace or remove the original, and before they
# prune: the file byte-identical, the older backups still there, nothing of
# theirs left next to it.
mkdir "$T/nocp"
cat >"$T/nocp/cp" <<FAKE
#!/bin/bash
case \${!#} in */settings.json.ai-dots.bak.*.tmp | */hooks.json.ai-dots.bak.*.tmp) echo "cp: cannot write \${!#} (test)" >&2; exit 1 ;; esac
exec '$(command -v cp)' "\$@"
FAKE
chmod +x "$T/nocp/cp"
no_backup() { # no_backup <label> <file> <command…>: the command fails and leaves <file> and its directory as they were
  local label=$1 f=$2 d; shift 2
  d=$(dirname "$(readlink -f "$f")")
  cp "$f" "$T/nb.before"; ls -A "$d" >"$T/nb.ls"
  if PATH="$T/nocp:$PATH" "$@" >"$T/nb.out" 2>&1; then fail "$label: ran to the end although the backup could not be written:
$(cat "$T/nb.out")"; fi
  cmp -s "$f" "$T/nb.before" || fail "$label: the file was changed or removed without a backup: $(cat "$f" 2>&1)"
  [ "$(ls -A "$d")" = "$(cat "$T/nb.ls")" ] || fail "$label: files next to the original came or went (older backups, temp files): $(ls -A "$d" | paste -sd' ')"
  grep -Fq "no backup of $(readlink -f "$f") " "$T/nb.out" || fail "$label: the error does not name the file without a backup:
$(cat "$T/nb.out")"
}
"$PLUGIN/install.sh" --yes >/dev/null 2>&1 || fail "re-install with codex failed"
echo '{"old":1}' >"$CX.ai-dots.bak.1"; echo '{"old":2}' >"$CX.ai-dots.bak.2"; echo '{"old":3}' >"$CX.bak.3"
no_backup "uninstall, settings.json" "$SETTINGS" "$PLUGIN/uninstall.sh"
# settings.json comes first: take ours out of it, so the next runs reach Codex's file
CODEX_HOME="$T/nocodex" "$PLUGIN/uninstall.sh" >/dev/null 2>&1 || fail "uninstall.sh failed"
no_backup "uninstall, a Codex hooks.json that holds only ours" "$CX" "$PLUGIN/uninstall.sh"
cp "$T/cx.before" "$CX"
no_backup "uninstall, a Codex hooks.json with other hooks" "$CX" "$PLUGIN/uninstall.sh"
"$PLUGIN/uninstall.sh" >/dev/null 2>&1 || fail "uninstall.sh failed"
{ [ ! -e "$CX.ai-dots.bak.1" ] && [ -e "$CX.ai-dots.bak.2" ] && [ "$(ls "$CX".ai-dots.bak.[0-9]* | wc -l)" = 2 ] && [ -e "$CX.bak.3" ]; } ||
  fail "a written backup: expected it and the newest older one, got $(ls "$CX".ai-dots.bak.* | paste -sd' ')"
rm -f "$CX.bak.3"
no_backup "install, settings.json" "$SETTINGS" "$PLUGIN/install.sh" --yes
"$PLUGIN/install.sh" --yes >/dev/null 2>&1 || fail "re-install failed"   # settings.json holds ours again: the next run reaches Codex
cp "$T/cx.wrap" "$CX"
no_backup "install, a Codex hooks.json" "$CX" "$PLUGIN/install.sh" --yes
ok "no backup, no change: installer and uninstaller stop with an error, settings.json and Codex's hooks.json byte-identical (held only ours, held more), older backups and nothing else next to them"


# --- the other shapes, on scratch rows -------------------------------------------
# Three agents of this test's own, appended to the plugin copy's registry,
# one per shape that Claude Code and Codex do not use: key (one top-level
# "ai-dots" key in a JSON file, rm-empty), yaml (a verbatim block) and file
# (a file of our own, its home named by ZFILE_HOME when that is set). Each
# has a wiring, a retired form and a detect program that is not on PATH
# until its cases start. Per shape: no detect program, nothing touched;
# created, mode 600; a second run byte-identical; foreign content kept in
# place; a retired form replaced; files this cannot read byte-identical on
# both scripts; n and y; a failing backup stops both scripts with the file
# byte-identical; a symlinked target is written through; the uninstaller
# takes exactly ours out.
"$PLUGIN/install.sh" --yes >/dev/null 2>&1 || fail "re-install before the shapes failed"   # Claude Code's and Codex's hooks in place: no question of theirs below
# shellcheck disable=SC2088 # the hook text holds a literal ~
CMD="~/.config/omarchy/plugins/$ID/bin/omarchy-agent-alert"
cat >>"$PLUGIN/lib/agents/registry" <<'ROWS'
zkey   key   zkeytool   zkey   ~/.zkey   -           hooks.json          rm-empty
zyaml  yaml  zyamltool  zyaml  ~/.zyaml  -           config.yaml         -
zfile  file  zfiletool  zfile  ~/.zfile  ZFILE_HOME  hooks/ai-dots.json  -
ROWS
for z in zkey zyaml zfile; do echo "LABEL=$z" >"$PLUGIN/lib/agents/$z.install.sh"; done
jq -n --arg c "$CMD" '{PreToolUse: [{matcher: "*", hooks: [{type: "command", command: ($c + " --agent zkey running"), timeout: 10}]}],
  Stop: [{type: "command", command: ($c + " --agent zkey done"), timeout: 10}]}' >"$PLUGIN/hooks/zkey-hooks.json"
printf 'hooks:\n  on_session_start:\n    - command: "%s --agent zyaml running"\n      timeout: 10\n' "$CMD" >"$PLUGIN/hooks/zyaml-hooks.yaml"
mkdir -p "$PLUGIN/hooks/zfile/hooks"
jq -n --arg c "$CMD" '{hooks: {Stop: [{hooks: [{type: "command", command: ($c + " --agent zfile done"), timeout: 10}]}]}}' >"$PLUGIN/hooks/zfile/hooks/ai-dots.json"
OLD_ZFILE='{"old": true}'
jq --arg y $'hooks:\n  old_block: 1\n' --arg f "$(printf '%s\n' "$OLD_ZFILE" | sha256sum | cut -d' ' -f1)" \
  '. + {zkey: [{Stop: [{type: "command", command: "old zkey", timeout: 10}]}], zyaml: [$y], zfile: [$f]}' \
  "$PLUGIN/hooks/retired-commands.json" >"$T/retired" && cp "$T/retired" "$PLUGIN/hooks/retired-commands.json"
zpath() { case $1 in zkey) echo "$HOME/.zkey/hooks.json" ;; zyaml) echo "$HOME/.zyaml/config.yaml" ;; zfile) echo "$HOME/.zfile/hooks/ai-dots.json" ;; esac; }
zwiring() { case $1 in zyaml) echo "$PLUGIN/hooks/zyaml-hooks.yaml" ;; zfile) echo "$PLUGIN/hooks/zfile/hooks/ai-dots.json" ;; *) echo "$PLUGIN/hooks/$1-hooks.json" ;; esac; }
holds_ours() { # holds_ours <z> <file>
  case $1 in
  zkey) jq -e --slurpfile w "$(zwiring zkey)" '.["ai-dots"] == $w[0]' "$2" >/dev/null 2>&1 ;;
  zyaml) [[ $(cat "$2" 2>/dev/null) == *"$(cat "$(zwiring zyaml)")"* ]] ;;
  zfile) cmp -s "$2" "$(zwiring zfile)" ;;
  esac
}
# foreign content, and what of it must survive an install and an uninstall
foreign() { case $1 in zkey) echo '{"mine": {"Stop": [{"type": "command", "command": "notify-send mine"}]}}' ;; zyaml) printf 'model: x\nproviders:\n  a: 1\n' ;; esac; }
kept() { case $1 in zkey) jq -c '.mine' "$2" ;; zyaml) head -3 "$2" ;; esac; }
# files the installer cannot take as the agent's, one per line (\n for newlines)
bad_ones() {
  case $1 in
  zkey) printf '%s\n' '[]' 'not json' '{"ai-dots": {"Stop": [{"command": "a hook of the user'"'"'s"}]}}' ;;
  zyaml) printf '%s\n' 'hooks:\n  on_tool_call:\n    - command: mine\n' 'model: x\n"hooks" : []\n' 'caf\xe9: 1\n' ;;
  zfile) printf '%s\n' '{"mine": true}\n' ;;
  esac
}
for z in zkey zyaml zfile; do
  f=$(zpath "$z")
  # no detect program: nothing touched
  "$PLUGIN/install.sh" --yes >"$T/$z.0.out" 2>&1 || fail "$z, not detected: install.sh failed: $(cat "$T/$z.0.out")"
  [ ! -e "$HOME/.$z" ] || fail "$z, not detected: the installer made $HOME/.$z"
  printf '#!/bin/sh\n' >"$T/fake/${z}tool"; chmod +x "$T/fake/${z}tool"
  # created
  "$PLUGIN/install.sh" --yes >"$T/$z.1.out" 2>&1 || fail "$z, created: install.sh failed: $(cat "$T/$z.1.out")"
  { holds_ours "$z" "$f" && [ "$(stat -c %a "$f")" = 600 ]; } || fail "$z, created: $(cat "$f" 2>&1)"
  [ "$z" != zyaml ] || cmp -s "$f" "$(zwiring zyaml)" || fail "zyaml, created: the file is not the block alone: $(cat "$f")"
  cp "$f" "$T/$z.first"
  "$PLUGIN/install.sh" --yes >"$T/$z.2.out" 2>&1 || fail "$z, second run failed"
  { cmp -s "$f" "$T/$z.first" && grep -q "$f already holds the hooks" "$T/$z.2.out"; } || fail "$z, second run: changed, or not reported as there: $(cat "$T/$z.2.out")"
  # the uninstaller: ours go (rm-empty for zkey, zfile's own file)
  "$PLUGIN/uninstall.sh" >"$T/$z.un.out" 2>&1 || fail "$z, uninstall failed: $(cat "$T/$z.un.out")"
  case $z in zyaml) [ ! -s "$f" ] || fail "zyaml, uninstall: left $(cat "$f")" ;; *) [ ! -e "$f" ] || fail "$z, uninstall: left $(cat "$f")" ;; esac
  rm -f "$f" "$f".ai-dots.bak.*
  # foreign content kept in place (zfile: a foreign file of that name is refused)
  if [ "$z" != zfile ]; then
    printf '%b\n' "$(foreign "$z")" >"$f"; want=$(kept "$z" "$f"); cp "$f" "$T/$z.foreign"
    "$PLUGIN/install.sh" --yes >"$T/$z.3.out" 2>&1 || fail "$z, foreign: install.sh failed"
    { holds_ours "$z" "$f" && [ "$(kept "$z" "$f")" = "$want" ]; } || fail "$z, foreign: $(cat "$f")"
    [ "$z" != zkey ] || [ "$(jq -c 'keys_unsorted' "$f")" = '["mine","ai-dots"]' ] || fail "zkey, foreign: key order $(jq -c keys_unsorted "$f")"
    ls "$f".ai-dots.bak.* >/dev/null 2>&1 || fail "$z, foreign: no backup"
    "$PLUGIN/uninstall.sh" >/dev/null 2>&1 || fail "$z, foreign: uninstall failed"
    { ! holds_ours "$z" "$f" && [ "$(kept "$z" "$f")" = "$want" ]; } || fail "$z, foreign, uninstall: $(cat "$f")"
    [ "$z" != zyaml ] || cmp -s "$f" "$T/zyaml.foreign" || fail "zyaml, foreign, uninstall: not the user's file again: $(cat "$f")"
    rm -f "$f" "$f".ai-dots.bak.*
  fi
  # a retired form is replaced, and is ours to remove
  case $z in
  zkey) jq -n '{"ai-dots": {Stop: [{type: "command", command: "old zkey", timeout: 10}]}}' >"$f" ;;
  zyaml) printf 'model: x\nhooks:\n  old_block: 1\n' >"$f" ;;
  zfile) printf '%s\n' "$OLD_ZFILE" >"$f" ;;
  esac
  "$PLUGIN/install.sh" --yes >"$T/$z.4.out" 2>&1 || fail "$z, retired: install.sh failed"
  holds_ours "$z" "$f" || fail "$z, retired form: not replaced: $(cat "$f")"
  [ "$z" != zyaml ] || ! grep -q old_block "$f" || fail "zyaml, retired block still there: $(cat "$f")"
  "$PLUGIN/uninstall.sh" >/dev/null 2>&1 || fail "$z, retired: uninstall failed"
  rm -f "$f" "$f".ai-dots.bak.*
  # files it cannot take: byte-identical on both scripts
  while IFS= read -r bad; do
    printf '%b' "$bad" >"$f"; cp "$f" "$T/$z.bad"
    "$PLUGIN/install.sh" --yes >"$T/$z.bad.out" 2>&1 || fail "$z: install.sh failed over '$bad'"
    { cmp -s "$f" "$T/$z.bad" && grep -q 'left exactly as it is' "$T/$z.bad.out"; } || fail "$z: install over '$bad': $(cat "$f") / $(cat "$T/$z.bad.out")"
    [ "$z" != zyaml ] || grep -qF "$(sed -n 2p "$(zwiring zyaml)")" "$T/$z.bad.out" || fail "zyaml: the refusal over '$bad' does not print the block to paste"
    "$PLUGIN/uninstall.sh" >"$T/$z.bad.out" 2>&1 || fail "$z: uninstall.sh failed over '$bad'"
    cmp -s "$f" "$T/$z.bad" || fail "$z: uninstall changed '$bad': $(cat "$f")"
  done < <(bad_ones "$z")
  rm -f "$f" "$f".ai-dots.bak.*
  # n and y; Claude Code's and Codex's hooks in place first, so the one question is this agent's
  rm -f "$T/fake/${z}tool"; "$PLUGIN/install.sh" --yes >/dev/null 2>&1 || fail "$z: re-install of the others failed"
  printf '#!/bin/sh\n' >"$T/fake/${z}tool"; chmod +x "$T/fake/${z}tool"
  printf 'n\n' | timeout 60 script -qec "'$PLUGIN/install.sh'" /dev/null >"$T/$z.n.out" 2>&1 || fail "$z, n: install.sh failed"
  { grep -q 'Add the hooks? \[y/N\]' "$T/$z.n.out" && [ ! -e "$f" ]; } || fail "$z, n: asked? created? $(cat "$T/$z.n.out")"
  printf 'y\n' | timeout 60 script -qec "'$PLUGIN/install.sh'" /dev/null >"$T/$z.y.out" 2>&1 || fail "$z, y: install.sh failed"
  holds_ours "$z" "$f" || fail "$z, y: $(cat "$T/$z.y.out")"
  # a symlinked target is written through, the link stays (zfile: a link to
  # no file yet, as a foreign file there would be refused)
  "$PLUGIN/uninstall.sh" >/dev/null 2>&1; rm -f "$f" "$f".ai-dots.bak.*
  mkdir -p "$T/drive/$z"; [ "$z" = zfile ] || printf '%b\n' "$(foreign "$z")" >"$T/drive/$z/target"; ln -s "$T/drive/$z/target" "$f"
  "$PLUGIN/install.sh" --yes >/dev/null 2>&1 || fail "$z, symlink: install.sh failed"
  { [ -L "$f" ] && holds_ours "$z" "$T/drive/$z/target"; } || fail "$z, symlink: $(ls -l "$f") $(cat "$T/drive/$z/target")"
  # a failing backup stops both scripts, the file byte-identical (zfile makes no backup)
  if [ "$z" != zfile ]; then
    cat >"$T/nocp/cp" <<FAKE
#!/bin/bash
case \${!#} in */target.ai-dots.bak.*.tmp) echo "cp: cannot write \${!#} (test)" >&2; exit 1 ;; esac
exec '$(command -v cp)' "\$@"
FAKE
    no_backup "$z, uninstall" "$f" "$PLUGIN/uninstall.sh"
    "$PLUGIN/uninstall.sh" >/dev/null 2>&1 || fail "$z: uninstall failed"
    no_backup "$z, install" "$f" "$PLUGIN/install.sh" --yes
  fi
  "$PLUGIN/uninstall.sh" >/dev/null 2>&1 || fail "$z: last uninstall failed"
  rm -f "$f" "$T/drive/$z/target"* "$T/fake/${z}tool"
  case $z in
  zfile) ok "zfile (file shape): not detected, untouched; created mode 600; second run byte-identical; ours removed; retired replaced; a foreign file of that name byte-identical on both scripts; n/y; written through a symlink" ;;
  *) ok "$z (${z#z} shape): not detected, untouched; created mode 600; second run byte-identical; ours removed; foreign content kept in place; retired replaced; unreadable byte-identical on both scripts; n/y; written through a symlink; no backup, no change" ;;
  esac
done
# zkey: a value the agent's own UI rewrote ("enabled" dropped or set, an event null) is still ours
printf '#!/bin/sh\n' >"$T/fake/zkeytool"; chmod +x "$T/fake/zkeytool"
f=$(zpath zkey)
jq --slurpfile w "$(zwiring zkey)" -n '{"ai-dots": ($w[0] + {enabled: false, SessionStart: null} | .Stop[0].enabled = true)}' >"$f"; cp "$f" "$T/zkey.ui"
"$PLUGIN/install.sh" --yes >"$T/zkey.ui.out" 2>&1 || fail "zkey, rewritten by its UI: install failed"
{ cmp -s "$f" "$T/zkey.ui" && grep -q 'already holds' "$T/zkey.ui.out"; } || fail "zkey, rewritten by its UI: changed by the installer: $(cat "$f")"
"$PLUGIN/uninstall.sh" >/dev/null 2>&1 || fail "zkey, rewritten by its UI: uninstall failed"
[ ! -e "$f" ] || fail "zkey, rewritten by its UI: not removed: $(cat "$f")"
rm -f "$f".ai-dots.bak.* "$T/fake/zkeytool"
ok "zkey: a value its UI rewrote (enabled, a null event) is ours: left by the installer, removed by the uninstaller"
# --- a file another writer changes while the installer writes it -------------------
# A cp that, before it writes a backup of the zyaml file, appends a line of
# another writer's to that file ("late<k>: 1"), $RACE_N times in all: a
# change between the plan and the rename. The scripts plan again from the
# file as it is then, three tries in all, and past that write nothing.
# With RACE_RM set it removes the file instead. A cat that, called without
# a file (the plan of a yaml file that is not there), puts $RACE_BACK in
# the removed file's place: a writer that saves by remove and create.
mkdir "$T/race"
cat >"$T/race/cp" <<FAKE
#!/bin/bash
case \${!#} in "\$RACE_FILE".ai-dots.bak.*.tmp)
  if [ "\$(wc -l <"\$RACE_COUNT")" -lt "\$RACE_N" ]; then
    echo x >>"\$RACE_COUNT"
    if [ -n "\${RACE_RM:-}" ]; then rm -f "\$RACE_FILE"; else printf 'late%s: 1\n' "\$(wc -l <"\$RACE_COUNT")" >>"\$RACE_FILE"; fi
  fi ;;
esac
exec '$(command -v cp)' "\$@"
FAKE
cat >"$T/race/cat" <<FAKE
#!/bin/bash
if [ \$# = 0 ] && [ -n "\${RACE_BACK:-}" ] && [ -s "\$RACE_COUNT" ] && [ ! -e "\$RACE_FILE" ]; then
  '$(command -v cp)' "\$RACE_BACK" "\$RACE_FILE"
fi
exec '$(command -v cat)' "\$@"
FAKE
chmod +x "$T/race/cp" "$T/race/cat"
printf '#!/bin/sh\n' >"$T/fake/zyamltool"; chmod +x "$T/fake/zyamltool"
f=$(zpath zyaml); mkdir -p "$(dirname "$f")"
race() { # race <n> <script…>: the script, with that cp
  local n=$1; shift
  : >"$T/race.count"
  RACE_FILE=$f RACE_COUNT=$T/race.count RACE_N=$n PATH="$T/race:$PATH" "$@" >"$T/race.out" 2>&1
}
printf 'model: x\n' >"$f"
race 1 "$PLUGIN/install.sh" --yes || fail "race, install: install.sh failed: $(cat "$T/race.out")"
{ printf 'model: x\nlate1: 1\n'; cat "$(zwiring zyaml)"; } | cmp -s - "$f" || fail "race, install: the other writer's line is lost, or our block missing: $(cat "$f")"
printf 'model: x\nlate1: 1\n' | cmp -s - "$f".ai-dots.bak.[0-9]* || fail "race, install: the backup is not the file the write replaced: $(cat "$f".ai-dots.bak.*)"
race 1 "$PLUGIN/uninstall.sh" || fail "race, uninstall: uninstall.sh failed: $(cat "$T/race.out")"
printf 'model: x\nlate1: 1\nlate1: 1\n' | cmp -s - "$f" || fail "race, uninstall: the other writer's line is lost, or our block left: $(cat "$f")"
printf 'model: x\n' >"$f"; rm -f "$f".ai-dots.bak.*
race 3 "$PLUGIN/install.sh" --yes || fail "race, three times: install.sh failed: $(cat "$T/race.out")"
printf 'model: x\nlate1: 1\nlate2: 1\nlate3: 1\n' | cmp -s - "$f" || fail "race, three times: the file is not the other writer's: $(cat "$f")"
grep -q "changed while it was being written, three times" "$T/race.out" || fail "race, three times: not said: $(cat "$T/race.out")"
grep -q "hooks  : not added to $f" "$T/race.out" || fail "race, three times: the summary does not say the hooks are not added"
# The file removed by another writer between the uninstaller's plan and its
# write: nothing of ours is left. Said, no error, and the script goes on.
{ printf 'model: x\n'; cat "$(zwiring zyaml)"; } >"$f"; rm -f "$f".ai-dots.bak.*
RACE_RM=1 race 1 "$PLUGIN/uninstall.sh" || fail "race, the file gone: uninstall.sh failed: $(cat "$T/race.out")"
[ ! -e "$f" ] || fail "race, the file gone: it is back: $(cat "$f")"
grep -q "$f is gone: another program removed it meanwhile; nothing left to remove" "$T/race.out" || fail "race, the file gone: not said: $(cat "$T/race.out")"
! grep -q 'no backup\|cannot stat\|error' "$T/race.out" || fail "race, the file gone: reported as an error: $(cat "$T/race.out")"
{ printf 'model: x\n'; cat "$(zwiring zyaml)"; } | cmp -s - "$f".ai-dots.bak.[0-9]* || fail "race, the file gone: the backup is not the file as it was"
rm -f "$f".ai-dots.bak.*
"$PLUGIN/install.sh" --yes >/dev/null 2>&1 || fail "race, the file gone: re-install failed"
# Removed and written again (with our block, and a line more) while the
# uninstaller works: not taken as gone, the block is taken out of the new file.
{ printf 'model: x\n'; cat "$(zwiring zyaml)"; } >"$f"; rm -f "$f".ai-dots.bak.*
{ printf 'model: x\nback: 1\n'; cat "$(zwiring zyaml)"; } >"$T/race.back"
RACE_RM=1 RACE_BACK=$T/race.back race 1 "$PLUGIN/uninstall.sh" || fail "race, the file back: uninstall.sh failed: $(cat "$T/race.out")"
printf 'model: x\nback: 1\n' | cmp -s - "$f" || fail "race, the file back: our block is left in it, or the file is not there: $(cat "$f" 2>&1)"
! grep -q "$f is gone" "$T/race.out" || fail "race, the file back: reported as gone: $(cat "$T/race.out")"
"$PLUGIN/install.sh" --yes >/dev/null 2>&1 || fail "race, the file back: re-install failed"
rm -f "$f" "$f".ai-dots.bak.*
ok "zyaml, a change by another writer between plan and rename: planned again from the file as it is then and kept, the backup the replaced file; changed three times: nothing written, said so; removed under the uninstaller: planned again, said when it stays gone, the block taken out when it is back"
# --- read-only hooks files ---------------------------------------------------------
# The snapshot a plan is made from holds the file's bytes, not its mode: a
# read-only hooks file (one that needs no change, then one that does) does
# not stop the next plan, in either script. Changed or not, it stays a file
# its owner cannot write: mode 400.
ro_modes() { # ro_modes <label>: both files are there, mode 400
  local g
  for g in "$f" "$(readlink -f "$SETTINGS")"; do
    [ "$(stat -c %a "$g" 2>&1)" = 400 ] || fail "read-only, $1: $g is mode $(stat -c %a "$g" 2>&1), want 400"
  done
}
printf 'model: x\n' >"$f"; chmod 400 "$f"
jq '.roKeep = 1' "$SETTINGS" >"$T/ro.settings" && cat "$T/ro.settings" >"$SETTINGS"; chmod 444 "$SETTINGS"
"$PLUGIN/install.sh" --yes >"$T/ro.out" 2>&1 || fail "read-only: install.sh failed: $(cat "$T/ro.out")"
{ printf 'model: x\n'; cat "$(zwiring zyaml)"; } | cmp -s - "$f" || fail "read-only: the block is not added to a file of mode 400: $(cat "$T/ro.out")"
ro_modes install
chmod 444 "$SETTINGS"
"$PLUGIN/uninstall.sh" >"$T/ro.out" 2>&1 || fail "read-only: uninstall.sh failed: $(cat "$T/ro.out")"
printf 'model: x\n' | cmp -s - "$f" || fail "read-only: the block is not taken out of a file of mode 400: $(cat "$T/ro.out")"
! grep -q 'omarchy-agent-alert' "$SETTINGS" || fail "read-only: our hooks are left in a settings.json of mode 444: $(cat "$T/ro.out")"
ro_modes uninstall
[ "$(jq -r .roKeep "$SETTINGS")" = 1 ] || fail "read-only: the user's key is lost from settings.json: $(cat "$SETTINGS")"
chmod 600 "$(readlink -f "$SETTINGS")"
jq 'del(.roKeep)' "$SETTINGS" >"$T/ro.settings" && cat "$T/ro.settings" >"$SETTINGS"
rm -f "$f" "$f".ai-dots.bak.* "$T/fake/zyamltool"
ok "a read-only hooks file (settings.json 444, a yaml file 400): both scripts read and replace it, and it stays read-only (400)"
# zfile: ZFILE_HOME names its home
printf '#!/bin/sh\n' >"$T/fake/zfiletool"; chmod +x "$T/fake/zfiletool"
ZFILE_HOME="$T/zfhome" "$PLUGIN/install.sh" --yes >/dev/null 2>&1 || fail "zfile with ZFILE_HOME: install failed"
{ holds_ours zfile "$T/zfhome/hooks/ai-dots.json" && [ ! -e "$(zpath zfile)" ]; } || fail "zfile: ZFILE_HOME not honoured"
ZFILE_HOME="$T/zfhome" "$PLUGIN/uninstall.sh" >/dev/null 2>&1 || fail "zfile with ZFILE_HOME: uninstall failed"
[ ! -e "$T/zfhome/hooks/ai-dots.json" ] || fail "zfile: the uninstaller left \$ZFILE_HOME/hooks/ai-dots.json"
rm -f "$T/fake/zfiletool"
ok "zfile: the row's env variable names the home for installer and uninstaller"
# --- files the plans must refuse ---------------------------------------------------
# keep <label> <file> <script…>: the script leaves <file> byte for byte as it
# was (also its mode), and nothing new next to it (KEEP_BAK=1: but a backup
# <file>.ai-dots.bak.<epoch>). Prints the script's
# output into $T/keep.out and its exit code into $T/keep.rc.
keep() {
  local label=$1 f=$2 d mode; shift 2
  d=$(dirname "$(readlink -f "$f")")
  mode=$(stat -c %a "$(readlink -f "$f")"); chmod u+r "$(readlink -f "$f")"; cp "$(readlink -f "$f")" "$T/keep.before"; chmod "$mode" "$(readlink -f "$f")"
  ls -A "$d" >"$T/keep.ls"
  "$@" >"$T/keep.out" 2>&1; echo $? >"$T/keep.rc"
  [ "$(stat -c %a "$(readlink -f "$f")" 2>&1)" = "$mode" ] || fail "$label: the mode changed: $(stat -c %a "$(readlink -f "$f")" 2>&1), was $mode"
  chmod u+r "$(readlink -f "$f")"; cmp -s "$(readlink -f "$f")" "$T/keep.before" || fail "$label: the file changed: $(od -c "$f" | head -3)"
  chmod "$mode" "$(readlink -f "$f")"
  [ "$(ls -A "$d" | if [ -n "${KEEP_BAK:-}" ]; then grep -v '\.ai-dots\.bak\.[0-9]*$'; else cat; fi)" = "$(cat "$T/keep.ls")" ] ||
    fail "$label: files next to it came or went: $(ls -A "$d" | paste -sd' ')"
}
"$PLUGIN/install.sh" --yes >/dev/null 2>&1 || fail "re-install before the refusals failed"
cp "$SETTINGS" "$T/settings.good"
# Empty and blank JSON files: never "already holds the hooks". settings.json
# stops the installer, as 1.7.2 did; Codex's hooks.json and the key shape's
# file are left out with a warning. The uninstaller leaves all of them.
printf '#!/bin/sh\n' >"$T/fake/zkeytool"; chmod +x "$T/fake/zkeytool"
for c in '' ' \n\t\n' '{}{}' '{} 1' '[]' 'null'; do
  printf '%b' "$c" >"$SETTINGS"
  keep "settings.json '$c', install" "$SETTINGS" "$PLUGIN/install.sh" --yes
  case $c in   # 1.7.2's words where 1.7.2 refused (an empty or blank file, a file that is no hooks file)
  '{}{}') msg="settings.json does not hold exactly one JSON object; left untouched" ;;
  '{} 1' | '[]' | null) msg="could not merge hooks; settings.json untouched" ;;
  *) msg="generated settings.json is not valid JSON; settings.json untouched" ;;
  esac
  { [ "$(cat "$T/keep.rc")" != 0 ] && grep -q "$msg" "$T/keep.out" && ! grep -q 'already holds' "$T/keep.out"; } ||
    fail "settings.json '$c': not refused as 1.7.2 did: $(cat "$T/keep.out")"
  keep "settings.json '$c', uninstall" "$SETTINGS" "$PLUGIN/uninstall.sh"
  cp "$T/settings.good" "$SETTINGS"
  for f in "$CX" "$HOME/.zkey/hooks.json"; do
    mkdir -p "$(dirname "$f")"; printf '%b' "$c" >"$f"
    keep "$f '$c', install" "$f" "$PLUGIN/install.sh" --yes
    { [ "$(cat "$T/keep.rc")" = 0 ] && grep -q "$f is not a hooks file this installer can read; left exactly as it is" "$T/keep.out" && ! grep -q "$f already holds" "$T/keep.out"; } ||
      fail "$f '$c': not refused: $(cat "$T/keep.out")"
    keep "$f '$c', uninstall" "$f" "$PLUGIN/uninstall.sh"
    "$PLUGIN/install.sh" --yes >/dev/null 2>&1   # settings.json holds ours again
    rm -f "$f" "$f".ai-dots.bak.*
  done
done
ok "refused, byte-identical on both scripts: an empty, blank or two-value settings.json (the installer stops), Codex hooks.json and key-shape file (left out with a warning)"
# A folder, or a link that leads nowhere, where the file should be: refused,
# nothing written into it or over it.
for f in "$CX" "$HOME/.zkey/hooks.json"; do
  rm -rf "$f"; mkdir -p "$f"
  "$PLUGIN/install.sh" --yes >"$T/dir.out" 2>&1 || fail "$f a folder: install.sh failed: $(cat "$T/dir.out")"
  { [ -z "$(ls -A "$f")" ] && grep -q "$f is not a regular file" "$T/dir.out"; } || fail "$f a folder: $(ls -A "$f") / $(cat "$T/dir.out")"
  rmdir "$f"; ln -s loop1 "$(dirname "$f")/loop2"; ln -s loop2 "$(dirname "$f")/loop1"; ln -s loop1 "$f"
  "$PLUGIN/install.sh" --yes >"$T/dir.out" 2>&1 || fail "$f a link loop: install.sh failed: $(cat "$T/dir.out")"
  { [ "$(readlink "$f")" = loop1 ] && grep -q "$f is not a regular file" "$T/dir.out"; } || fail "$f a link loop: $(ls -l "$f") / $(cat "$T/dir.out")"
  rm -f "$f" "$(dirname "$f")"/loop[12]
done
ok "a folder or a link loop in the place of Codex's hooks.json or the key shape's file: refused, nothing written into or over it"
# A rename that fails (a full disk, say): the script stops, the file as it
# was, no temp file next to it.
F=$HOME/.zkey/hooks.json; echo '{"mine": 1}' >"$F"
mkdir -p "$T/nomv"; cat >"$T/nomv/mv" <<FAKE
#!/bin/bash
[ "\${*: -1}" != '$F' ] || { echo "mv: cannot move (test)" >&2; exit 1; }
exec '$(command -v mv)' "\$@"
FAKE
chmod +x "$T/nomv/mv"
KEEP_BAK=1 keep "zkey, the rename fails" "$F" env PATH="$T/nomv:$PATH" "$PLUGIN/install.sh" --yes
for t in "$(dirname "$F")"/.hooks.json.*; do [ ! -e "$t" ] || fail "zkey, the rename fails: a temp file is left: $t"; done
[ "$(cat "$T/keep.rc")" != 0 ] || fail "zkey, the rename fails: install.sh ran to the end: $(cat "$T/keep.out")"
grep -q "could not write $F; it is left exactly as it was" "$T/keep.out" || fail "zkey, the rename fails: no error naming the file: $(cat "$T/keep.out")"
rm -f "$F" "$F".ai-dots.bak.*
ok "a rename that fails stops the installer: the file as it was, no temp file left"
# The file shape's ownership test without sha256sum: a foreign file stays.
F=$HOME/.zfile/hooks/ai-dots.json; mkdir -p "$(dirname "$F")"; echo '{"mine": true}' >"$F"
mkdir -p "$T/nosha"; printf '#!/bin/sh\nexit 1\n' >"$T/nosha/sha256sum"; chmod +x "$T/nosha/sha256sum"
keep "zfile without sha256sum, uninstall" "$F" env PATH="$T/nosha:$PATH" "$PLUGIN/uninstall.sh"
rm -f "$F"
ok "zfile: with sha256sum failing, a foreign file is not taken for ours"
rm -f "$T/fake/zkeytool"
# Unreadable (mode 000) files: byte-identical, mode kept, on both scripts.
for z in zkey zyaml zfile; do printf '#!/bin/sh\n' >"$T/fake/${z}tool"; chmod +x "$T/fake/${z}tool"; done
for f in "$SETTINGS" "$CX" "$HOME/.zkey/hooks.json" "$HOME/.zyaml/config.yaml" "$HOME/.zfile/hooks/ai-dots.json"; do
  mkdir -p "$(dirname "$f")"; [ -e "$f" ] || echo '{"mine": 2}' >"$f"; chmod 000 "$f"
  keep "$f mode 000, install" "$f" "$PLUGIN/install.sh" --yes
  keep "$f mode 000, uninstall" "$f" "$PLUGIN/uninstall.sh"
  chmod 600 "$f"
  if [ "$f" = "$SETTINGS" ]; then cp "$T/settings.good" "$f"; else rm -f "$f" "$f".ai-dots.bak.*; fi
done
ok "a file it cannot read (mode 000), per shape: byte-identical and mode 000 after install and uninstall"
# yaml: lines of the user's under our block's hooks key; a CR; a block at the
# end without its last newline. Refused on both scripts.
F=$HOME/.zyaml/config.yaml; BLOCK=$(cat "$PLUGIN/hooks/zyaml-hooks.yaml"; echo .); BLOCK=${BLOCK%.}
RETIRED='hooks:\n  old_block: 1\n'
for c in "model: x\n${BLOCK}  on_tool_call:\n    - command: mine\n" "model: x\n${BLOCK}\n  on_tool_call: [mine]\n" \
  "model: x\n${RETIRED}  mine: 2\nother: 3\n" "model: x\r\n${BLOCK}" "model: x\n${BLOCK%?}" \
  "a:\n  x: 1\n${BLOCK}# mine\n  on_tool_call: x\n" "a:\n  x: 1\n${RETIRED}# mine\n  on_tool_call: x\n" \
  "a: 1\n${BLOCK}  # c\n\n# d\n\n  y: 1\n" "a: 1\n${BLOCK}# c\n  - y\n" "a: 1\n${BLOCK}\tb: 1\n" "a: 1\n${BLOCK}- y\n" \
  "a: 1\n${BLOCK}${BLOCK}# c\n  y: 1\n"; do
  printf '%b' "$c" >"$F"
  keep "zyaml '$c', install" "$F" "$PLUGIN/install.sh" --yes
  grep -q "$F: lines of your own follow our block\|$F has Windows line ends" "$T/keep.out" || fail "zyaml '$c', install: no reason given: $(cat "$T/keep.out")"
  keep "zyaml '$c', uninstall" "$F" "$PLUGIN/uninstall.sh"
done
# yaml_to <script> <file before> <file after> (printf %b texts): the script
# turns the one into the other.
yaml_to() {
  printf '%b' "$2" >"$F"; printf '%b' "$3" >"$T/yaml.want"
  if [ "$1" = install ]; then "$PLUGIN/install.sh" --yes >"$T/yaml.out" 2>&1; else "$PLUGIN/uninstall.sh" >"$T/yaml.out" 2>&1; fi ||
    fail "zyaml $1 over '$2' failed: $(cat "$T/yaml.out")"
  cmp -s "$F" "$T/yaml.want" || fail "zyaml $1 over '$2': got '$(cat "$F")'"
  rm -f "$F".ai-dots.bak.*
}
yaml_to uninstall "model: x\n${BLOCK}other: 3\n" "model: x\nother: 3\n"
yaml_to uninstall "a: 1\n${BLOCK}# c\n\n  # d\nz: 1\n" "a: 1\n# c\n\n  # d\nz: 1\n"
yaml_to uninstall "a: 1\n${BLOCK}# c\n" "a: 1\n# c\n"
yaml_to uninstall "a: 1\n${BLOCK}${BLOCK}" "a: 1\n"
yaml_to uninstall "a: 1\n${RETIRED}${BLOCK}z: 1\n" "a: 1\nz: 1\n"
yaml_to install "a: 1\n${RETIRED}${BLOCK}" "a: 1\n${BLOCK}"
yaml_to install "a: 1\n${BLOCK}${BLOCK}" "a: 1\n${BLOCK}"
yaml_to install "a: 1\n${BLOCK}# c\nz: 1\n" "a: 1\n${BLOCK}# c\nz: 1\n"
grep -q 'already holds the hooks' "$T/yaml.out" || fail "zyaml, one block before a key: not left as it is: $(cat "$T/yaml.out")"
rm -f "$F" "$F".ai-dots.bak.*
for z in zkey zyaml zfile; do rm -f "$T/fake/${z}tool"; done
ok "zyaml: past blank and comment lines, a block followed by anything but a top-level key (indented lines, a list item, a tab), a CR, a block cut at the end: refused on both scripts; every copy goes on uninstall, a retired block or a second copy on install, comments and keys after the block stay"
# Codex's hooks.json, linked, with a .bak of the user's beside the link: no
# warning about older backups (that one is about settings.json only).
mkdir -p "$T/cxdrive"; echo '{}' >"$T/cxdrive/hooks.json"; rm -f "$CX"; ln -s "$T/cxdrive/hooks.json" "$CX"; echo '{"mine":1}' >"$CX.bak.mine"
"$PLUGIN/install.sh" --yes >"$T/cxlegacy.out" 2>&1 || fail "linked Codex hooks.json: install failed"
"$PLUGIN/uninstall.sh" >>"$T/cxlegacy.out" 2>&1 || fail "linked Codex hooks.json: uninstall failed"
! grep -q "older backups of your linked hooks.json" "$T/cxlegacy.out" || fail "a .bak of the user's beside a linked Codex hooks.json is called an older backup of ours"
rm -f "$CX" "$CX.bak.mine"
ok "no 'older backups' warning for a linked Codex hooks.json"
# An old Claude Code: the warning comes in the preflight, before step 1 and 2.
printf '#!/bin/bash\necho "2.1.100 (Claude Code)"\n' >"$T/fake/claude"
"$PLUGIN/install.sh" --yes >"$T/old.out" 2>&1 || fail "old Claude Code: install failed"
w=$(grep -n 'Claude Code 2.1.100 is older than' "$T/old.out" | cut -d: -f1); s2=$(grep -n 'omarchy-workspace-dots.hook\|Enabling\|Replacing' "$T/old.out" | head -1 | cut -d: -f1)
{ [ -n "$w" ] && [ -n "$s2" ] && [ "$w" -lt "$s2" ]; } || fail "old Claude Code: the warning is not before step 2 (line $w, step 2 at ${s2:-none}): $(cat "$T/old.out")"
printf '#!/bin/bash\necho "2.1.258 (Claude Code)"\n' >"$T/fake/claude"
ok "an old Claude Code is named in the preflight, before anything is installed"
# The registry, as the installer reads it (lib/registry.sh): a row that
# fails one pattern of any column, or names a name or a process another row
# has, is a bad row, named by its line; the rows around it still count.
for row in 'bada events - bada ~/../x - f -' 'badb events - badb /etc - f -' 'badc events - badc ~/.c - f' \
  'badd shell - badd ~/.d - f -' 'bade events - claude ~/.e - f -' 'badf events - badf ~/.f lower f -' \
  'badg events - badg ~/.g - /etc/passwd -' 'badh events - badh ~/.h - a/../f -' 'badi events $(touch) badi ~/.i - f -' \
  'badk events -x badk ~/.k - f -' 'badl events - abcdefghijklmnop ~/.l - f -' 'badm events - badm ~/.m - f all' \
  'badn events - badn ~/.n - f - extra' 'bado events - bad* ~/.o - f -' 'badp events - badp ~/.p - f/ -' \
  'claude events - other ~/.y - f -' 'Badr events - badr ~/.r - f -' \
  'zz events - zz ~/a//b - x -' 'zz events - zz ~/a/ - x -' 'zz events - zz ~/. - x -' 'zz events - zz ~/./a - x -' \
  'zz events - zz ~/a - x//y -' 'zz events - zz ~/a - . -' 'zz events - zz ~/a - ./x -' 'zz events - zz ~/a - x/. -'; do
  printf '%s\n' 'claude events - claude ~/.claude - settings.json -' "$row" 'goodz events - goodz ~/.goodz - f - # a comment' >"$T/reg1"
  got=$(bash -c '. "$1/lib/registry.sh"; registry_rows "$2"; echo "${AGENTS[*]} / ${REG_BAD[*]}"' _ "$PLUGIN" "$T/reg1")
  [ "$got" = "claude goodz / 2" ] || fail "registry row '$row': agents / bad lines are '$got'"
done
printf '%s\n' 'zz events - zz ~/.a/b - c/.d -' >"$T/reg1"
[ "$(bash -c '. "$1/lib/registry.sh"; registry_rows "$2"; echo "${AGENTS[@]}"' _ "$PLUGIN" "$T/reg1")" = zz ] || fail "registry row ~/.a/b c/.d refused"
ok "registry: a row off any column's pattern (a home or file cell with an empty or \".\" path segment too), or a second name or process, is a bad row named by its line"
# === the security read ===============================================================
# Cases for the findings of a security read of the installer. Each sets up
# what it needs: the cases above leave Claude Code's hooks in settings.json
# and no scratch agent on PATH.
ztool() { printf '#!/bin/sh\n' >"$T/fake/${1}tool"; chmod +x "$T/fake/${1}tool"; }
"$PLUGIN/install.sh" --yes >/dev/null 2>&1 || fail "re-install before the security cases failed"
# --- L5: $USER names no folder that is removed ------------------------------------
# The old plugin's id is "<user>.workspaces", and its folder is removed with
# rm -rf. A $USER that is no plain name (here it leads out of the plugins
# folder, to $HOME/victim.workspaces) skips that step in both scripts.
VICTIM="$HOME/victim.workspaces"
mkdir -p "$VICTIM"; echo 'abc dots' >"$VICTIM/.dots-sync"; echo mine >"$VICTIM/keep"
[ "$(readlink -f "$HOME/.config/omarchy/plugins/../../../victim.workspaces")" = "$VICTIM" ] || fail "USER: the test's path does not lead to $VICTIM"
for s in "install.sh --yes" uninstall.sh; do
  : >"$LOG"
  # shellcheck disable=SC2086 # the script and its option
  USER='../../../victim' "$PLUGIN"/$s >"$T/user.out" 2>&1 || fail "USER=../../../victim: $s failed: $(cat "$T/user.out")"
  [ "$(cat "$VICTIM/keep" 2>/dev/null)" = mine ] || fail "USER=../../../victim: $s removed $VICTIM, a folder outside the plugins folder"
  ! grep -q 'victim' "$LOG" || fail "USER=../../../victim: $s handed the name to omarchy: $(grep victim "$LOG")"
done
rm -rf "$VICTIM"
"$PLUGIN/install.sh" --yes >/dev/null 2>&1 || fail "re-install after the USER cases failed"
ok "a \$USER that is no plain name (../../../victim): the old-plugin step is skipped by both scripts, nothing outside the plugins folder removed"
# --- M1: the yaml plan appends only to a document it can read as plain -----------
# Our block is appended in column 0, so the plan must know that this makes a
# new top-level key and not a second hooks key: the agent's loader keeps the
# last of two, and the user's own hooks would stop running. Refused, the
# file byte for byte, on a hooks key the old test on the text did not see
# (after a byte order mark, as "? hooks", under a tag or an anchor, brought
# in by a merge key, behind a line break that is no newline, with an escape
# in its quotes), and on a document the append would break (indented or in
# braces as a whole, a list, a "..." or a second "---" line, a key without
# its space, a list item under a key that has a value or lines of its own).
ztool zyaml
F=$HOME/.zyaml/config.yaml; mkdir -p "$(dirname "$F")"
BLOCK=$(cat "$PLUGIN/hooks/zyaml-hooks.yaml"; echo .); BLOCK=${BLOCK%.}
for c in '\xef\xbb\xbfhooks:\n  pre_tool_call:\n    - command: guard\n' '? hooks\n: {pre_tool_call: []}\n' '!!str hooks:\n  x: 1\n' \
  '&k hooks:\n  x: 1\n' 'base: &b\n  hooks:\n    x: 1\n<<: *b\n' 'model: x\xe2\x80\xa8hooks:\n  x: 1\n' 'model: x\xc2\x85hooks:\n  x: 1\n' \
  '"ho\\x6fks":\n  x: 1\n' '  model: x\n  other: 1\n' '{model: x}\n' '- a\n' 'model: x\n...\n' 'model: x\n---\nother: 1\n' 'model:x\n' \
  '--- {model: x}\n' '%YAML 1.1\n---\nmodel: x\n' 'model: x\n- a\n' 'model:\n  a: 1\n- b\n' 'list:\n-a\n'; do
  printf '%b' "$c" >"$F"
  keep "zyaml '$c', install" "$F" "$PLUGIN/install.sh" --yes
  grep -q "$F .*left exactly as it is, no zyaml hooks added" "$T/keep.out" || fail "zyaml '$c', install: not refused with a reason: $(cat "$T/keep.out")"
  ! grep -q "Added the hooks to $F\|$F already holds" "$T/keep.out" || fail "zyaml '$c': reported as added"
  "$PLUGIN/uninstall.sh" >"$T/keep.out" 2>&1 || fail "zyaml '$c': uninstall failed: $(cat "$T/keep.out")"
  cmp -s "$F" "$T/keep.before" || fail "zyaml '$c', uninstall: the file changed: $(od -c "$F" | head -3)"
  "$PLUGIN/install.sh" --yes >/dev/null 2>&1 || fail "zyaml '$c': re-install of the others failed"
done
# Accepted, the block appended and the user's bytes kept: comments and blank
# lines, "---" as the first line, a last line without its newline, quoted
# keys, a block scalar that holds the word, a value in brackets over lines,
# a list under a key with its items in the first column (as PyYAML and
# ruamel write one by default).
for c in 'model: x\ntoolsets:\n- a\n- name: b\n  url: c\n-\n  d: 1\n# c\n\n- e\nother: 1\n' 'list: # c\n- a\n' 'model: x\n' '# c\n\nmodel: x\n  # in\n\nother:\n  - a\n# end\n' '---\nmodel: x\n' '# c\n--- # d\nmodel: x\n' \
  '"model": x\n\x27other\x27 : 1\n' 'notes: |\n  hooks: no\n\n  text\nlist: [a,\n  b]\n_v-1: 2\n'; do
  yaml_to install "$c" "$c$BLOCK"
  yaml_to uninstall "$c$BLOCK" "$c"
done
yaml_to install 'model: x' "model: x\n$BLOCK"
rm -f "$F" "$F".*bak.* "$T/fake/zyamltool"
ok "zyaml: a hooks key in a form the text test missed, and a document the append would break, are refused byte for byte on both scripts; plain documents (comments, ---, quoted keys, block scalars, first-column lists, no last newline) get the block"
# --- L1: a hooks key of the user's is named, and no second one is suggested -------
# The refusal says the file has a hooks key of its own and prints our event
# entries without their "hooks:" line: pasted as a second hooks key they
# would switch the user's own hooks off. Any other refusal prints the block whole.
ztool zyaml
F=$HOME/.zyaml/config.yaml; mkdir -p "$(dirname "$F")"
for c in 'model: x\nhooks:\n  on_tool_call:\n    - command: mine\n' 'model: x\n"hooks" : []\n'; do
  printf '%b' "$c" >"$F"
  keep "zyaml '$c', install" "$F" "$PLUGIN/install.sh" --yes
  grep -q "$F has a hooks: key of its own" "$T/keep.out" || fail "zyaml '$c': the refusal does not name the user's hooks key: $(cat "$T/keep.out")"
  ! grep -q "is not a hooks file this installer can read" "$T/keep.out" || fail "zyaml '$c': still called a file the installer cannot read"
  sed -n '/^To add them by hand/,$p' "$T/keep.out" >"$T/advice"
  grep -q 'never a second hooks: key' "$T/advice" || fail "zyaml '$c': the advice does not warn of a second hooks key: $(cat "$T/advice")"
  ! grep -qx 'hooks:' "$T/advice" || fail "zyaml '$c': the block to paste still starts with its own hooks: line"
  [ "$(tail -n +2 "$PLUGIN/hooks/zyaml-hooks.yaml" | grep -Fxc -f - "$T/advice")" = "$(tail -n +2 "$PLUGIN/hooks/zyaml-hooks.yaml" | wc -l)" ] ||
    fail "zyaml '$c': the event entries are not printed: $(cat "$T/advice")"
done
printf '{model: x}\n' >"$F"
keep "zyaml, another refusal" "$F" "$PLUGIN/install.sh" --yes
sed -n '/^To add them by hand/,$p' "$T/keep.out" | grep -qx 'hooks:' || fail "zyaml, a refusal without a hooks key of the user's: the block is not printed whole"
grep -q "^To add them by hand, put this block into $F, unless it is already there:" "$T/keep.out" || fail "zyaml, a refusal without our block: the advice does not say 'unless it is already there': $(cat "$T/keep.out")"
# A refused file that already holds our block is never told to add it: a
# document that is not plain with another "hooks" in it or the block twice,
# a block cut at the end, a hooks key of the user's next to the block.
B=$PLUGIN/hooks/zyaml-hooks.yaml
held() { # held <label>: the installer refuses $F, says the block is there, and does not say to add it
  keep "zyaml, $1, install" "$F" "$PLUGIN/install.sh" --yes
  ! grep -q "Added the hooks to $F\|$F already holds the hooks" "$T/keep.out" || fail "zyaml, $1: not refused: $(cat "$T/keep.out")"
  ! grep -q 'To add them by hand' "$T/keep.out" || fail "zyaml, $1: a file that holds our block is told to add it: $(cat "$T/keep.out")"
  grep -q "^$F already holds our block: do not add it a second time" "$T/keep.out" || fail "zyaml, $1: not told that the block is there: $(cat "$T/keep.out")"
}
{ printf '\xef\xbb\xbfmodel: x\n'; cat "$B"; printf '? hooks\n: {}\n'; } >"$F"; held "not plain, our block and another hooks"
{ printf '{model: x}\n'; cat "$B" "$B"; } >"$F"; held "not plain, our block twice"
{ printf 'model: x\n'; cat "$B"; } >"$F"; truncate -s -1 "$F"; held "our block cut at the end"
{ printf 'hooks:\n  on_tool_call:\n    - command: mine\n'; cat "$B"; } >"$F"
keep "zyaml, a hooks key of the user's and our block" "$F" "$PLUGIN/install.sh" --yes
grep -q "^$F also holds our block, as a hooks: key of its own" "$T/keep.out" || fail "zyaml, a hooks key of the user's and our block: the block is not named: $(cat "$T/keep.out")"
rm -f "$F" "$T/fake/zyamltool"
ok "zyaml, a hooks key of the user's: named as the reason; the event entries printed without a second hooks: line, with the warning; any other refusal prints the whole block; a refused file that holds our block is not told to add it"
echo PASS
