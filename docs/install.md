# Install in detail

The two install commands are in the [README](../README.md#install). This page says what they do, how to try a
branch, and how to do each step by hand.

## What the installer does

Every step of `install.sh`, in order. It is idempotent: run it again at any
time.

| Step | What | Where | `sudo` |
|---|---|---|---|
| 0 | Checks for `omarchy`, `hyprctl` and a running shell; installs missing `jq`, `util-linux` (`flock`), `iproute2` (`ss`) with `omarchy pkg add`; warns if Claude Code is older than 2.1.241; stops if the plugin folder from `omarchy plugin add` is missing, or if `install.sh` is run from another folder than that one | — | only `omarchy pkg add`, only for a missing package |
| 1 | Leftovers of older installs: removes the helper copy from `~/.local/bin`; looks for the root-owned copies that installs up to v1.4.0 left, and when there are any, ends with the `sudo rm -rf …` command that removes them | `~/.local/bin/omarchy-agent-alert`; `/usr/local/bin/omarchy-agent-alert`, `/usr/local/bin/omarchy-workspace-dots-sync`, `/usr/local/share/omarchy-workspace-dots` | no (the printed command is yours to run) |
| 2 | Swaps an old `<user>.workspaces` plugin of ours for this one, or enables this one; installs the two Omarchy hooks that rebuild the widget | `~/.config/omarchy/shell.json` (via `omarchy plugin`), `~/.config/omarchy/hooks/{post-update,post-boot}.d/omarchy-workspace-dots.hook` | no |
| 3 | Asks, then merges ten hooks into Claude Code's settings, backup beside the real file | `~/.claude/settings.json` | no |
| 3b | Only when `codex` is installed: asks, then appends nine hooks to Codex's hooks file, backup beside the real file when there was one | `~/.codex/hooks.json` (`$CODEX_HOME/hooks.json` when that is set) | no |
| 4 | Creates the state file when it is missing; an existing one, and the files helpers stage next to it, are never deleted or overwritten, so the dots of live sessions survive an update | `~/.local/state/omarchy/agent-alerts.json` | no |
| 5 | Builds the widget, restarts the shell, checks its log | `~/.config/omarchy/plugins/dabu333.workspace-dots/build/` | no |

**The question in step 3.** `~/.claude/settings.json` is yours, so the
installer asks before it changes it. It says how many hooks it adds, for
which events, that each runs `bin/omarchy-agent-alert` of the plugin folder, that your
other settings and hooks stay, and where the backup goes; then
`Add the hooks? [y/N]`. Enter means no.

- **y**: the hooks are merged in, after a backup.
- **n**: `settings.json` is left exactly as it is (none is created if you
  have none) and the rest is installed. Without the hooks there are no dots
  and no sounds; the installer ends by printing the block to put under
  `"hooks"` yourself. Or run `install.sh` again and answer y.
- When the file already holds the hooks, nothing is asked.
- `install.sh --yes` adds the hooks without asking. Without a terminal to ask
  on (a script, a pipe) the installer stops before it changes anything,
  unless `--yes` is given.

**The question in step 3b** is the same question for Codex's
`hooks.json`, asked only when `codex` is on your `PATH` and the file does not
hold the hooks yet; `--yes` answers it too. **n** leaves the file as it is
(none is created) and Codex sessions show no dot. A `hooks.json` the
installer cannot read as a hooks file is left byte for byte, with a warning.
After a **y** one more step is yours: Codex asks you to review the new hooks
before it runs them (see [3b](#3b-codex-hooks--codexhooksjson)).

**`sudo`** is used by `omarchy pkg add` in step 0, and only when a package
is missing. `install.sh` calls it nowhere else, and `uninstall.sh` not at
all.

**Outside the plugin folder** the installer writes exactly these: the ten
hooks in `~/.claude/settings.json` (step 3), the nine hooks in
`~/.codex/hooks.json` when Codex is installed (step 3b), the two Omarchy hook files and
the plugin's entry in `~/.config/omarchy/shell.json` (step 2), and the state
file (step 4).

**Dependencies:**

- Omarchy 4.x with its Quickshell bar (checked on 4.6.0);
- Claude Code 2.1.241 or newer (older: installs, but never shows yellow or red);
- Codex: optional (checked with 0.175.0); without it step 3b is skipped;
- `jq`, `flock` (util-linux), `ss` (iproute2): installed by step 0 if missing;
- `patch`, `sha256sum` (coreutils): part of every Omarchy install;
- herdr: optional (see [Sound](../README.md#sound) and
  [How the workspace is found](design.md)).

## From a checkout (contributor path)

`install.sh` runs only from the plugin folder that `omarchy plugin add` made:
the hooks call the helper in that folder, so the installer of a checkout
elsewhere refuses. To try a branch end to end, add the checkout itself as the
plugin (the branch must be checked out):

```bash
git clone https://github.com/Dabu333/omarchy-workspace-dots.git
omarchy plugin add file://$PWD/omarchy-workspace-dots
~/.config/omarchy/plugins/dabu333.workspace-dots/install.sh
```

`install.sh` backs up `settings.json` as `<file>.bak.<epoch>` when it changes
it. It ends with `Installed ai_dots v<version>.` and the paths it
wrote. What it does, step by step — and what you would do by hand:

## 1. The helper — `bin/omarchy-agent-alert`

A bash script Claude Code's hooks call, straight from the plugin folder. It
is not copied anywhere, so `omarchy plugin update` updates it and `omarchy
plugin remove` removes it. It belongs to your user, like the rest of the
folder; up to v1.4.0 it was a root-owned copy in `/usr/local/bin`, which took
`sudo` and stayed behind, stale, after every plugin update. It receives the hook payload
on stdin, works out **which terminal window and Hyprland workspace the
calling session lives in**, and keeps one record per session in
`~/.local/state/omarchy/agent-alerts.json`:

```json
{ "sessions": { "claude:<session_id>": { "agent": "claude", "state": "input", "at": 1787593564, "pid": 181345, "ws": [5], "win": ["5621ad8e6510"],
  "open": [ { "by": "", "tool": "3f2a9c1d8e7b6a50", "at": 1787593560 }, { "by": "a9ccd4a44862b5830", "tool": "81be0c7d5a2e4f19", "at": 1787593564 } ],
  "bg": ["a9ccd4a44862b5830"] } } }
```

The key is `<agent>:<session id>`; a record written up to v1.6.2 has the
bare session id as its key and no `agent`, and is read as Claude Code's.
`win` is the terminal window address as Quickshell reports it (lower-case
hex, no `0x`); `ws` is the workspace at the time of writing and is used only
when `win` is empty. `open` lists the prompts waiting for you, one entry per
dialog: `by` is who asked (`""` = Claude's main thread, otherwise the
`agent_id` of the background subagent), `tool` a fingerprint of the tool
call (`sha1(tool_name, tool_input)`, 16 hex chars; for `AskUserQuestion`,
`tool_input` minus `answers` and `annotations`; empty for a dialog that
names no tool), `at` when it opened. The record is `input` while `open` is
non-empty. `bg` holds the ids of the background subagents and shells that
the last `Stop` reported still running, empty otherwise; only `Stop`
changes it.

Subcommands: `running`, `input`, `done`, `error`, `clear` (Claude Code's
hooks call them bare; `--agent <agent>` before one names another agent), and
`clear --sid K --at T` (the bar's acknowledgement: deletes the record with
key K only if it is still the done/error record written at second T). Every path exits 0 —
a failing hook must never disturb a session. It runs on every tool call, so
it is kept cheap: an event that would not change the record (the usual
`PreToolUse`/`PostToolUse` pair of a running turn) is answered from one
unlocked read of the file, without asking the compositor or writing (the
timestamp is refreshed every 20 minutes at most). A real change costs a
locked read-modify-write; only the first one of a claude process (and every
one under `herdr`) also asks `hyprctl -j clients`, and under `herdr` one
`ss -xp`.

A change into `done`, `error` or `input` also plays a sound (see
[Sound](../README.md#sound)),
from `assets/sounds/`. Everything that knows herdr is in `lib/herdr.sh`; the
helper reads it only for a session that may run in herdr (a `herdr`
ancestor, or `$HERDR_SOCKET_PATH` set). Everything that knows Claude Code's
hook payload is in `lib/agents/claude.sh`, which the helper reads on every
call ([design.md](design.md), "Agents and adapters"). The helper finds all
three relative to its own path, so there is nothing to install by hand.

## 2. The bar widget — the stock widget plus a small patch, rebuilt after every update

Upstream owns the workspace widget: which pills a bar shows, the layout glyph,
the wheel, monitor blocks, guest workspaces. This plugin owns one question
only: *which Claude Code state belongs to workspace id n?* The code keeps that
line visible:

| File | What it is |
|---|---|
| `plugin/AgentAlerts.js` | the dot logic as pure functions (records → state per workspace id, severity, acknowledgement, visible workspaces), no Quickshell; tested under `node` |
| `plugin/AgentAlertState.qml` | an invisible item: watches the state file and the theme's `colors.toml`, maps window addresses to workspaces live, runs the two shared pulses, acknowledges green/red records when their workspace leaves the screen. Asked through `stateFor(id)`, `colorFor(state)`, `pulseFor(state)`, `tooltipFor(state)` |
| `plugin/AgentDot.qml` | the dot, and the pill's label colour and tooltip (set on its parent pill through `Binding`s; off for no state, so the pill stays stock) |
| `plugin/workspaces-dots.patch` | the only change to the stock widget: two one-line insertions, each between two lines upstream has no reason to touch (after `id: root`: the `AgentAlertState`; at the top of the pill delegate: one `AgentDot` handed `agents.stateFor(modelData)`) |

The plugin's committed `Workspaces.qml` draws nothing itself: it loads
`build/Workspaces.qml`, and Omarchy's stock widget while `build/` is empty,
so the bar always has workspaces. `build/` is git-ignored, so `omarchy plugin
update` stays a clean fast-forward.

`bin/omarchy-workspace-dots-sync` builds `build/` from those: it
applies the patch to the **installed**
`/usr/share/omarchy/shell/plugins/bar/widgets/Workspaces.qml` (`patch
--fuzz=0`: an anchor line that changed is a refusal, not a guess), copies
the three files beside it, restarts the shell and reads the shell's log. So
every upstream change to the widget comes along by itself, and a new port is
needed only when one of the two anchor lines changes.

The bar is never left broken. When the patch does not apply, or the patched
widget logs a QML error after the restart, the sync installs the stock widget
unchanged (the right workspaces, no dots) and sends a notification. It runs
on its own:

- `~/.config/omarchy/hooks/post-update.d/omarchy-workspace-dots.hook` — at the
  end of every `omarchy update`;
- `~/.config/omarchy/hooks/post-boot.d/omarchy-workspace-dots.hook` — at every
  login, which catches an update made with plain `pacman -Syu`. When nothing
  changed this costs one checksum (stamp `build/.dots-sync` in the plugin folder).

By hand:

```bash
omarchy plugin add https://github.com/Dabu333/omarchy-workspace-dots   # -> ~/.config/omarchy/plugins/dabu333.workspace-dots
omarchy plugin enable dabu333.workspace-dots   # takes the stock widget's place in the bar
cd ~/.config/omarchy/plugins/dabu333.workspace-dots
for e in post-update post-boot; do install -D -m 755 hooks/omarchy-workspace-dots.hook ~/.config/omarchy/hooks/$e.d/omarchy-workspace-dots.hook; done
bin/omarchy-workspace-dots-sync --force     # build into build/, restart the shell, check the log
```

`bin/omarchy-workspace-dots-sync --check` only says whether the patch fits the
installed stock widget, and when not, shows the hunk that no longer fits.

## 3. Claude Code hooks — `~/.claude/settings.json`

Ten events, all calling the helper (see `hooks/claude-hooks.json`; every
command is wrapped as `[ -x …helper ] && …helper <state> || true` with a 10 s
timeout; `…helper` is `~/.config/omarchy/plugins/dabu333.workspace-dots/bin/omarchy-agent-alert`). For one tool call Claude Code runs them in this order:
`PreToolUse` → permission rules → `PermissionRequest` → dialog (plus a
`Notification` 6 s later if you have not answered) → on approval: the tool
runs → `PostToolUse` or `PostToolUseFailure`. On a deny nothing else fires.

| Event | Call | Why |
|---|---|---|
| `UserPromptSubmit` | `running` | you sent a prompt: every open prompt closes (after a plain deny or Esc this is what turns yellow back to white). A prompt Claude Code submits by itself — a background task reporting back (`<task-notification>…`), a message from another session — is not you: it closes only the prompts of the tasks it names, which have stopped |
| `PreToolUse` (all tools) | `running` | a tool is about to run. It fires **before** the permission dialog, so it is **not** an approval signal. `AskUserQuestion` / `ExitPlanMode` → `input` instead (Claude is asking you). While a prompt is open, a `PreToolUse` from the thread or agent that asked, within 2 s of its prompt, is a sibling of the same batch and leaves it open; a later one means that dialog was resolved (a deny fires no hook) → the prompt closes. Tools of anyone else leave it open |
| `PostToolUse` | `running` | the tool finished. When the thread or agent that called it has a prompt open with this tool's fingerprint, or one without, this is the **approval signal**: that prompt closes (white once none is open) |
| `PostToolUseFailure` | `running` | same, for an approved tool that then failed |
| `PermissionRequest` | `input` | the permission dialog is about to open: the immediate yellow. Adds the prompt to `open`, with the tool fingerprint and who asked (no stdout → normal prompting continues) |
| `Notification` (matcher `permission_prompt\|agent_needs_input\|elicitation_dialog\|elicitation_url_dialog\|idle_prompt`) | `input` | the 6 s-late backup for prompts (it opens one only when none is open) and the only signal for elicitation dialogs; `idle_prompt` (60 s of silence) closes Claude's own prompt and turns a white/yellow record **green**, because Esc and a plain deny end a turn without `Stop` (an agent's prompt stays open); it is ignored while background tasks run (`bg` non-empty), since Claude Code sends it 60 s after `Stop` even then. Every notification is ignored when the record changed less than 2 s ago (late news about a prompt that was just answered) |
| `Stop` | `done` | turn finished (ignored with `stop_hook_active`, the auto-compact boundary). Its `background_tasks` lists the subagents and background shells still running; while any runs the helper writes `running` instead and keeps their ids in `bg`. Each that ends on its own, and an agent you stop from `/tasks`, hands a turn back to Claude, and that turn's `Stop` brings the new list. Claude's own prompts end with its turn; a background agent's prompt stays open while the list names that agent |
| `StopFailure` | `error` | turn failed |
| `PostCompact` | `running` | after an **auto**-compact the agent carries on; the helper reads `trigger` and turns a **manual** `/compact` into `clear` |
| `SessionEnd` | `clear` | session gone — `/exit`, and closing the terminal (SIGHUP) |

Every prompt has an owner: Claude's main thread, or the background subagent
whose `agent_id` its `PermissionRequest` carries. Only the owner's own events
close it — or its hand-back, a `Stop` that no longer lists it running, a
prompt you type; events of anyone else never do. Claude Code shows a
main-thread dialog before an agent's that is already open, so prompts are not
answered in the order they opened, and the dot stays yellow until the last
one is answered.

Claude Code's own agents are nobody's work. Right after a turn's `Stop` it
forks the conversation to suggest your next prompt (the grey text in the
input box). That fork's payloads carry an `agent_id` but no `agent_type` (a
subagent's carry both), and every tool it tries is denied, so only its
`PreToolUse` fires. Tool events of such an agent act only on a white or
yellow record, never on a green, red or acknowledged one.

The installer takes every hook of ours out and appends the current set, so
re-running it after an upgrade never leaves a stale wiring behind. A hook is
ours when its command equals one this plugin writes (`hooks/claude-hooks.json`)
or an older release wrote (`hooks/retired-commands.json`); a hook of yours
that mentions or wraps the helper is yours and stays, as do all others. It writes
through a symlinked `settings.json` onto the real file (mode 600). The state
file it only creates when missing; it never resets it. By hand:
`jq --slurpfile h hooks/claude-hooks.json '.hooks = $h[0]' ~/.claude/settings.json`
(only if you have no other hooks).

## 3b. Codex hooks — `~/.codex/hooks.json`

Only when Codex is installed. Nine events, all calling the helper as
`…helper --agent codex <state>` (see `hooks/codex-hooks.json`; the same
`[ -x …helper ] && … || true` wrapper, a 10 s timeout, 3 s for `Interrupt`
and `SessionEnd`, to which Codex gives no more). The rules behind the table:
[design.md](design.md), "Codex".

| Event | Call | Why |
|---|---|---|
| `UserPromptSubmit` | `running` | you sent a prompt: every open prompt closes, and only the main thread counts as working |
| `PreToolUse` | `running` | a tool is about to run, so its thread works. Closes that thread's question and its approval prompts that are 2 s old or older (a decline that lets the turn go on fires no hook). The main thread's `request_user_input` → `input` instead (Codex is asking you) |
| `PostToolUse` | `running` | the tool finished: closes that thread's question and its approval prompt for this call |
| `SubagentStart` | `running` | a subagent works |
| `PermissionRequest` | `input` | the approval dialog is about to open: the immediate yellow |
| `Stop` | `done` | the main thread's turn is over: green once no subagent works, white until then |
| `SubagentStop` | `done` | that subagent has stopped: green when it was the last one at work |
| `Interrupt` | `done` | Esc: as `Stop`. It stops no subagent |
| `SessionEnd` | `clear` | session gone |

**Codex's review.** Codex runs a hook only after you have confirmed it. At
its next start Codex asks you to review the new hooks (later: `/hooks`
inside Codex); ours are the nine entries titled
`ai_dots: update the workspace dot`. Until you confirm them, Codex sessions
show no dot. The installer cannot do this for you and does not try: it
writes no trust record and uses no flag that skips the review. The nine
entries stay byte for byte the same from release to release
(`tests/codex.sh` checks their hashes), so an update asks for no new review.

The installer appends one group of ours to the end of each event's list,
only where that exact group is not there yet, and takes out entries of ours
elsewhere (ours: a command equal to one in `hooks/codex-hooks.json`); your
own hooks, a wrapper of the helper included, keep their places and their text. The file gets mode
600, and a backup `<file>.bak.<epoch>` when an existing file changes.
For this file and for `settings.json` alike, the backup comes first: when it
cannot be written, `install.sh` and `uninstall.sh` end with an error and
leave the file exactly as it is.
`uninstall.sh` removes exactly our entries, removes the file after a backup
when nothing else is left in it, and leaves what Codex noted about its review in
`config.toml` alone. By hand:
`jq '{hooks: .}' hooks/codex-hooks.json > ~/.codex/hooks.json`
(only if you have no `hooks.json`).

## 4. Verify

From a Claude session on workspace N:

1. Send a prompt → white slow dot top-left of pill N at once, even while you
   are on N.
2. Ask it to run something that needs approval → yellow fast dot. Switch away
   and back → still yellow. Approve → white once the tool finishes. Deny with
   a message → white on Claude's next tool call. Plain deny → still yellow;
   type the next prompt → white.
3. Turn ends → green. Stay on N → stays green. Switch to another workspace →
   gone.
4. Move the terminal to another workspace → the dot moves with it.
5. Have Claude start two background agents, one of which runs a command that
   needs approval → yellow while that agent's dialog waits, also while the
   other agent reports back; approve → white until the last agent has
   reported back, then green.
6. Watch the state with `cat ~/.local/state/omarchy/agent-alerts.json`.

Sessions that were already running when you installed pick up the hooks via
Claude Code's settings watcher; if a session shows nothing, run `/hooks` in it
or restart it.

The scripts under `tests/` do most of this unattended (see
[tests.md](tests.md)).
