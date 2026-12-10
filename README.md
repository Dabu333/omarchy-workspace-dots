# Omarchy Workspace Dots

![Drawing of a bar with five pills and a legend: 1 white dot, working; 2 yellow dot, needs you; 3 green dot, finished; 4 red dot, failed; 5 no dot, no session. White and yellow pulse; green and red stay until you have seen the workspace.](assets/readme/states.png)

Workspace pills in the Omarchy bar carry a status light for the Claude Code
sessions on that workspace — top-left of the pill, visible on the focused
workspace too.

| Dot | Meaning | Colour | Pulse | Goes away when |
|---|---|---|---|---|
| **white** | Claude is **working** — on its turn, or on background subagents and shells that turn started | bar `foreground` (theme text colour) | slow (700 ms) | the next state change (done / input / error / session end). A turn that ends while its background work still runs stays white until the last of it has reported back |
| **yellow** | Claude **needs you** — permission prompt, question, plan approval, elicitation | theme `colors.toml` `yellow` (fallback `#e0af68`) | fast (350 ms) | Claude actually gets your answer. **Approve** → white as soon as the approved tool finishes (at once for quick tools; a long command stays yellow until it ends). **Deny and tell Claude what to do** → white on its next tool call, green if it only replies. **Plain deny or Esc** → yellow until you type the next prompt (→ white) or Claude has sat idle for 60 s (→ green). **A background agent's prompt** works the same for that agent; deny or Esc → white on its next tool call, or when it reports back. **Several prompts open at once** (Claude's and its agents') → yellow until the last one is answered. **Never** by just visiting the workspace |
| **green** | Claude **finished** its turn, and nothing it started in the background still runs | theme `colors.toml` `green` (fallback `#9ece6a`) | none | its workspace has been on screen and then **leaves** it |
| **red** | the turn **failed** (API error, rate limit, network, crash) | `bar.urgent` | none | same as green |

Tool failures are not errors here — Claude handles those itself and stays
white. For yellow, green and red the workspace number takes the same colour;
a merely running session leaves the number alone. Green, red and yellow also
play a sound (see Sound).

![Animation of one pill: white dot with slow pulse (working), yellow dot with fast pulse (needs you), white again (you answered), green dot and green number (finished), then no dot once you have seen the workspace and left it.](assets/readme/lifecycle.gif)

v1.5.1 built and verified on **Omarchy 4.6.0-1 / Hyprland 0.57.2 / Quickshell
0.3.2 / Claude Code 2.1.337**, terminal `foot`. v1.5.0 was verified on the
same stack and installed by this README alone on a fresh Omarchy 4.6.1 in a
virtual machine; v1.5.1 changes only how the pulse is drawn. v1.4.0 was built and
verified on Omarchy 4.5.0-3 / Hyprland 0.56.2 / Quickshell 0.3.2 / Claude
Code 2.1.336, terminal `foot`, with two monitors (each bar
shows its own block of workspaces, the second monitor's 11–20 as pills
1–10) and with the `herdr` multiplexer (herdr 0.9.5). v1.3.0 was built and
verified on the same stack with Claude Code 2.1.319. v1.2.0 was built and verified on Omarchy 4.0.4 / Hyprland 0.56.2 /
Quickshell 0.3.1 / Claude Code 2.1.288, with and without the `herdr`
multiplexer (herdr 0.8.2); it does not work on Omarchy 4.5. v1.1.1 was built and verified on the same stack
with Claude Code 2.1.284; v1.1 on Omarchy 4.0.2 / Claude Code 2.1.258, v1.0
on Omarchy 4.0.0.alpha / Claude Code 2.1.241.

---

## Several sessions

Each Claude Code session has its own record, keyed by session id, and each
record holds the **window address(es)** of the terminal the session runs in.
The bar maps those addresses to workspaces live:

- **Most pressing state wins.** When several sessions share a workspace the
  pill shows the highest of yellow > red > green > white, and reveals the next
  one as prompts are answered or finished sessions are acknowledged.
- **Finished sessions are acknowledged one by one.** When a workspace leaves
  the screen, exactly the green/red records shown there at that moment are
  hidden and deleted. A session still running or waiting on that workspace
  keeps its dot, and a session that finishes there later shows green again.
  "On screen" is the set of active workspaces over all monitors, so focusing
  another monitor acknowledges nothing; a special workspace (scratchpad)
  covers a monitor without replacing its workspace, so toggling it neither
  acknowledges nor swallows anything.
- **Background work counts as working.** A session whose turn ended while
  background subagents or shells it started still run stays white, so
  leaving its workspace acknowledges nothing. It turns green once the last
  of them has reported back and Claude's reply to that has ended.
- **The dot follows a moved window.** Move the terminal to another workspace
  (keyboard, mouse, dispatcher) and the dot moves with it, with no hook event
  in between.
- **A closed window shows no dot.** Closing the terminal ends the session
  (Claude Code runs `SessionEnd` on SIGHUP); a session killed outright leaves
  a record that matches no window, so it shows nowhere and is pruned on the
  next write by any session.

## Sound

