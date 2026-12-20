---
name: omarchy-workspace-dots
description: Install or adapt "ai_dots" v1.8.2 — a per-workspace status light in the Omarchy bar for coding-agent sessions, Claude Code, Codex, Hermes, Antigravity and Grok Build today (see docs/agents/; white = working, yellow = needs input, green = finished, red = turn failed, Claude Code and Hermes only; several sessions per workspace, dots follow moved windows; green, red and yellow also play a sound). Use when a user on Omarchy/Hyprland asks to see from the bar which workspace's AI session is running, done or blocked.
---

# ai_dots — agent instructions

You are installing a known-good, already-verified feature. **Do not redesign
it.** Copy the files, run the installer, run the tests, verify with the user.
Deviate only where this machine differs, and say so.

## 1. Preflight (read-only, do all of it before changing anything)

```bash
omarchy --version 2>/dev/null; pacman -Q omarchy 2>/dev/null; hyprctl version | head -1; claude --version
omarchy plugin list | grep -E 'workspaces|bar '
command -v jq flock ss hyprctl
jq .hooks ~/.claude/settings.json          # existing hooks? installer strips only ours, keeps the rest
readlink -f ~/.claude/settings.json        # a symlink is fine: the installer writes through it
cat ~/.config/omarchy/shell.json | jq '.bar.layout.left'
ls ~/.config/omarchy/plugins/
grep -E '^(yellow|green|muted|red) ' ~/.local/state/omarchy/current/theme/colors.toml   # dot colours
# How are Claude sessions launched? This decides the workspace-resolution path.
for p in $(pgrep -x claude); do c=$p; for i in 1 2 3 4 5 6; do pp=$(awk '/^PPid:/{print $2}' /proc/$c/status); printf '%s(%s) <- ' "$(cat /proc/$c/comm)" "$c"; c=$pp; [ "$c" -le 1 ] && break; done; echo; done
hyprctl -j clients | jq -r '.[] | "\(.pid) ws=\(.workspace.id) \(.address) \(.class)"'
```

Requirements: Omarchy 4.x with the Quickshell bar (`omarchy plugin` exists),
`jq`, `flock` (util-linux), `ss` (iproute2), Claude Code ≥ 2.1.241 with the
ten hook events in `hooks/claude-hooks.json` (`UserPromptSubmit`,
`PreToolUse`, `PostToolUse`, `PostToolUseFailure`, `PermissionRequest`,
`Notification`, `Stop`, `StopFailure`, `PostCompact`, `SessionEnd`; check
with `grep -c PostToolUseFailure "$(readlink -f "$(command -v claude)")"` if
in doubt), `patch`. Verified on Omarchy 4.6.0-1 / Hyprland 0.57.2 /
Quickshell 0.3.2 / Claude Code 2.1.337, and installed by the README on a
fresh Omarchy 4.6.1 (v1.5.0); on Omarchy 4.5.0-3 / Hyprland 0.56.2 /
Quickshell 0.3.2 / Claude Code 2.1.336 with two monitors and herdr 0.9.5
(v1.4.0); v1.3.0 on the same stack with Claude Code 2.1.319; v1.2.0 on
Omarchy 4.0.4 / Quickshell 0.3.1 / Claude Code 2.1.288, with and without
herdr 0.8.2 — v1.2.0 does not work on Omarchy 4.5.

## 2. Install

```bash
omarchy plugin add https://github.com/Dabu333/omarchy-workspace-dots
~/.config/omarchy/plugins/dabu333.workspace-dots/install.sh
```

