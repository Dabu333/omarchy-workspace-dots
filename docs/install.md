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
| 2 | Swaps an old `<user>.workspaces` plugin of ours for this one, or enables this one; asks to replace any other workspace widget in the bar (a clone such as "My Workspaces", or the stock one next to this plugin), so the bar shows one row of workspace numbers (only a yes or `--replace-widget` replaces it, never `--yes`); installs the two Omarchy hooks that rebuild the widget | `~/.config/omarchy/shell.json` (via `omarchy plugin`), `~/.config/omarchy/hooks/{post-update,post-boot}.d/omarchy-workspace-dots.hook` | no |
| 3 | Per row of `lib/agents/registry` ([3](#3-the-agents-hooks)): asks, then merges ten hooks into Claude Code's settings; for each other agent only when its program is installed: asks, then appends nine hooks to Codex's hooks file, appends a `hooks:` block of nine hooks to Hermes's `config.yaml`, sets the key `"ai-dots"` (two hooks) in Antigravity's hooks file, writes a file of our own (seven hooks) for Grok Build; backup beside the real file when an existing file changes | `~/.claude/settings.json`; `~/.codex/hooks.json` (`$CODEX_HOME/hooks.json` when that is set); `~/.hermes/config.yaml`; `~/.gemini/config/hooks.json`; `~/.grok/hooks/ai-dots.json` | no |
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
- `install.sh --yes` adds the hooks without asking. Without a terminal to
  ask on (a script, a pipe) the installer stops before it changes anything,
  unless `--yes` is given.
- Replacing another workspace widget in the bar (a clone such as "My
  Workspaces", or the stock one next to ai_dots) is a separate question:
  `--yes` does not answer it. Without `--yes`, it is asked on the terminal
  (`[Y/n]`). A run with `--yes` asks nothing, so the other widget stays
  unless `--replace-widget` is given too (`install.sh --yes
  --replace-widget`); the installer then prints the command to remove it
  later.

**The question for Codex** is the same question for Codex's
`hooks.json`, asked only when `codex` is on your `PATH` and the file does not
hold the hooks yet; `--yes` answers it too. **n** leaves the file as it is
(none is created) and Codex sessions show no dot. A `hooks.json` the
installer cannot read as a hooks file is left byte for byte, with a warning.
After a **y** one more step is yours: Codex asks you to review the new hooks
before it runs them (see [docs/agents/codex.md](agents/codex.md)).

**The questions for Hermes, Antigravity and Grok Build** work the same way,
each asked only when that agent's program is on your `PATH` (`hermes`; `agy`
or `antigravity`; `grok`) and its file does not hold the hooks yet. After a
**y** for Hermes one more step is yours: Hermes asks "Allow this hook to
run? [y/N]" for each hook at its next start in a terminal (see
[docs/agents/hermes.md](agents/hermes.md)). Antigravity and Grok Build run
the hooks without a review ([docs/agents/antigravity.md](agents/antigravity.md),
[docs/agents/grok.md](agents/grok.md)).

**`sudo`** is used by `omarchy pkg add` in step 0, and only when a package
is missing. `install.sh` calls it nowhere else, and `uninstall.sh` not at
all.

**Outside the plugin folder** the installer writes exactly these: the ten
hooks in `~/.claude/settings.json` (step 3), the nine hooks in
`~/.codex/hooks.json` when Codex is installed (step 3), the `hooks:` block in
`~/.hermes/config.yaml`, the key `"ai-dots"` in `~/.gemini/config/hooks.json`
and the file `~/.grok/hooks/ai-dots.json` when Hermes, Antigravity or Grok
Build is installed (step 3), the backups step 3 writes next to a file it
changes, the two Omarchy hook files and
the plugin's entry in `~/.config/omarchy/shell.json` (step 2), and the state
file (step 4).

**Dependencies:**

- Omarchy 4.x with its Quickshell bar (checked on 4.6.0);
- Claude Code 2.1.241 or newer (older: installs, but never shows yellow or red);
- Codex: optional (checked with 0.175.0); without it step 3 skips it;
- Hermes Agent: optional (checked with v0.21.1);
- Antigravity CLI: optional, 1.5.22 or newer (checked with 1.5.32; older: installs, but shows no dot);
- Grok Build: optional (checked with 2.0.21);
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

`install.sh` backs up `settings.json` as `<file>.ai-dots.bak.<epoch>` when it changes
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

## 3. The agents' hooks

Step 3 runs once per row of `lib/agents/registry`
([design.md](design.md), "The registry"), in the registry's order. A row
whose detect names programs is skipped unless one of them is on your `PATH`;
Claude Code's row has none and is always wired. Each agent's hooks file is
yours: the installer works out what the merge would write, and when that
differs from what is there it says what it adds and asks first (`--yes`
answers). A file it cannot read as that agent's hooks file is left byte for
byte, with a warning (for Claude Code, whose hooks are the plugin's purpose,
the installer stops there). For Hermes, whose hooks are a block in its
`config.yaml`, that means any file the installer cannot read as plain
top-level `key:` lines, or one with a `hooks:` key of yours; it then prints
the block, or next to your own `hooks:` key just its entries, to add by
hand ([docs/agents/hermes.md](agents/hermes.md), "Limits"). It writes through a symlink onto the real file,
mode 600 (mode 400 where you made that file read-only), after a backup `<file>.ai-dots.bak.<epoch>` next to that file; of
those it keeps the newest two and prunes no file of any other name (the
`<file>.bak.<epoch>` backups of releases up to 1.7.2 are yours to delete). When the
backup cannot be written, `install.sh` and `uninstall.sh` end with an error
and leave the file exactly as it is. The plan, the backup and the new file are all made
from one snapshot of the file, and the new file replaces it only while it
still equals that snapshot: when the agent or an editor saved it in
between, the script plans again from the file as it is then, three tries in
all, and after the third leaves it as it is and says so. What it cannot
catch is a save in the instant between that last comparison and the rename
that puts the new file in place. A hook is ours when it equals one this
plugin writes (`hooks/<agent>-hooks.json`) or an older release wrote
(`hooks/retired-commands.json`); a hook of yours that mentions or wraps the
helper is yours and stays, as do all others. `uninstall.sh` takes exactly
ours out of the file of every row, whatever its detect says.

Each agent's events, calls and rules: [docs/agents/](agents/) —
[Claude Code](agents/claude.md), [Codex](agents/codex.md),
[Hermes](agents/hermes.md), [Antigravity](agents/antigravity.md),
[Grok Build](agents/grok.md).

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