When a session's dot turns green, red or yellow, the helper plays one of
herdr's two notification sounds:

| The dot turns | Sound |
|---|---|
| **green** (finished) or **red** (failed) | `done.mp3` |
| **yellow** (needs you) | `request.mp3` |

- **One sound per change.** Only a change of the session's state into
  finished, failed or waiting rings. A second prompt while the dot is already
  yellow, a repeated finish, a dot turning white and a session ending are
  silent. A background agent's prompt turns the dot yellow, so it rings
  `request.mp3`; the 60 s `idle_prompt` correction after Esc turns it green
  and rings `done.mp3`.
- **Also on screen.** It rings even when you are looking at the session's
  workspace.
- **Not in herdr.** For a session in a herdr pane the helper plays nothing:
  herdr plays the same two sounds itself (by default). `request.mp3` rings
  whenever a pane starts waiting for you. `done.mp3` rings when a pane
  finishes, except for a pane in the herdr tab you are looking at while
  herdr's window has the focus: so for a pane in another herdr workspace or
  tab and, once another window has the focus, for every pane. With no herdr
  window open herdr rings for none; with several, the one you used last
  counts (herdr 0.8.2, `src/app/actions.rs`,
  `notification_sound_for_state_change_with_agent_labels` and
  `active_tab_suppresses_notifications`).
- **Detached.** The hook returns at once; the sound plays in its own
  process with the first player of a fallback list that plays it: `paplay`,
  `pw-play`, `ffplay`, `mpg123`, `mpv` (15 s limit each). The
  files live in the plugin folder, in `assets/sounds/`; without
  them, or without any of the players, there is no sound and nothing else
  changes.
- **To mute,** set `AGENT_ALERT_SOUND=off` for Claude Code's hooks, in
  `~/.claude/settings.json`: `"env": { "AGENT_ALERT_SOUND": "off" }`.
  Sessions started after the change are muted.

The sounds are herdr's (<https://github.com/herdrdev/herdr>, tag `v0.8.2`,
`assets/sounds/`), unchanged, under the Apache License 2.0; see
`assets/sounds/LICENSE`.

---

## Install (A → Z)

### On a new machine — two commands

Workspace Dots is an Omarchy shell plugin. `omarchy plugin add` clones the
public repo over HTTPS into `~/.config/omarchy/plugins/dabu333.workspace-dots`
(no GitHub account, no `gh`, no SSH key); `install.sh` from that folder then
builds the widget and wires up the hooks. Everything runs from that one
folder: nothing is copied to another place. Run both in a terminal **inside
your Omarchy session**: the bar has to be running, because `omarchy plugin`
talks to it.

```bash
omarchy plugin add https://github.com/Dabu333/omarchy-workspace-dots
~/.config/omarchy/plugins/dabu333.workspace-dots/install.sh
```