ai_dots is an Omarchy plugin (`manifest.json`, id
`dabu333.workspace-dots`, `omarchy.clonedFrom: "omarchy.workspaces"`).
`omarchy plugin add` clones it over HTTPS into
`~/.config/omarchy/plugins/dabu333.workspace-dots`, so the code can be read
before `install.sh` runs; `install.sh` refuses to run without that folder.
Before it changes `~/.claude/settings.json`, `install.sh` says which hooks it
adds and asks `Add the hooks? [y/N]` (Enter = no; "no" leaves the file alone,
installs the rest and prints the block to paste). An agent has no terminal on
stdin, and there the installer stops before any change: ask the user whether
the hooks may be added, and on their yes run `install.sh --yes`.
The installer's other question is a separate one, and `--yes` does not
answer it: when another workspace widget is in the bar (the user's own
clone, often "My Workspaces", or Omarchy's own `omarchy.workspaces` next to
ai_dots; `omarchy plugin list --json` shows it `enabled`, a clone with
`clonedFrom: "omarchy.workspaces"`), it can be disabled so ai_dots takes its
place (its folder stays). Ask the user about the hooks and about that widget
as two questions. Only on their yes to the widget add `--replace-widget`
(`install.sh --yes --replace-widget`). On their no, leave `--replace-widget`
out: the installer keeps that widget, and the bar shows two rows until they
run `omarchy plugin disable <id>`. Never add `--replace-widget` without
their yes to that question.
When `codex` is on the `PATH`, the installer puts the same question for
Codex's `~/.codex/hooks.json` (`$CODEX_HOME/hooks.json` when set; nine hooks,
`hooks/codex-hooks.json`), and `--yes` answers both: ask the user about both
files first. Codex then runs the hooks only after the user has confirmed
them in Codex's own review (at its next start, or `/hooks`); never write a
trust record or skip that review, and never change `hooks/codex-hooks.json`
(a changed entry makes every user review it again; `tests/codex.sh` holds
the hashes). Rules and limits: `docs/agents/codex.md`.
Update: `omarchy plugin update dabu333.workspace-dots`, then `install.sh`
again (it rebuilds the widget and brings the hooks up to date; the helper
runs from the plugin folder, so the update itself replaced it). Nothing is
copied out of the plugin folder and `install.sh` uses no `sudo`; when an
install up to v1.4.0 left root-owned copies in `/usr/local`, it prints the
`sudo rm -rf …` command for the user to run. An older install
(plugin `<user>.workspaces` holding `.dots-sync`) is swapped for the new
plugin by `install.sh`, at the same place in the bar.

If the user wants it done by hand, follow `docs/install.md` exactly;
the pieces are `bin/omarchy-agent-alert` and `assets/sounds/*.mp3` (both
used in place, in the plugin folder), the bar widget, and
`hooks/claude-hooks.json` merged into `~/.claude/settings.json`. The bar
widget is **generated**, never copied: `bin/omarchy-workspace-dots-sync`
applies `plugin/workspaces-dots.patch` to the installed stock
`Workspaces.qml` and puts `plugin/AgentAlerts.js`, `AgentAlertState.qml`,
`AgentDot.qml` beside it in the plugin's git-ignored `build/` folder;
`hooks/omarchy-workspace-dots.hook` in
`~/.config/omarchy/hooks/{post-update,post-boot}.d/` reruns it after every
update. The committed `Workspaces.qml` at the repo root is only a loader: it
loads `build/Workspaces.qml`, or the stock widget while `build/` is empty, and
forwards what the bar injects (`bar`, `moduleName`, `settings`, `fixedEdge`,
`inTraySection`, `underFullscreen`) and `refresh()`. Never edit
`build/Workspaces.qml`: the next sync overwrites it. Never write a tracked
file from the sync: `omarchy plugin update` (`git merge --ff-only`) refuses
on local changes. A change to the dots goes into `plugin/`; a change
to which pills exist belongs to upstream.

Never hand-edit `~/.config/omarchy/shell.json`; `omarchy plugin enable/disable`
own it. Back up before touching `~/.claude/settings.json` (no git here).
The installer deletes and overwrites nothing in the state directory: the
state file and the `.agent-alerts.*` files next to it belong to the helpers of
the live sessions, so their dots survive an update. It only creates
`{"sessions":{}}` when the file is missing (staged, then `ln`, which never
overwrites). Records of an older version are read as they are and pruned by
the helper. Keep it that way: a reset or a cleanup there needs every writer
of every version coordinated, and wipes the dots of sessions waiting for input.

## 3. Verify — do not report success without this

1. `cat ~/.local/state/omarchy/agent-alerts.json` → `{"sessions":{}}` exists,
   mode 600.
2. Run the scripts that need no bar and no focus, from the checkout:
   ```bash
   tests/run-headless.sh
   ```
   `tests/sync.sh` (a) checks that the patch fits the stock widget installed
   on this machine; red there means Omarchy moved an anchor line.
   They use scratch directories and fakes; the real state file, settings and
   system are never touched. Each ends with an `ok:` list and exit 0.
   `tests/replay.sh` replays hook traces of real sessions
   (`tests/fixtures/README.md`). When the user reports a wrong colour, record
   a matching scenario with `tests/capture.sh` (a real session; it has seven,
   add one if none fits) and replay its trace before changing the helper.
