---
name: omarchy-workspace-dots
description: Install or adapt "Omarchy Workspace Dots" — workspace-pill alerts in the Omarchy bar for Claude Code sessions (red = needs input, blue = finished). Use when a user on Omarchy/Hyprland asks to see from the bar which workspace's AI session is done or blocked.
---

# Omarchy Workspace Dots — agent instructions

You are installing a known-good, already-verified feature. **Do not redesign
it.** Copy the files, run the installer, verify. Deviate only where this
machine differs, and say so.

## 1. Preflight (read-only, do all of it before changing anything)

```bash
omarchy --version 2>/dev/null; hyprctl version | head -1; claude --version
omarchy plugin list | grep -E 'workspaces|bar '
command -v jq flock ss hyprctl
jq .hooks ~/.claude/settings.json          # existing hooks? installer merges, never overwrites
cat ~/.config/omarchy/shell.json | jq '.bar.layout.left'
ls ~/.config/omarchy/plugins/
# How are Claude sessions launched? This decides the workspace-resolution path.
for p in $(pgrep -x claude); do c=$p; for i in 1 2 3 4 5 6; do pp=$(awk '/^PPid:/{print $2}' /proc/$c/status); printf '%s(%s) <- ' "$(cat /proc/$c/comm)" "$c"; c=$pp; [ "$c" -le 1 ] && break; done; echo; done
hyprctl -j clients | jq -r '.[] | "\(.pid) ws=\(.workspace.id) \(.class)"'
```

Requirements: Omarchy 4.x with the Quickshell bar (`omarchy plugin` exists),
`jq`, `flock` (util-linux), `ss` (iproute2), Claude Code ≥ 2.1 with hooks
`Stop`, `Notification`, `UserPromptSubmit`, `SessionEnd`, `PostCompact`.

## 2. Install

```bash
./install.sh
```

If the user wants it done by hand, follow README "Install (A → Z)" exactly;
the three pieces are `bin/omarchy-agent-alert`, `plugin/Workspaces.qml`
(into the `omarchy plugin clone omarchy.workspaces` directory), and
`hooks/claude-hooks.json` merged into `~/.claude/settings.json`.

Never hand-edit `~/.config/omarchy/shell.json`; `omarchy plugin clone/enable`
own it. Back up before touching `~/.claude/settings.json` (no git here).

## 3. Verify — do not report success without this

1. `cat ~/.local/state/omarchy/agent-alerts.json` → `{"sessions":{}}` exists.
2. Simulated hook from an existing session's shell. The helper suppresses
   alerts for the *focused* workspace, so make a scratch copy with that line
   neutralised and point the walk at a real claude pid on another workspace:
   ```bash
   S=$(mktemp); cp ~/.local/bin/omarchy-agent-alert "$S"
   sed -i 's/^    \[ "\$ws" = "\$active" \] && return 0/    :/; s/^  walk_up \$\$$/  walk_up "${FAKE_PID:-$$}"/' "$S"
   echo '{"session_id":"test"}' | FAKE_PID=<claude pid> bash "$S" done
   cat ~/.local/state/omarchy/agent-alerts.json     # expect ws = that session's workspace
   echo '{"session_id":"test"}' | bash "$S" clear; rm "$S"
   ```
   While the entry exists the pill must show a blue dot (look, or ask the user).
3. Ask the user for the real signal: finish a turn on workspace N while on
   another workspace → dot under N; focus N → gone.

## 4. Known traps (each cost a session — do not rediscover them)

- **Multiplexers.** If the ancestry shows `herdr server` (or the claude env has
  `HERDR_ENV=1`), the plain tree walk resolves to the workspace of the window
  that *first* started the server — wrong for every other window. The shipped
  helper handles herdr via `ss -xp` socket peers. tmux/zellij are **not**
  handled (server is reparented to init); if the user runs those, extend
  `herdr_client_workspaces` with the same peer-inode approach against the
  tmux/zellij server pid and tell the user it is new, untested code.
- **pid ↔ workspace is not 1:1** (Nautilus owns windows on several
  workspaces). Keep the "bail on ambiguity" branch.
- **`Notification` matcher matches `notification_type` exactly** (pipe list,
  not a regex). `auth_success`, `push_notification`, `quota_auto_resume_*` must
  never light the bar.
- **`Stop` fires on auto-compact** with `stop_hook_active: true` → ignore.
- **`Util.shellQuote`** is the quoting helper in the bar's QML (`qs.Commons`);
  there is no `bar.shellQuote`. `bar.run` is fire-and-forget.
- **Do not drive `activeColor` per frame** — `WidgetButton`'s label has a
  160 ms colour Behavior. Pulse the dot's opacity/scale instead (already done).
- **Widget hot-reload can stall silently** → `omarchy restart shell`. QML
  warnings only in `/run/user/$UID/quickshell/by-pid/<pid>/log.log`.
- **Test entries need a live `pid`** or the prune reaps them immediately.
- **The Quickshell FileView watches the state directory** — keep the flock
  file out of it (it is in `$XDG_RUNTIME_DIR`).
- `omarchy plugin clone` derives the id from `$USER` → `<user>.workspaces`;
  `moduleName: "omarchy.workspaces"` inside the QML stays as-is (`clonedFrom`
  routes IPC).

## 5. Rollback

`./uninstall.sh`, or: `omarchy plugin disable <user>.workspaces`,
`omarchy plugin enable omarchy.workspaces left`, delete the `hooks` entries
containing `omarchy-agent-alert` from `~/.claude/settings.json`.