`omarchy plugin add` asks whether to enable the plugin; either answer works,
`install.sh` enables it if it is not. Enabled, it takes the place of
Omarchy's own workspace widget in the bar. `install.sh` puts **one
question**, before it changes Claude Code's settings, and asks for **no
`sudo` password** unless one of three small packages is missing (see "What
the installer does" below).

**Update:**

```bash
omarchy plugin update dabu333.workspace-dots
~/.config/omarchy/plugins/dabu333.workspace-dots/install.sh
```

`omarchy plugin update` fast-forwards the plugin folder, and with it the
helper the hooks call. `install.sh` then rebuilds the widget and brings the
hooks in `settings.json` up to date; it asks only when they changed. Without
`install.sh` the widget is rebuilt at your next login.

**Coming from an older install** (the one-line `git clone` into
`~/.local/share/omarchy-workspace-dots`, plugin `<user>.workspaces`): run the
two commands above. `install.sh` finds the old `<user>.workspaces` plugin by
its `.dots-sync` stamp, disables and removes it, and puts the new plugin at
the same place in the bar. The old clone in `~/.local/share` is no longer
used; delete it when you like.

Installs up to v1.4.0 also left root-owned copies of the helper, the builder
and the sounds in `/usr/local`. Nothing uses them any more; `install.sh` ends
by printing the one `sudo rm -rf …` command that removes them.

### What the installer does

Every step of `install.sh`, in order. It is idempotent: run it again at any
time.

| Step | What | Where | `sudo` |
|---|---|---|---|
| 0 | Checks for `omarchy`, `hyprctl` and a running shell; installs missing `jq`, `util-linux` (`flock`), `iproute2` (`ss`) with `omarchy pkg add`; warns if Claude Code is older than 2.1.241; stops if the plugin folder from `omarchy plugin add` is missing, or if `install.sh` is run from another folder than that one | — | only `omarchy pkg add`, only for a missing package |
| 1 | Leftovers of older installs: removes the helper copy from `~/.local/bin`; looks for the root-owned copies that installs up to v1.4.0 left, and when there are any, ends with the `sudo rm -rf …` command that removes them | `~/.local/bin/omarchy-agent-alert`; `/usr/local/bin/omarchy-agent-alert`, `/usr/local/bin/omarchy-workspace-dots-sync`, `/usr/local/share/omarchy-workspace-dots` | no (the printed command is yours to run) |
| 2 | Swaps an old `<user>.workspaces` plugin of ours for this one, or enables this one; installs the two Omarchy hooks that rebuild the widget | `~/.config/omarchy/shell.json` (via `omarchy plugin`), `~/.config/omarchy/hooks/{post-update,post-boot}.d/omarchy-workspace-dots.hook` | no |
| 3 | Asks, then merges ten hooks into Claude Code's settings, backup beside the real file | `~/.claude/settings.json` | no |
| 4 | Resets the state file | `~/.local/state/omarchy/agent-alerts.json` | no |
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

**`sudo`** is used by `omarchy pkg add` in step 0, and only when a package
is missing. `install.sh` calls it nowhere else, and `uninstall.sh` not at
all.

**Outside the plugin folder** the installer writes exactly these: the ten
hooks in `~/.claude/settings.json` (step 3), the two Omarchy hook files and
the plugin's entry in `~/.config/omarchy/shell.json` (step 2), and the state
file (step 4).

**Dependencies:**

- Omarchy 4.x with its Quickshell bar (checked on 4.6.0);
- Claude Code 2.1.241 or newer (older: installs, but never shows yellow or red);
- `jq`, `flock` (util-linux), `ss` (iproute2): installed by step 0 if missing;
- `patch`, `sha256sum` (coreutils): part of every Omarchy install;
- herdr: optional (see Sound and "How the workspace is found").

### From a checkout (contributor path)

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
it. It ends with `Installed Omarchy Workspace Dots v1.5.1.` and the paths it
wrote. What it does, step by step — and what you would do by hand:

### 1. The helper — `bin/omarchy-agent-alert`

A bash script Claude Code's hooks call, straight from the plugin folder. It
is not copied anywhere, so `omarchy plugin update` updates it and `omarchy
plugin remove` removes it. It belongs to your user, like the rest of the
folder; up to v1.4.0 it was a root-owned copy in `/usr/local/bin`, which took
`sudo` and stayed behind, stale, after every plugin update. It receives the hook payload
on stdin, works out **which terminal window and Hyprland workspace the
calling session lives in**, and keeps one record per session in
`~/.local/state/omarchy/agent-alerts.json`:

```json
{ "sessions": { "<session_id>": { "state": "input", "at": 1787593564, "pid": 181345, "ws": [5], "win": ["5621ad8e6510"],
  "open": [ { "by": "", "tool": "3f2a9c1d8e7b6a50", "at": 1787593560 }, { "by": "a9ccd4a44862b5830", "tool": "81be0c7d5a2e4f19", "at": 1787593564 } ],
  "bg": ["a9ccd4a44862b5830"] } } }
```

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

Subcommands: `running`, `input`, `done`, `error`, `clear`, and
`clear --sid S --at T` (the bar's acknowledgement: deletes session S only if
it is still the done/error record written at second T). Every path exits 0 —
a failing hook must never disturb a session. It runs on every tool call, so
it is kept cheap: an event that would not change the record (the usual
`PreToolUse`/`PostToolUse` pair of a running turn) is answered from one
unlocked read of the file, without asking the compositor or writing (the
timestamp is refreshed every 20 minutes at most). A real change costs a
locked read-modify-write; only the first one of a claude process (and every
one under `herdr`) also asks `hyprctl -j clients`, and under `herdr` one
`ss -xp`.

A change into `done`, `error` or `input` also plays a sound (see Sound),
from `assets/sounds/`. Everything that knows herdr is in `lib/herdr.sh`; the
helper reads it only for a session that may run in herdr (a `herdr`
ancestor, or `$HERDR_SOCKET_PATH` set). The helper finds both relative to
its own path, so there is nothing to install by hand.

### 2. The bar widget — the stock widget plus a small patch, rebuilt after every update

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

### 3. Claude Code hooks — `~/.claude/settings.json`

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

The installer strips every hook group that mentions `omarchy-agent-alert`
and appends the current set, so re-running it after an upgrade never leaves
a stale wiring behind; hooks that are not ours are untouched. It writes
through a symlinked `settings.json` onto the real file (mode 600) and resets
the state file to the v1.1 shape. By hand:
`jq --slurpfile h hooks/claude-hooks.json '.hooks = $h[0]' ~/.claude/settings.json`
(only if you have no other hooks).

### 4. Verify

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

The scripts under `tests/` do most of this unattended (see Tests below).

---

## How the workspace is found (the part that bit us)

The helper walks **up the process tree** from the hook shell
(`bash → claude → bash → foot`) and matches each ancestor pid against
`hyprctl -j clients` until one owns a window; it records that window's
address, and the bar looks the workspace up live from then on. It does so
once per claude process: later writes of the same process, the next session
id after `/clear` included, reuse the recorded window (a record written
before the process started belongs to a dead process whose pid came back,
and is not reused). Under `herdr` it walks every time. Two traps:

1. **One pid can own windows on several workspaces** (Nautilus does; so can
   a single-process terminal such as `foot --server` or kitty
   `--single-instance`). The helper bails instead of guessing. Windows of
   one pid on the **same** workspace are fine: all their addresses are
   recorded and the pill lights while any of them shows that workspace.
2. **Terminal multiplexers.** With [`herdr`](https://herdr.dev) (`foot -e herdr`)
   every pane is a child of `herdr server`, whose parent is *whichever window
   first launched it* (`systemd --user` once that window has closed). The
   tree walk therefore always landed on that first workspace — every
   finished session showed up under workspace 2. The helper detects the
   server (an ancestor named `herdr` with `server` in its cmdline), finds
   the **attached clients** via `ss -xp` (peer inodes of the server's unix
   sockets), and walks each client up to *its* terminal window. Every window
   attached to the server is recorded and lights its pill: each herdr window
   has a view of its own, but herdr does not say which window shows which
   pane, and switching panes inside herdr fires no hook. `tests/herdr.sh`
   checks this with a real session. herdr also names its server's socket in
   its panes' environment (`$HERDR_SOCKET_PATH`); the helper looks the
   server up by it only when the walk meets neither the server nor a window.
   Every process started from a herdr pane inherits the variable, a terminal
   included, and a session in such a terminal lights that terminal's pill.

   tmux/zellij daemonise their server (parent = init), so the tree walk finds
   nothing and no dot appears; the same socket-peer trick would work for them
   but is not implemented.

## Design rules that keep it from being annoying

- **A prompt is matched by fingerprint, not by luck.** `PermissionRequest`
  carries no tool id, so an open prompt is stored as
  `sha1(tool_name, tool_input)`. Only a `PostToolUse` / `PostToolUseFailure`
  of the thread or agent that asked, with that fingerprint (or with none
  stored), closes it; a sibling tool of the same batch, or anyone else,
  finishing meanwhile does not. `AskUserQuestion` is hashed without
  `answers` and `annotations`: Claude Code adds your answers to its
  `tool_input` before the tool runs, so its `PostToolUse` would otherwise
  never match the question as asked, and yellow would stay on after you
  answered.
- **Every prompt has an owner, and prompts close in any order.** Each open
  dialog is its own entry in `open`, tagged with who asked. Claude Code shows
  a main-thread dialog before an agent's that is already open (3 of 3
  captures with Claude Code 2.1.284), so the first prompt answered is not
  always the first one asked; with a single "current prompt" the dot turned
  white while an agent's dialog was still on screen. Hand-back prompts (`<task-notification>…`, a message from
  another session) are not you and close nothing but the prompts of the
  tasks they name.
