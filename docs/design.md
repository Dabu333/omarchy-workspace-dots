# Design notes

Why the helper finds the workspace the way it does, and the rules that keep the dots from being annoying.
The hooks and the state file are described in [install.md](install.md).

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
  hooks section of [install.md](install.md)) may try a tool 1.4–2.2 s after `Stop`: an `ls` of a directory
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
  window is gone shows nowhere even before that. A record whose `at` is not a
  plain decimal number counts as expired.
- **Nothing is written that is already there.** The fast path skips the
  compositor and the file when the record would not change; a write that
  produces identical JSON leaves the file's inode and mtime alone.
- **Atomic writes** (a temporary file of mode 600, then `mv`) under `flock -w 5`. The lock is a
  `flock` on the state directory itself: no lock file exists, so none can be planted in its
  place, and Quickshell's directory watch is not woken (it listens for files that are created,
  moved, deleted or change attributes, not for a directory being opened).
- **The state belongs to the helpers.** The installer deletes and overwrites nothing in the
  state directory; it creates the state file only when it is missing (`ln`, which never
  overwrites). An update therefore needs no coordination with a helper of any version, and
  the dots of live sessions survive it. The uninstaller removes the state file, the staged
  files and the drop log under the same lock, and nothing when it cannot get it in 10 s.
  Two leftovers are accepted: a helper killed between staging and rename leaves its
  `.agent-alerts.<pid>` (a few hundred bytes) until the uninstall, and a helper that finishes
  after the uninstaller's cleanup creates the state file again (about 100 bytes).
- **Text from the state file is data.** A record's `pid` and `at` reach `kill` and bash
  arithmetic only when they are plain decimal numbers (no leading zero, at most 18 digits),
  in the pruning and in the fast path alike.
- **No silent drops.** A write the helper gives up on (lock busy for 5 s, file not
  replaceable) is one line in `~/.local/state/omarchy/agent-alert.log` (mode 600, cut to its
  newest 32 KB past 64 KB). A drop has no lock, so it only appends; the cut is done by the
  next write that holds the lock.
- **One record per claude process.** `/clear`, `/resume` and a continued session switch the
  session id inside the same process; the new id's first write drops the old id's record, so
  a lost `SessionEnd` cannot leave a dot behind. `/clear` with background agents running keeps
  the dot white until then: the agents carry over into the new session.
- **Theme-aware.** Yellow/green are re-read from `colors.toml` on file change
  and on the shell's own theme-switch signal; white comes from the bar
  foreground, red from `bar.urgent`.