3. Run the bar tests. `tests/move.sh` opens a scratch terminal directly on
   a workspace that no monitor shows (nothing on the user's screen changes),
   moves it with the dispatcher between such workspaces and reads the pills
   from screenshots of the focused monitor's bar (`grim`, `magick`).
   `tests/multi.sh` additionally launches three headless `claude -p` sessions
   and, in its last part, switches the user's focus away and back for about a
   second — say so before running it; every monitor ends on the workspace it
   showed. Any number of monitors, anywhere in the layout, works. Since
   Omarchy 4.5 each monitor's bar shows its own block (ws 1–10, 11–20, …,
   labelled 1–10); the tests take Hyprland's ids. They need pills among the
   first five of the focused monitor's block whose workspace no monitor shows and that show no dot
   (`tests/move.sh` two, `tests/multi.sh` one). A dot of the user's own
   sessions blocks its pill: white while that session works, green until
   the user has looked at its workspace.
   ```bash
   tests/blocks.sh && tests/move.sh && tests/multi.sh
   ```
   `tests/blocks.sh` checks every monitor's bar against its own block.
   If the user runs `herdr`, also `tests/herdr.sh`: a herdr session of its
   own in two windows that open directly on workspaces off screen, and one
   short interactive Claude session (sonnet) in it, prompted through herdr's
   CLI. It needs the same two free pills as `tests/move.sh`.
   Without `grim`/`magick`, seed a record from the user's terminal instead
   and look at the bar (`grim -g "$(hyprctl -j monitors | jq -r '.[] | select(.focused) | "\(.x),\(.y) 600x44"')" -s 3 /tmp/bar.png`, or ask):
   ```bash
   helper=~/.config/omarchy/plugins/dabu333.workspace-dots/bin/omarchy-agent-alert
   echo '{"session_id":"test"}' | $helper running   # white dot on this workspace's pill
   jq . ~/.local/state/omarchy/agent-alerts.json     # state running, win = this window's address, pid null
   echo '{"session_id":"test"}' | $helper done      # green
   echo '{"session_id":"test"}' | $helper clear
   ```
   The helper resolves the window of whatever shell pipes into it, so this
   works from any terminal; a `pid: null` record is never pruned, hence the
   final `clear`.
4. Ask the user for the real signal: send a prompt on workspace N → white at
   once; trigger a permission prompt → yellow; approve → white once the tool
   finishes; turn ends → green; leave N → gone; move the terminal to another
   workspace → the dot follows. `tests/hooks.sh` drives the same lifecycle
   (batch with a slow approval, deny with a message, Esc, `/exit`) in a
   pseudo-terminal without touching focus; it takes ~45 s, and its 300 ms
   assertion held at load 5 (the helper writes a prompt's yellow in under
   100 ms; see the trap "Every process start counts").

## 4. Known traps (each cost a session — do not rediscover them)

- **`PreToolUse` fires before the permission dialog.** It is not an approval
  signal. The approval signal is the `PostToolUse` / `PostToolUseFailure` of
  the thread or agent that asked, whose fingerprint
  (`sha1(tool_name, tool_input)`) matches its open prompt; `PermissionRequest`
  carries no `tool_use_id`, hence the fingerprint. `AskUserQuestion`'s
  `PostToolUse` carries the user's answers inside `tool_input` (`answers`,
  `annotations`); the fingerprint drops those two keys for that tool,
  otherwise yellow stays on after every answer. A `PreToolUse` of the same
  thread or agent within 2 s of its prompt opening is a sibling of the same
  batch (siblings start before the dialog) and must keep yellow; one later
  than 2 s means that dialog was resolved (a deny fires no hook, for an agent
  too). Keep both rules.
- **Prompts are a list with owners, not one slot.** The record's `open` holds
  one `{by, tool, at}` per waiting dialog; `by` is the `agent_id` of the
  `PermissionRequest` (`""` = main thread). Claude Code shows a main-thread
  dialog before an agent's that is already open (captured with 2.1.284), so
  dialogs are not answered in request order: a single "newest prompt wins"
  slot goes white after the main dialog is answered while the agent's is on
  screen. An entry closes only on its owner's own `PostToolUse` /
  `PostToolUseFailure` (same fingerprint) or next `PreToolUse` (≥ 2 s), its
  hand-back, a `Stop` that does not list the owner as running (main-thread
  entries always end with `Stop`), or a prompt the user typed (closes all).
  A `UserPromptSubmit` whose prompt starts with `<task-notification>` or
  `Another Claude session sent a message:` is not the user: it closes only
  the entries of the `<task-id>`s it names (a task notification fires each
  time that agent stops). Events of anyone else never close an entry.