- **Two seconds tell batch noise from an answer.** Tools of one message start
  together, before the dialog opens, so a `PreToolUse` within 2 s of a prompt
  opening is a sibling; a later one from the same thread or agent means its
  dialog was resolved.
  Late notifications (`permission_prompt` after 6 s, `idle_prompt` after
  60 s) are dropped when the record is younger than 2 s, so a prompt you just
  answered cannot turn yellow again.
- **Yellow clears only on feedback.** Visiting the workspace does nothing to
  it; that is the whole point of a "needs you" light.
- **Green stays green after the turn.** The prompt-suggestion fork (see the
  hooks section) may try a tool 1.4–2.2 s after `Stop`: an `ls` of a directory
  the turn had written to, in 5 of 13 captures with Claude Code 2.1.284. Its
  `PreToolUse` turned the finished session white again until the next turn
  ended. Events with an `agent_id` but no `agent_type` now act only on a
  white or yellow record. The main thread's and real subagents' tool events
  still turn green back to white: a `Stop` hook can continue the turn, and
  an agent launched in a turn that Esc ended is listed by no `Stop`.
- **Green/red clear per session when the workspace leaves the screen**, not
  on focus-enter, so you get to see what finished. The widget hides exactly
  those records instantly (`acked[sid] = at`) and, 250 ms later, asks the
  helper to delete exactly them (`clear --sid S --at T`); a `running` /
  `input` record on the same workspace, or the same session finishing again,
  is never touched.
- **Error = `StopFailure` only.** Tool failures stay white; Claude deals with
  those.
- **No false alerts.** `Stop` also fires on the auto-compact boundary
  (`stop_hook_active: true`) — ignored. Only four `notification_type`s mean
  "needs input" and only `idle_prompt` means "turn over"; `auth_success`,
  `quota_auto_resume_*` etc. are filtered both by the hook matcher and inside
  the helper.
- **Dead sessions are pruned** on every write (`kill -0 pid`) plus a 12 h TTL,
  so a `kill -9`'d session cannot leave a permanent dot; and a record whose
  window is gone shows nowhere even before that.
- **Nothing is written that is already there.** The fast path skips the
  compositor and the file when the record would not change; a write that
  produces identical JSON leaves the file's inode and mtime alone.
- **Atomic writes** (a temporary file of mode 600, then `mv`) under `flock -w 5`; the lock lives in
  `$XDG_RUNTIME_DIR` so Quickshell's directory watch is not woken by it.
