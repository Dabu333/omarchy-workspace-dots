# Omarchy Workspace Dots

Workspace pills in the Omarchy bar carry a status light for the Claude Code
session on that workspace — top-left of the pill, visible on the focused
workspace too.

| Dot | Meaning | Colour | Pulse | Goes away when |
|---|---|---|---|---|
| **white** | Claude is **working** | bar `foreground` (theme text colour) | slow (700 ms) | the next state change (done / input / error / session end) |
| **yellow** | Claude **needs you** — permission prompt, question, elicitation | theme `colors.toml` `yellow` (fallback `#e0af68`) | fast (350 ms) | Claude actually gets your answer — approve (→ white), deny/reply (→ white or green), Esc + new prompt (→ white). **Never** by just visiting the workspace |
| **green** | Claude **finished** its turn | theme `colors.toml` `green` (fallback `#9ece6a`) | none | you have been on that workspace and then **leave** it |
| **red** | the turn **failed** (API error, rate limit, network, crash) | `bar.urgent` | none | same as green |

Tool failures are not errors here — Claude handles those itself and stays
white. When several sessions share a workspace the pill shows the most pressing
one: yellow > red > green > white.

Built and verified on **Omarchy 4.0.0.alpha / Hyprland 0.56 / Quickshell 0.3 /
Claude Code 2.1.241**, terminals `foot`, with and without the `herdr`
multiplexer.

---

## Install (A → Z)

```bash
git clone git@github.com:Dabu333/omarchy-workspace-dots.git
cd omarchy-workspace-dots
./install.sh
```

That is the whole thing. `install.sh` is idempotent and backs up every file it
touches as `<file>.bak.<epoch>`. What it does, step by step — and what you
would do by hand:

### 1. The helper — `/usr/local/bin/omarchy-agent-alert`

A bash script Claude Code's hooks call. It is installed **root-owned** so that
nothing running as your user (an agent included) can rewrite a script that
executes inside every Claude Code tool call; that is the one `sudo` in the
installer. It receives the hook payload on stdin,
works out **which Hyprland workspace the calling session lives on**, and
writes the state into `~/.local/state/omarchy/agent-alerts.json`:

```json
{ "sessions": { "<session_id>@<ws>": { "ws": 5, "state": "done", "at": 1787593564, "pid": 181345, "sid": "<session_id>" } } }
```

Subcommands: `running`, `input`, `done`, `error`, `clear`, `clear --ws N`.
Latest event wins. Every path exits 0 — a failing hook must never disturb a
session. It runs on every tool call, so it is kept cheap (~25 ms plus one
`hyprctl -j clients` and one `ss -xp`).

```bash
sudo install -o root -g root -m 755 bin/omarchy-agent-alert /usr/local/bin/omarchy-agent-alert
```

### 2. The bar widget — a clone of the built-in workspaces plugin

Omarchy lets you clone a first-party plugin into `~/.config/omarchy/plugins/`
and it swaps the built-in for your copy:

```bash
omarchy plugin clone omarchy.workspaces      # -> ~/.config/omarchy/plugins/<user>.workspaces, enabled
install -m 644 plugin/Workspaces.qml ~/.config/omarchy/plugins/$USER.workspaces/Workspaces.qml
omarchy restart shell
```

`Workspaces.qml` is the stock widget plus: a `FileView` watching the state
file, a second `FileView` on the theme's `colors.toml` for yellow/green,
per-pill `alert` state with a severity ranking, two shared pulse animations,
and a focus-*leave* handler that hides green/red instantly and tells the
helper to clear them.

### 3. Claude Code hooks — `~/.claude/settings.json`

Eight events, all calling the helper (see `hooks/claude-hooks.json`):

| Event | Call | Why |
|---|---|---|
| `UserPromptSubmit` | `running` | you sent a prompt |
| `PreToolUse` (all tools) | `running` | a tool is about to run — this is also the "you approved it" signal, because `PreToolUse` fires only after permission is granted |
| `PermissionRequest` | `input` | permission prompt is about to open (no stdout → normal prompting continues) |
| `Notification` (matcher `permission_prompt\|agent_needs_input\|elicitation_dialog\|elicitation_url_dialog`) | `input` | Claude is waiting for you |
| `Stop` | `done` | turn finished |
| `StopFailure` | `error` | turn failed |
| `PostCompact` | `running` | after an **auto**-compact the agent carries on; the helper reads `trigger` and turns a **manual** `/compact` into `clear` |
| `SessionEnd` | `clear` | session gone |

`idle_prompt` is intentionally **not** in the `Notification` matcher: it fires
60 s after a finished turn and would flip green to yellow with no later event
to clear it.

