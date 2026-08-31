---
name: omarchy-workspace-dots
description: Install or adapt "Omarchy Workspace Dots" — a per-workspace status light in the Omarchy bar for Claude Code sessions (white = working, yellow = needs input, green = finished, red = turn failed). Use when a user on Omarchy/Hyprland asks to see from the bar which workspace's AI session is running, done or blocked.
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
jq .hooks ~/.claude/settings.json          # existing hooks? installer strips only ours, keeps the rest
cat ~/.config/omarchy/shell.json | jq '.bar.layout.left'
ls ~/.config/omarchy/plugins/
grep -E '^(yellow|green|muted|red) ' ~/.local/state/omarchy/current/theme/colors.toml   # dot colours
# How are Claude sessions launched? This decides the workspace-resolution path.
for p in $(pgrep -x claude); do c=$p; for i in 1 2 3 4 5 6; do pp=$(awk '/^PPid:/{print $2}' /proc/$c/status); printf '%s(%s) <- ' "$(cat /proc/$c/comm)" "$c"; c=$pp; [ "$c" -le 1 ] && break; done; echo; done
hyprctl -j clients | jq -r '.[] | "\(.pid) ws=\(.workspace.id) \(.class)"'
```

Requirements: Omarchy 4.x with the Quickshell bar (`omarchy plugin` exists),
`jq`, `flock` (util-linux), `ss` (iproute2), Claude Code ≥ 2.1.241 with hook
events `UserPromptSubmit`, `PreToolUse`, `PermissionRequest`, `Notification`,
`Stop`, `StopFailure`, `PostCompact`, `SessionEnd` (check with
`grep -c StopFailure "$(readlink -f "$(command -v claude)")"` if in doubt).

## 2. Install

```bash
./install.sh
```

No checkout on this machine yet? The repo is private: use the one-line
install from README "On a new machine" (it signs `gh` in over HTTPS, clones
to `~/.local/share/omarchy-workspace-dots`, runs `install.sh`; the same line
updates). Do not try `curl … | bash` or an SSH clone — the raw URL 404s and
there is usually no SSH key.

If the user wants it done by hand, follow README "Install (A → Z)" exactly;
the three pieces are `bin/omarchy-agent-alert`, `plugin/Workspaces.qml`
(into the `omarchy plugin clone omarchy.workspaces` directory), and
`hooks/claude-hooks.json` merged into `~/.claude/settings.json`.

Never hand-edit `~/.config/omarchy/shell.json`; `omarchy plugin clone/enable`
own it. Back up before touching `~/.claude/settings.json` (no git here).

## 3. Verify — do not report success without this

1. `cat ~/.local/state/omarchy/agent-alerts.json` → `{"sessions":{}}` exists.
2. Helper logic in isolation (no live file touched): point `XDG_STATE_HOME`
   at a scratch dir, seed entries with a **live** claude pid, and check that
   `clear --ws N` removes only `done`/`error`, `clear` by sid removes that
   session, `input` with `notification_type: idle_prompt` is a no-op, and
   `running` with `hook_event_name: PostCompact, trigger: manual` clears.
   Do **not** override `XDG_RUNTIME_DIR` — `hyprctl` finds its socket there.
3. Simulated hook from an existing session's shell, pointing the walk at a
   real claude pid:
   ```bash
   S=$(mktemp); cp /usr/local/bin/omarchy-agent-alert "$S"
   sed -i 's/^  walk_up \$\$$/  walk_up "${FAKE_PID:-$$}"/' "$S"
   echo '{"session_id":"test"}' | FAKE_PID=<claude pid> bash "$S" running
   cat ~/.local/state/omarchy/agent-alerts.json     # expect ws = that session's workspace, state running
   echo '{"session_id":"test"}' | FAKE_PID=<claude pid> bash "$S" done
   echo '{"session_id":"test"}' | bash "$S" clear; rm "$S"
   ```
   While the entries exist the pill must show a white (then green) dot
   top-left — even if that workspace is focused. Look with
   `grim -g "0,0 600x44" -s 3 /tmp/bar.png`, or ask the user.
4. Ask the user for the real signal: send a prompt on workspace N → white at
   once; trigger a permission prompt → yellow, approve → white; turn ends →
   green; leave N → gone.

## 4. Known traps (each cost a session — do not rediscover them)

- **`PreToolUse` is the approval signal.** It fires only after permission
  is granted, so `PreToolUse → running` is what turns yellow back to white.
  Do not add a "approved" hook of your own; there is none.
- **`idle_prompt` must stay out of the `Notification` matcher** and out of
  `WANTED_NOTIFICATIONS`. It fires 60 s after a finished turn and would flip
  green to yellow with no later event to clear it.
- **`clear --ws N` removes only `done`/`error`.** The widget calls it on
  focus-leave; a `running`/`input` of another session on that workspace must
  survive.
- **Yellow/green come from `$HOME/.local/state/omarchy/current/theme/colors.toml`**
  (`yellow`, `green` keys), not from `Color` — it exposes only
  foreground/background/accent/urgent/muted. The widget reloads them on file
  change and on `Color.shellValuesChanged` (the shell's theme-switch IPC).
- **Focus-leave dismissal lives at the widget root** (`Connections` on
  `Hyprland.focusedWorkspaceChanged` with a `lastFocusedId`), not per pill:
  the Repeater rebuilds pills when `Hyprland.workspaces.values` changes,
  often at the same moment as a focus change, and a per-pill handler is lost.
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
  never light the bar. `PermissionRequest` carries **no** `notification_type`;
  the helper treats an empty value as wanted.
- **`Stop` fires on auto-compact** with `stop_hook_active: true` → ignore.
  `PostCompact` carries `trigger: auto|manual`; only `auto` means "still
  running".
- **`Util.shellQuote`** is the quoting helper in the bar's QML (`qs.Commons`);
  there is no `bar.shellQuote`. `bar.run` is fire-and-forget.
- **Do not drive `activeColor` per frame** — `WidgetButton`'s label has a
  160 ms colour Behavior. Pulse the dot's opacity/scale instead (already done).
- **Widget hot-reload can stall silently** → `omarchy restart shell`. QML
  warnings only in `/run/user/$UID/quickshell/by-pid/<pid>/log.log`.
- **Test entries need a live `pid`** or the prune reaps them immediately.
- **The Quickshell FileView watches the state directory** — keep the flock
  file out of it (it is in `$XDG_RUNTIME_DIR`).
- **The helper runs on every `PreToolUse`** (~25 ms + `hyprctl` + `ss`).
  Keep it synchronous — an `async` hook would race `Stop`.
- `omarchy plugin clone` derives the id from `$USER` → `<user>.workspaces`;
  `moduleName: "omarchy.workspaces"` inside the QML stays as-is (`clonedFrom`
  routes IPC).

## 5. Rollback

`./uninstall.sh`, or: `omarchy plugin disable <user>.workspaces`,
`omarchy plugin enable omarchy.workspaces left`, delete the `hooks` entries
containing `omarchy-agent-alert` from `~/.claude/settings.json`.