- **No silent drops.** A write the helper gives up on (lock busy for 5 s, file not
  replaceable) is one line in `~/.local/state/omarchy/agent-alert.log` (mode 600, cut to its
  newest 32 KB past 64 KB).
- **One record per claude process.** `/clear`, `/resume` and a continued session switch the
  session id inside the same process; the new id's first write drops the old id's record, so
  a lost `SessionEnd` cannot leave a dot behind. `/clear` with background agents running keeps
  the dot white until then: the agents carry over into the new session.
- **Theme-aware.** Yellow/green are re-read from `colors.toml` on file change
  and on the shell's own theme-switch signal; white comes from the bar
  foreground, red from `bar.urgent`.

## Known limits

- **Approval shows when the tool finishes**, not when you press Yes: no hook
  fires between the dialog closing and the tool ending. A long approved
  command stays yellow until it is done.
- **Plain deny and Esc** leave Claude idle without any hook. The dot stays
  yellow until you type (white) or 60 s pass (green).
- **Deny or Esc on a background agent's dialog** fires no hook either. Its
  prompt closes when that agent starts its next tool, or when it reports
  back if it stops instead.
- **No pill, no dot**: a session on a special workspace (the scratchpad) has
  no pill to light. Workspaces above 10 do have pills: each monitor's bar
  shows its own block of ten (11–20 as pills 1–10 on the second monitor).
- **tmux/zellij** are not resolved (see above).
- **Single-process terminals.** A terminal that runs all its windows in one
  process is ambiguous as soon as those windows are on **different**
  workspaces: its sessions get no dot and no sound. Ghostty does this as
  installed (its desktop file starts it with `--gtk-single-instance=true`);
  so do `foot --server` and kitty `--single-instance`. Plain `foot` starts
  one process per window and works.
- **Several herdr windows on one herdr server** all light up for a session
  in any of them, whichever herdr workspace or tab each one shows.
- **Headless `claude -p`** never opens a permission dialog, so it never
  shows yellow; white and green work.
- **Same-second finish twice.** The acknowledgement deletes "the done/error
  record of session S written at second T". A session that finishes and
  then fails within the same second, exactly while its workspace leaves the
  screen, loses the red dot with the green one.
- **`idle_prompt` is a 60 s guess.** After an Esc the dot turns green only
  when Claude Code reports idleness; the threshold is Claude Code's, not
  ours.
- **Background shells count as work.** A dev server started with
  `run_in_background`, or a `Monitor`, keeps the dot white while it runs, for
  at most 60 minutes after the last hook event (the ceiling below).
- **60-minute ceiling for white.** A record that stays `running` without any
  hook event for 60 minutes shows green: it catches every "white never ends"
  path. A busy session's record is refreshed at least every 20 minutes. The
  other side of the coin: a single tool call that runs longer than 60 minutes
  with no other hook event in between turns green while it still works.
- **A background shell stopped from `/tasks`** fires no hook. The dot stays
  white until your next turn ends or the session ends. A shell that ends on
  its own, and an agent stopped from `/tasks`, hand a turn back to Claude and
  release the white within seconds.
- **Background tasks need `background_tasks` in the `Stop` payload**
  (verified on Claude Code 2.1.284). Without it the dot turns green at the
  end of the turn while background agents still work, as before, and a
  background agent's open prompt closes with the turn.
- **`claude --agent` sessions are not captured.** Claude Code then puts the
  session's `agent_type` on main-thread events too. If the prompt
  suggestion's events carry it as well, they count as a subagent's, and the
  dot can turn white again about 2 s after green until the next turn ends.

## Troubleshooting