- **`Stop` does not fire on Esc or a plain deny.** `idle_prompt` (60 s of
  silence, in the `Notification` matcher and in the helper) is the only
  correction: it closes the main thread's prompts and turns a running/input
  record into done (an agent's prompt stays open). It is guarded: a
  record younger than 2 s is left alone, done/error are never touched, and
  neither is a record whose `bg` is non-empty (next trap). Every other
  `Notification` type is guarded the same way (they are sent ≥ 6 s after the
  dialog opened and are fire-and-forget, so a late one can land after the
  answer).
- **`Stop` is not "finished" while background tasks run.** Its payload
  carries `background_tasks`: `[{id, type: "subagent"|"shell", status:
  "running", …}]`, or `[]`. Non-empty → the helper writes `running` (`input`
  while a listed agent's prompt is open) and keeps the ids in `bg`; Claude
  Code sends `idle_prompt` 60 s after that `Stop` even while agents work, so
  `idle_prompt` must ignore such a record. Only `Stop` sets `bg`; every other
  write carries it over, and the fast path compares state, `open` and `bg`,
  or a `Stop` that changes only `bg` is skipped. A task that ends on its
  own hands back a turn (`UserPromptSubmit` whose prompt starts with
  `<task-notification>`), and that turn's `Stop` brings the new list. An
  agent stopped from `/tasks` does the same (`<status>killed</status>`, and
  no `SubagentStop`). A shell stopped from `/tasks` fires nothing at all.
  Background shells count as work by the owner's choice; to exclude them,
  filter `type == "subagent"` in the `done` branch.
- **Not every `agent_id` is a subagent.** Right after a main-thread `Stop`,
  Claude Code forks the conversation to suggest the next prompt
  (`promptSuggestionEnabled`, on by default in interactive sessions). The
  fork's payloads carry an `agent_id` but no `agent_type` (a subagent's carry
  both, per the hooks docs), no `SubagentStart` fires for it, and every tool
  it tries is denied, so only its `PreToolUse` fires, 1.4–2.2 s after `Stop`
  (captured with 2.1.284). Such tool events may act only on a running/input
  record: one that writes `running` turns a finished session white again
  until its next turn ends.
- **`clear --sid S --at T` removes exactly one done/error record.** The
  widget calls it once the workspace showing S left the screen; a
  `running`/`input` of another session on that workspace, and S finishing
  again with a newer `at`, must survive. Plain `clear` (by `session_id` on
  stdin) is `SessionEnd`.
- **Core and adapter.** `bin/omarchy-agent-alert` knows no agent; what
  Claude Code's hook payload means is in `lib/agents/claude.sh`, which
  writes only through the core's `write_state` / `clear_record`. Change a
  Claude rule there, never in the core; the contract is in
  `docs/design.md`, "Agents and adapters". A record's key is
  `claude:<session id>`.
- **The pill maps records to workspaces by window address**
  (`rec.win` against `Hyprland.toplevels`), falling back to `rec.ws` only
  when `win` is empty. Keep that order: a `ws` fallback for a closed window
  resurrects dead dots.
- **Yellow/green come from `$HOME/.local/state/omarchy/current/theme/colors.toml`**
  (`yellow`, `green` keys), not from `Color` — it exposes only
  foreground/background/accent/urgent/muted. The widget reloads them on file
  change and on `Color.shellValuesChanged` (the shell's theme-switch IPC).
- **Acknowledgement lives at the widget root** (`Connections` on
  `Hyprland.onRawEvent`, comparing the set of visible workspaces over all
  monitors before and after), not per pill: the Repeater rebuilds pills when
  `Hyprland.workspaces.values` changes, often at the same moment as a focus
  change, and a per-pill handler is lost. Special workspaces have `id ≤ 0`
  and keep the monitor's last ordinary workspace in the set.
- **Multiplexers.** If the ancestry shows `herdr server` (or the claude env has
  `HERDR_ENV=1`), the plain tree walk resolves to the workspace of the window
  that *first* started the server — wrong for every other window. The shipped
  helper handles herdr in `lib/herdr.sh` (sourced only when a `herdr`
  ancestor or `HERDR_SOCKET_PATH` exists; such a session is resolved on
  every write, all others once per claude process) via `ss -xp` socket
  peers and records every window
  attached to the server: herdr 0.8.2 gives each window a view of its own but
  does not say which one shows the pane (`tests/herdr.sh` checks this with a
  real session). `HERDR_SOCKET_PATH` is asked only when the walk meets
  neither a herdr server nor a window: every process started from a herdr
  pane inherits it, and a session in a terminal started there belongs to
  that terminal (`tests/helper.sh` case 12b). tmux/zellij are **not**
  handled (server is reparented to init); if the user runs those, write a
  module like `lib/herdr.sh` with the same peer-inode approach against the
  tmux/zellij server pid and tell the user it is new, untested code.
- **pid ↔ workspace is not 1:1** (Nautilus owns windows on several
  workspaces). Keep the "bail on ambiguity" branch; several windows of one
  pid on the **same** workspace are all recorded.
- **`Notification` matcher matches `notification_type` exactly** (pipe list,
  not a regex). `auth_success`, `push_notification`, `quota_auto_resume_*` must
  never light the bar. `PermissionRequest` carries **no** `notification_type`;
  the helper treats an empty value as wanted.
- **`Stop` fires on auto-compact** with `stop_hook_active: true` → ignore.
  `PostCompact` carries `trigger: auto|manual`; only `auto` means "still
  running".
- **Headless `claude -p` never opens a permission dialog** and never runs
  `PermissionRequest` for the main thread; a prompt can only be exercised in
  an interactive session (`tests/pty-driver.py`).
- **Starting the helper from QML:** `Quickshell.execDetached([argv...])`,
  fire-and-forget, no shell, nothing to quote. The plugin no longer uses
  `bar.run` (which needs `Util.shellQuote` from `qs.Commons`): the dots need
  nothing from the bar object but its colours.
- **Do not drive `activeColor` per frame** — `WidgetButton`'s label has a
  160 ms colour Behavior. Pulse the dot's opacity/scale instead (already done).
- **The bar loads widget code only on `omarchy restart shell`.** Saving under
  `~/.config/omarchy/plugins/` logs a reload but keeps the old code. QML
  warnings only in `/run/user/$UID/quickshell/by-pid/<pid>/log.log`;
  `console.log` from the widget reaches nothing — verify from the outside
  (state file, screenshots, `tests/bar-dots.sh`).
- **Test entries need a live `pid` or `pid: null`**; a dead pid is reaped on
  the next write.
- **The Quickshell FileView watches the state directory** — create no lock
  file in it. The lock is a `flock` on the directory itself (`exec 9<"$STATE_DIR"`),
  which creates nothing and does not wake the watch; never write the state
  without it. Write to a temporary file
  and `mv` it into place, and skip the `mv` when the JSON is unchanged, so
  the widget is not woken. The temporary file is created under `umask 077`:
  the state file stays mode 600, as `install.sh` writes it and §3 checks
  (a plain redirection under the usual umask 022 made it 644 in an earlier version;
  `tests/helper.sh` case 17).
- **Sound: one per state change, played detached.** After the locked write,
  `write_state` compares the session's state before and after it
  (`MUTATE_BEFORE`/`MUTATE_AFTER`, set only when the file was replaced) and
  plays herdr's `done.mp3` on a change into done or error and
  `request.mp3` on a change into input. The player starts with
  `setsid -f … </dev/null >/dev/null 2>&1 9>&-`: holding fd 9 it would keep
  the flock for the whole sound and every other session's write would time
  out, holding stdout it would keep the hook from returning
  (`tests/helper.sh` case 14b). A session in herdr (`IN_HERDR`) gets no sound
  from the helper: herdr plays the same two sounds itself.
  `AGENT_ALERT_SOUND=off` mutes the helper; `tests/lib.sh` exports it, so no
  test rings on the user's machine.
- **Never test the players with `paplay --volume=0`.** WirePlumber keeps one
  volume per program (`Output/Audio:application.name:paplay` in
  `~/.local/state/wireplumber/stream-properties`) and gives it to every later
  `paplay` stream: from then on the helper's sounds and herdr's play at 0 %,
  and `paplay` still exits 0. v1.2.0's build did this; the owner's check by
  ear found it. A silent test puts a stub `paplay` first on `PATH`
  (`tests/helper.sh`); `pactl list sink-inputs` while a sound plays shows the
  volume it plays at. Repair: README, Troubleshooting, the row after "No sound".
- **The helper runs on every `PreToolUse`/`PostToolUse`.** Its fast path
  answers an unchanged record from one unlocked `jq` read; every guard is
  re-evaluated inside the `flock -w 5` write. Keep hooks synchronous — an
  `async` hook would race `Stop`.
- **Every process start counts.** A hook's time goes almost entirely into
  starting processes. With one `jq` per payload field and `cat` + two `awk`
  per ancestor in the process-tree walk, a PermissionRequest started 46
  programs and took 243 ms (median, load ~4), so `tests/hooks.sh` failed
  its 300 ms assertion under load. Now one `jq` reads every field (`P_*`),
  the walk uses `read`/`mapfile`, and the `ws`/`win` arrays are built in
  bash: 11 programs up to the write, 86 ms (a change that rings starts `jq`
  and `setsid` after it). Do not add a process per field or per ancestor;
  `tests/helper.sh` case 16 counts the starts of the programs on its list
  (all that this path calls today; a new one must join the list) with
  logging wrappers in front of `PATH` and fails above 8 (its client-map seam
  leaves out `hyprctl` and its `jq`); time with `$EPOCHREALTIME` around a
  crafted PermissionRequest. `NOW` is bash's `$EPOCHSECONDS`, not
  `$(date +%s)`, a process on every call (0.85 ms); `tests/replay.sh` hands
  each event's second in through the `AGENT_ALERT_NOW` seam, which takes a
  plain number only.
- **No pattern removal across the payload.** `${var#*x}` and `${var%%x*}`
  try the pattern at every position, so their time grows with the square of
  the text before `x`: with `x` 200 KB in, 65 s and 2.9 s (bash 5.3, load
  ~9; `[[ $var == *x* ]]` took 8 ms). An earlier version split the payload's fields
  with `${fields#*$US}`: a 100 KB Write took 17 s, past the hooks' 10 s, and
  its yellow was never written. `mapfile -d` splits in one pass (a 724 KB
  Write in 830 ms at load ~10, `tests/helper.sh` case 17). `timeout`'s
  SIGTERM does not cut such an operation short either: bash holds it back
  until the operation ends.
- **A copy of the stock widget breaks silently.** Up to v1.2.0 the plugin
  was a full copy of Omarchy 4.0.1's `Workspaces.qml` with the dots woven in.
  Omarchy 4.5 gave every monitor its own block of ten workspaces; the copy
  still showed pills 1–5, marked nothing and lit no dot, with no error in the
  shell log, and the installer's sha check never ran because `omarchy update`
  does not run our installer. Hence the patch, the sync after
  every update, and the fallback to the stock widget. Do not go back to a
  copy, and do not overlay dots on the stock widget's children by index.
- The plugin id is fixed, `dabu333.workspace-dots`, in `manifest.json` and in
  `bin/omarchy-workspace-dots-sync` (`tests/sync.sh` checks they match).
  `moduleName: "omarchy.workspaces"` inside the QML stays as-is (`clonedFrom`
  routes IPC). Before the manifest, the installer ran `omarchy plugin clone`,
  which derives the id from `$USER` → `<user>.workspaces`; `install.sh`
  migrates such a clone only when it holds `.dots-sync`.
- **"Restore the workspaces" means ai_dots, not the stock widget.** A user
  who drags the workspaces off the bar removes `dabu333.workspace-dots`.
  Enabling `omarchy.workspaces` brings the numbers back without dots, and it
  looks fixed. Run `omarchy plugin enable dabu333.workspace-dots` instead;
  `omarchy plugin list | grep -iE 'dots|workspaces'` shows which one is on.

## 5. Rollback

`~/.config/omarchy/plugins/dabu333.workspace-dots/uninstall.sh` (hooks first,
then helper, sync and sounds, plugin disabled and `build/` removed, its two
Omarchy hooks; state file, temp files and drop log under the helper's lock,
left alone with the `rm -f` command printed when the lock is busy for 10 s), then
`omarchy plugin remove dabu333.workspace-dots` for the folder. By hand:
`omarchy plugin disable dabu333.workspace-dots` (the stock widget comes back
in its place), delete the `hooks` entries containing `omarchy-agent-alert`
from `~/.claude/settings.json`. To fall back to v1.0, see `CHANGELOG.md`
(v1.0 does not read v1.1 records).
