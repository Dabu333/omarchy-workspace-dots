# Omarchy Workspace Dots

Workspace pills in the Omarchy bar light up when a Claude Code session on that
workspace needs you.

| Dot | Meaning | Colour | Pulse |
|---|---|---|---|
| **red** | Claude is **blocked** — permission prompt or a question | `bar.urgent` | fast (350 ms) |
| **blue** | Claude **finished** its turn | `Color.accent` | slow (700 ms) |

The dot clears when you focus that workspace, send the next prompt in that
session, or the session ends. If you are already looking at the workspace,
nothing lights up.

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

### 1. The helper — `~/.local/bin/omarchy-agent-alert`

A bash script Claude Code's hooks call. It receives the hook payload on stdin,
works out **which Hyprland workspace the calling session lives on**, and
writes the state into `~/.local/state/omarchy/agent-alerts.json`:

```json
{ "sessions": { "<session_id>@<ws>": { "ws": 5, "state": "done", "at": 1787593564, "pid": 181345, "sid": "<session_id>" } } }
```

Subcommands: `input`, `done`, `clear`, `clear --ws N`. Every path exits 0 — a
failing hook must never disturb a session.

```bash
install -m 755 bin/omarchy-agent-alert ~/.local/bin/omarchy-agent-alert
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
file, per-pill `alert` state, two shared pulse animations, and a dismiss on
focus that both hides the dot instantly and tells the helper to clear it.

### 3. Claude Code hooks — `~/.claude/settings.json`

Five events, all calling the helper (see `hooks/claude-hooks.json`):

| Event | Call | Why |
|---|---|---|
| `Stop` | `done` | turn finished |
| `Notification` (matcher `permission_prompt\|idle_prompt\|agent_needs_input`) | `input` | Claude is waiting for you |
| `UserPromptSubmit` | `clear` | you answered |
| `SessionEnd` | `clear` | session gone |
| `PostCompact` | `clear` | compaction is not a finished turn |

The installer merges these with `jq` and keeps any hooks you already have.
By hand: `jq --slurpfile h hooks/claude-hooks.json '.hooks = $h[0]' ~/.claude/settings.json`
(only if you have no other hooks).

### 4. Verify

From a Claude session on workspace N, ask something trivial and switch to
another workspace before it answers. Pill N gets a slow blue dot; switching
back clears it. Watch the state with
`cat ~/.local/state/omarchy/agent-alerts.json`.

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

- **No false alerts.** `Stop` also fires on the auto-compact boundary
  (`stop_hook_active: true`) — ignored. Only three `notification_type`s count
  as "needs input"; `auth_success`, `quota_auto_resume_*` etc. are filtered
  both by the hook matcher and inside the helper.
- **`input` outranks `done`.** A turn ending while a prompt is still open
  keeps the red dot.
- **Dead sessions are pruned** on every write (`kill -0 pid`) plus a 12 h TTL,
  so a `kill -9`'d session cannot leave a permanent dot.
- **Focus clears instantly** in the widget (`dismissedAt`), and a debounced
  `clear --ws N` catches up the file.
- **Atomic writes** (`mktemp` + `mv`) under `flock`; the lock lives in
  `$XDG_RUNTIME_DIR` so Quickshell's directory watch is not woken by it.

## Troubleshooting

| Symptom | Check |
|---|---|
| No dot ever | `cat ~/.local/state/omarchy/agent-alerts.json` right after a turn ends from a session on a *non-focused* workspace. Empty → hooks not active (`/hooks` in that session). Has an entry → widget: `omarchy restart shell`. |
| Dot on the wrong workspace | You are in a multiplexer. `tr '\0' '\n' </proc/$(pgrep -x claude \| head -1)/environ \| grep -i herdr` — if herdr, make sure `ss` (iproute2) is installed. |
| Widget warnings | Only in `/run/user/1000/quickshell/by-pid/<pid>/log.log` (`qs list --all` prints the pid), never journalctl. |
| Hot-reload stalls | `omarchy restart shell`. |

## Uninstall

`./uninstall.sh` — disables the clone, re-enables `omarchy.workspaces`,
removes helper/state, strips the hooks (settings backed up first).

## For AI assistants

`SKILL.md` is written so an agent can reproduce or adapt this on another
Omarchy machine without rediscovering the traps above.