| Symptom | Check |
|---|---|
| No dot ever | `cat ~/.local/state/omarchy/agent-alerts.json` right after sending a prompt. Empty → hooks not active (`/hooks` in that session, or restart it). Has an entry → widget: `omarchy restart shell`. |
| Entry has `"win": []` or the dot is on the wrong workspace | The window was not resolved; you are probably in a multiplexer. `tr '\0' '\n' </proc/$(pgrep -x claude \| head -1)/environ \| grep -i herdr` — if herdr, make sure `ss` (iproute2) is installed. |
| Yellow never turns white after approval | Check the approved tool has finished; then `jq '.sessions[].open' ~/.local/state/omarchy/agent-alerts.json` — an entry that never clears means `PostToolUse` / `PostToolUseFailure` are not hooked (`/hooks`, or re-run `install.sh`). |
| White comes back about 2 s after green and stays until the next turn ends | The helper the hooks call predates the prompt-suggestion rule (v1.1.1). `grep -o '[^ ]*omarchy-agent-alert' ~/.claude/settings.json \| sort -u` prints which file they call: anything other than the one in the plugin folder → re-run `install.sh`; the one in the plugin folder → `omarchy plugin update dabu333.workspace-dots`. In a `claude --agent` session see "Known limits". |
| No sound | `echo $AGENT_ALERT_SOUND` in the session's environment (`off` mutes); `ls ~/.config/omarchy/plugins/dabu333.workspace-dots/assets/sounds` (missing → `omarchy plugin update dabu333.workspace-dots`); `paplay ~/.config/omarchy/plugins/dabu333.workspace-dots/assets/sounds/done.mp3` plays it by hand. A session in herdr gets herdr's sound, not ours (see Sound). |
| `paplay … done.mp3` by hand is silent too, while other programs play sound | WirePlumber keeps one volume per program and gives it to every later stream of that program: `grep application.name:paplay ~/.local/state/wireplumber/stream-properties` shows `channelVolumes` of 0. Set it back to 100 % (plays the sound once): `paplay ~/.config/omarchy/plugins/dabu333.workspace-dots/assets/sounds/done.mp3 & sleep 0.3; pactl set-sink-input-volume "$(pactl -f json list sink-inputs \| jq '[.[] \| select(.properties."application.name" == "paplay")][0].index')" 100%`. herdr's sounds go through `paplay` too. |
| A dot keeps pulsing white after the chat ended | `jq '.sessions[] \| {state, bg, pid, at}' ~/.local/state/omarchy/agent-alerts.json`. A non-empty `bg` is a background task still running (a dev server, a watcher: `/tasks` in that session lists it; background shells count as work). Then `cat ~/.local/state/omarchy/agent-alert.log`: a line there is a write the helper dropped. |
| Yellow/green look wrong | The theme's `colors.toml` lacks `yellow`/`green` → the Tokyo Night fallbacks are used. Add the keys to a custom theme overlay. |
| Running dot hard to see | It uses the bar `foreground` (theme text colour), so it is as visible as the workspace numbers themselves. |
| Widget warnings | Only in `/run/user/1000/quickshell/by-pid/<pid>/log.log` (`qs list --all` prints the pid), never journalctl. |
| Widget edited but unchanged | Saving under `~/.config/omarchy/plugins/` logs a reload but the bar keeps the old code: `omarchy restart shell`. |
| `omarchy plugin update` refuses (local edits, diverged, or a tag checked out) | `git -C ~/.config/omarchy/plugins/dabu333.workspace-dots status`; `checkout main`, stash or `reset --hard origin/main` there, then update again. `build/` is git-ignored and never the cause. |
| Notification "Workspace dots are off" | An Omarchy update changed the stock workspace widget at one of the patch's two anchors, or the patched widget failed to load; the bar runs the stock widget without dots. `~/.config/omarchy/plugins/dabu333.workspace-dots/bin/omarchy-workspace-dots-sync --check` shows the hunk that no longer fits. Fix: update the plugin (`omarchy plugin update dabu333.workspace-dots`, then re-run `install.sh`); as a developer, regenerate `plugin/workspaces-dots.patch` against the new stock file, run `tests/sync.sh`, refresh `tests/fixtures/stock-Workspaces-4.5.0.qml`. |
| Every pill grey, no workspace marked, no dots (Omarchy ≥ 4.5 with v1.2.0 or older) | v1.2.0 kept a full copy of the Omarchy 4.0.1 widget, which knows only workspaces 1–10. Update to v1.3.0 or newer (see Install). |
| Installer warns about the Claude Code version | `PermissionRequest` / `StopFailure` / `PostCompact` / `PostToolUseFailure` need Claude Code ≥ 2.1.241; older versions never light yellow or red. Update Claude Code, the hooks are already in place. |

## Tests

Everything under `tests/` is bash + jq, exits 0 when every assertion holds
and prints the first failing one otherwise. They test the checkout's helper;
`WSDOTS_HELPER=~/.config/omarchy/plugins/dabu333.workspace-dots/bin/omarchy-agent-alert` tests the installed one instead.
`tests/run-headless.sh` runs the six suites that need no bar, window or Claude session
(node, sync, install, helper, stress, replay; ~75 s). Before them it runs
`shellcheck` over the shell scripts if that is installed, a check for developers
that the plugin itself never needs. None of the suites needs
`sudo`, and none touches your real state file unless it says "real bar".