The installer strips every hook group that mentions `omarchy-agent-alert`
and appends the current set, so re-running it after an upgrade never leaves
a stale wiring behind; hooks that are not ours are untouched. By hand:
`jq --slurpfile h hooks/claude-hooks.json '.hooks = $h[0]' ~/.claude/settings.json`
(only if you have no other hooks).

### 4. Verify

From a Claude session on workspace N:

1. Send a prompt → white slow dot top-left of pill N at once, even while you
   are on N.
2. Ask it to run something that needs approval → yellow fast dot. Switch away
   and back → still yellow. Approve → white. Deny → Claude ends the turn → green.
3. Turn ends → green. Stay on N → stays green. Switch to another workspace →
   gone.
4. Watch the state with `cat ~/.local/state/omarchy/agent-alerts.json`.

Sessions that were already running when you installed pick up the hooks via
Claude Code's settings watcher; if a session shows nothing, run `/hooks` in it
or restart it.

---

## How the workspace is found (the part that bit us)

The helper walks **up the process tree** from the hook shell
(`bash → claude → bash → foot`) and matches each ancestor pid against
`hyprctl -j clients` until one owns a window. Two traps:

1. **One pid can own windows on several workspaces** (Nautilus does). The
   helper bails instead of guessing.
2. **Terminal multiplexers.** With [`herdr`](https://herdr.dev) (`foot -e herdr`)
   every pane is a child of `herdr server`, whose parent is *whichever window
   first launched it*. The tree walk therefore always landed on that first
   workspace — every finished session showed up under workspace 2. The helper
   now detects the server (an ancestor named `herdr` with `server` in its
   cmdline, or the listener on `$HERDR_SOCKET_PATH`), finds the **attached
   clients** via `ss -xp` (peer inodes of the server's unix sockets), and walks
   each client up to *its* terminal window. A pane shown in several windows
   alerts every one of them; that is why state entries are keyed `sid@ws`.

   tmux/zellij daemonise their server (parent = init), so the tree walk finds
   nothing and no dot appears; the same socket-peer trick would work for them
   but is not implemented.

## Design rules that keep it from being annoying

- **Latest event wins.** No transition special-cases: a `running` after
  `input` *is* the feedback signal (approved tool → `PreToolUse`; deny/reply
  → Claude continues or stops).
- **Yellow clears only on feedback.** Visiting the workspace does nothing to
  it; that is the whole point of a "needs you" light.
- **Green/red clear on focus-leave**, not on focus-enter, so you get to see
  what finished. The widget hides them instantly (`dismissedAt`) and a
  debounced `clear --ws N` catches up the file — removing only `done`/`error`
  entries, never a `running`/`input` of another session on that workspace.
- **Error = `StopFailure` only.** Tool failures stay white; Claude deals with
  those.
- **No false alerts.** `Stop` also fires on the auto-compact boundary
  (`stop_hook_active: true`) — ignored. Only four `notification_type`s count
  as "needs input"; `auth_success`, `quota_auto_resume_*`, `idle_prompt` etc.
  are filtered both by the hook matcher and inside the helper.
- **Dead sessions are pruned** on every write (`kill -0 pid`) plus a 12 h TTL,
  so a `kill -9`'d session cannot leave a permanent dot.
- **Atomic writes** (`mktemp` + `mv`) under `flock`; the lock lives in
  `$XDG_RUNTIME_DIR` so Quickshell's directory watch is not woken by it.
- **Theme-aware.** Yellow/green are re-read from `colors.toml` on file change
  and on the shell's own theme-switch signal; white comes from the bar foreground, red from `Color`.

## Troubleshooting

| Symptom | Check |
|---|---|
| No dot ever | `cat ~/.local/state/omarchy/agent-alerts.json` right after sending a prompt. Empty → hooks not active (`/hooks` in that session, or restart it). Has an entry → widget: `omarchy restart shell`. |
| Dot on the wrong workspace | You are in a multiplexer. `tr '\0' '\n' </proc/$(pgrep -x claude \| head -1)/environ \| grep -i herdr` — if herdr, make sure `ss` (iproute2) is installed. |
| Yellow/green look wrong | The theme's `colors.toml` lacks `yellow`/`green` → the Tokyo Night fallbacks are used. Add the keys to a custom theme overlay. |
| Running dot hard to see | It uses the bar `foreground` (theme text colour), so it is as visible as the workspace numbers themselves. |
| Widget warnings | Only in `/run/user/1000/quickshell/by-pid/<pid>/log.log` (`qs list --all` prints the pid), never journalctl. |
| Hot-reload stalls | `omarchy restart shell`. |

## Uninstall

`./uninstall.sh` — disables the clone, re-enables `omarchy.workspaces`,
removes helper/state, strips the hooks (settings backed up first).

## For AI assistants

`SKILL.md` is written so an agent can reproduce or adapt this on another
Omarchy machine without rediscovering the traps above.