| Script | What it checks | Needs | Time |
|---|---|---|---|
| `node --test tests/agent-alerts.test.js` | the dot logic in `plugin/AgentAlerts.js`: state per workspace id in any monitor's block and on guest workspaces, severity, closed and half-created windows, acknowledgement, visible workspaces with a scratchpad, the state file and theme parsers | `node` | 0.1 s |
| `tests/sync.sh` | `omarchy-workspace-dots-sync` against a scratch home: the patch fits the **installed** stock widget (red = upstream drift, before you notice it), a first build, no rebuild without a change, an upstream change elsewhere comes along, an upstream change at an anchor and a QML error after the restart both end on the stock widget with a notification | `patch`; fake `omarchy`/`notify-send`/`quickshell` | 1 s |
| `tests/install.sh` | `install.sh` / `uninstall.sh` against a scratch home with a symlinked `settings.json` and fake `sudo`/`omarchy`/`hyprctl`/`claude`: backups next to the link target only when something changes (newest 2 kept), the question before `settings.json` changes (n, Enter, y, `--yes`, no terminal), a foreign hook in a group of ours survives, the widget built into the plugin's `build/`, no call of `sudo`, a refusal without the plugin folder and one when run from another folder, an old `<user>.workspaces` plugin swapped for this one | `jq`, `flock`, `patch`, `script` | 18 s |
| `tests/helper.sh` | the helper's state machine with crafted hook payloads (batch race, subagents, fingerprints, `idle_prompt`, background tasks, prompts of background agents, Claude Code's own agents, compact, acknowledgement, window resolution with several windows and with an inherited `$HERDR_SOCKET_PATH` against a fake herdr, prune, fast path, which state changes ring which sound, silence in herdr, a detached player that holds neither the hook nor the lock, at most 9 programs started for a permission prompt, a 724 KB Write payload in under 3 s, the state file's mode 600, a notification type matched as one exact word, one record per claude process and `/clear` with background work, a busy lock waited for 5 s and then logged) | any terminal; `python3` for the herdr case (skipped without) | 29 s ¹ |
| `tests/stress.sh` | three sessions × thirty events at once: never torn JSON, fast path counted, no temp files; prints the timing baseline | any terminal | 1 s |
| `tests/replay.sh` | the helper replays 16 hook traces of real sessions (`tests/fixtures/`, Claude Code 2.1.284 and 2.1.336) and must hold five invariants after every event: no stale yellow, no false "finished", no lost yellow, no false white, one record per process | any terminal | 25 s |
| `tests/move.sh` | real bar: a dot follows a moved scratch window and vanishes with a closed one, read from screenshots of the focused monitor's bar (the window opens directly on a workspace off screen) | running bar, `grim`, `magick`, `foot`; two of the first five workspaces of the focused monitor's block that no monitor shows and whose pills show no dot; any number of monitors | 8 s |
| `tests/blocks.sh` | real bar: on every connected monitor's bar, a session on a workspace of that monitor's block lights the right pill green (e.g. ws 11 → pill "1" on the second monitor) and the dot goes with the window | as `tests/move.sh`, per monitor | 15 s |
| `tests/multi.sh` | real bar: most pressing state wins, three headless `claude -p` sessions in one window, per-session acknowledgement (moves your focus away and back for ~1 s; every monitor ends on the workspace it showed) | as above, one such workspace, plus `claude` and the installed helper | 19 s |
| `tests/herdr.sh` | real bar: an interactive Claude session in a `herdr` pane (a herdr session of its own, `wsdots-herdr`) lights the pill of every window attached to herdr's server, not only the window that started it; once that window has closed, the other one alone; `/exit` clears the dot (both windows open directly on workspaces off screen) | as `tests/move.sh`, plus `herdr`, `claude` and the installed helper | 31 s |
| `tests/hooks.sh` | a real interactive Claude session in a pseudo-terminal: batch with a slow approval, deny with a message, Esc, `/exit` | `claude`, `python3`, a terminal in the shell's ancestry | 45 s |
| `tests/capture.sh <scenario>` | records a new trace for `tests/replay.sh` from a real interactive Claude session in a pseudo-terminal (eight scenarios); asserts nothing about the helper; costs one short sonnet session | `claude`, `python3` | 20 s – 3 min |

¹ Measured at load ~4; about 11 s of it is the sound cases' fixed waiting.

`tests/hooks.sh` has one timing assertion: the record is yellow 300 ms
after the PermissionRequest. The helper writes it in 86 ms (median of 30 at
load ~4), and the test passed at load 5. `tests/helper.sh` has one too: the
hook must return within 1 s while its sound plays (86 ms at load ~4). `tests/hooks.sh` and `tests/herdr.sh`
mark their scratch directory as trusted in `~/.claude.json` while they run
(an interactive session there would ask first) and remove that entry at the
end. `tests/bar-dots.sh` is the screenshot reader the bar tests share; it
reads the bar of the monitor it was calibrated on (`tests/bar-dots.sh
calibrate [monitor]`, default the focused one) and takes Hyprland's
workspace ids (`tests/bar-dots.sh 12` prints the dot state of pill "2" on the
second monitor). Every window the bar
tests open, the calibration's scratch window included, opens directly on a
workspace that no monitor shows; one shows on your screen only while
`tests/multi.sh` has moved your focus to it. A failing
`tests/replay.sh` names the trace; `tests/fixtures/README.md` describes each
scenario and which commit made it pass.

## Versions

- **v1.5.1** (this): the pulse of a white or yellow dot now moves in 10
  steps a second instead of on every frame. It looks the same and costs
  less: measured on one machine with one pulsing dot, the bar process went
  from about 12 % to about 3 % of one CPU core, Hyprland from about 5 % to
  about 3 %. Way back to the smooth pulse: `git revert 576ee2f`, then
  `bin/omarchy-workspace-dots-sync --force`.
- **v1.5.0**: an Omarchy shell plugin that installs with two
  commands and without `sudo`. `omarchy plugin add` clones the repo (plugin
  id `dabu333.workspace-dots`, `manifest.json`); `install.sh` builds the
  widget and adds the hooks. Everything runs from the plugin folder: the
  helper, the widget builder and the sounds are no longer copied to
  `/usr/local`, so `omarchy plugin update` updates them too. `install.sh`
  asks before it changes `~/.claude/settings.json` (`--yes` skips the
  question); on "no" it leaves the file alone and prints the block to paste.
  `uninstall.sh` needs no `sudo` either. An older install is moved over by
  the same two commands. New: "Feedback welcome" and issue templates.
- **v1.4.0**: no more dots stuck on white. One record
  per claude process: `/clear` replaces the old session's record instead of
  leaving an orphan. A session with no hook event for 60 minutes shows green.
  The helper waits up to 5 s for the lock instead of 1 s and logs every write
  it drops to `~/.local/state/omarchy/agent-alert.log`. A write reuses the
  window of its own claude process instead of asking `hyprctl` again
  (23–28 ms instead of 33–38 ms). The herdr logic lives in `lib/herdr.sh`.
  The bar starts the helper with `Quickshell.execDetached`, and the patch to
  the stock widget is two one-line insertions.
- **v1.3.0**: works on Omarchy 4.5, where every monitor has its own
  block of ten workspaces. The plugin no longer keeps a copy of
  the stock widget: `omarchy-workspace-dots-sync` builds it from the
  installed one plus `plugin/workspaces-dots.patch`, after every `omarchy
  update` and at every login, and falls back to the stock widget with a
  notification when the patch no longer fits. All of the stock widget's
  features stay: per-monitor blocks, guest workspaces, layout glyph,
  wheel. The dot logic is `plugin/AgentAlerts.js` with node unit tests.
- **v1.2.0**: green, red and yellow play herdr's sounds (see Sound),
  except for sessions in herdr, which plays its own. A permission prompt's
  yellow is written in 86 ms instead of 243 ms (median at load ~4): the
  helper starts 11 programs to write it instead of 46.
- **v1.1.1** — GitHub release "Version 1.1.1": yellow turns white as soon
  as a question is answered; white while background subagents or shells
  still run, green once the last has reported back; yellow until every open
  prompt is answered, a background agent's included; green stays green when
  Claude Code's prompt suggestion tries a tool; a terminal started from a
  herdr pane lights its own pill. Tests: `tests/replay.sh` replays 14 hook traces of real
  sessions and `tests/capture.sh` records more; `tests/herdr.sh` runs a
  real session in herdr; the bar tests run on any number of monitors and
  open their windows directly on workspaces off screen.
- **v1.1** — GitHub release "Version 1.1": per-session records with window
  addresses, the prompt state machine above, ten hooks, per-session
  acknowledgement, symlink-safe installer, `tests/`.
- **v1.0** — GitHub release "Version 1", kept as a fallback. To go back:

  v1.0 predates the plugin manifest: first run `uninstall.sh` and
  `omarchy plugin remove dabu333.workspace-dots`, then:

```bash
git clone -b v1.0 https://github.com/Dabu333/omarchy-workspace-dots.git ~/.local/share/omarchy-workspace-dots && rm -f ~/.local/state/omarchy/agent-alerts.json && ~/.local/share/omarchy-workspace-dots/install.sh
```

  The state file must go: v1.0 keeps one record per workspace and shows
  nothing for v1.1's per-session records. To return, run v1.0's
  `uninstall.sh` from `~/.local/share/omarchy-workspace-dots`, then the two
  install commands above.

## Uninstall

```bash
~/.config/omarchy/plugins/dabu333.workspace-dots/uninstall.sh
omarchy plugin remove dabu333.workspace-dots
```

`uninstall.sh` removes what `install.sh` added, without `sudo`: it strips
the hooks first (settings backed up, written through a symlink onto the real
file), disables the plugin (Omarchy's own workspace widget comes back in its
place) and an old `<user>.workspaces` plugin of ours, removes `build/`, the
two Omarchy hooks, the state file, its temp files, the drop log and the lock.
`omarchy plugin remove` then deletes the plugin folder, and with it the
helper, the builder and the sounds.

**Keep that order.** `omarchy plugin remove` runs no script of the plugin.
Run alone, it leaves the ten hooks in `~/.claude/settings.json`, the two
Omarchy hook files and the state file behind. They do nothing once the folder
is gone (each hook first checks that its script exists), but they stay until
you remove them.

If an install up to v1.4.0 left root-owned copies in `/usr/local`,
`uninstall.sh` ends by printing the `sudo rm -rf …` command that removes
them.

## Feedback welcome

A dot that shows the wrong colour, a sound at the wrong moment, a setup this
was not tried on (another terminal, another multiplexer, another agent): please
tell me.

- **Bug:** [open a bug report](https://github.com/Dabu333/omarchy-workspace-dots/issues/new?template=bug.md).
  It asks for your Omarchy and Claude Code versions, your terminal, what the
  dot did and what you expected.
- **Idea:** [open an idea](https://github.com/Dabu333/omarchy-workspace-dots/issues/new?template=idea.md).

Check "Known limits" and "Troubleshooting" above first; your case may already
be there.

---

## For AI assistants

`SKILL.md` is written so an agent can reproduce or adapt this on another
Omarchy machine without rediscovering the traps above.
