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

## Agents and adapters

The helper is two parts. `bin/omarchy-agent-alert` is the **core** and knows
no agent: the state file and its lock, window resolution, liveness pruning,
the sound, the bar's acknowledgement and the log. What one agent's hook
payload means is in that agent's **adapter**, `lib/agents/<agent>.sh`, which
the core sources. Claude Code's is `lib/agents/claude.sh`; its rules are the
ones the next section describes. Codex's is `lib/agents/codex.sh`; its rules
are in [docs/agents/codex.md](agents/codex.md). Hermes, Antigravity and
Grok Build have one each (`lib/agents/hermes.sh`, `lib/agents/antigravity.sh`,
`lib/agents/grok.sh`), with its rules on the agent's page under
[docs/agents/](agents/).

A call is `omarchy-agent-alert --agent <agent> <running|input|done|error|clear>`
with the payload on stdin. Without `--agent` the agent is `claude`, and
Claude Code's hooks call the helper that way: they are the hooks v1.6.2
wrote, so a `settings.json` and a plugin folder of different versions work
together (a helper up to v1.6.2 does nothing at all when it is handed
`--agent`). A record's key is
`<agent>:<session id>` and the record names its agent, so two agents never
collide on an id. A record written up to v1.6.2 (the bare session id as key,
no `agent`) is Claude Code's: it is shown, pruned and cleared as before, and
the session's next write moves it to `claude:<session id>`. There is no
migration step.

**The contract.** An adapter defines and nothing else; the core calls it in
this order:

| The adapter provides | What it is |
|---|---|
| `agent_read` | reads the payload (the core's `$payload`, with `jq` only) and sets `SID`, the session id, and `EVENT`, the event's name for the log. |
| `agent_event <state>` | decides what the record becomes and says so through the two functions below. Never called without a valid `SID`. |
| `AGENT_ARGV0` (optional) | a glob over argv0, for an agent whose process runs under a version number as its comm (`2.1.341`): such an ancestor is the agent when its argv0 matches. The process names themselves are the registry's comm column. |
| `AGENT_CHILDREN=bg` (optional) | for an agent whose subagents carry session ids of their own: a session id listed in the `bg` of a record of the same agent is that record's child, and its writes go to the parent record. **The adapter's duty:** the core cannot tell a child's event that comes before its id is in `bg` (or after it has left) from a new session of the same process, which drops the parent by the pid rule. So only an event a child session cannot fire may create a record; every other write passes the guard `$r != null`. |
| `AGENT_PID_SESSIONS=one\|many` (optional, `one` when unset) | `one`: a write drops the other records of the same agent process (a new session id after `/clear`). `many`: one process holds several sessions at once, and nothing is dropped. |
| `CHILD` (optional, set by `agent_read`) | the id of the child that sent the event, `[A-Za-z0-9._-]`, 1 to 128 characters. A write with a `CHILD` (or a child found through `bg`) never creates a record and keeps the parent's `pid`, `ws` and `win`; without the parent's record it ends after the unlocked read, before any window lookup. A clear takes the child out of `bg` and closes its prompts, and the record stays; an `input` record left without a prompt becomes what a write of `done` makes of it (`running` while `bg` names work, else `done`), with `at` set to now as a write sets it, and no sound. |

| The core provides | What it does |
|---|---|
| `write_state <state> [open-expr] [guard] [bg] [bg-expr] [--arg name value …]` | one write of the session's record under the lock: `state` is what the record says while no prompt is open; `open-expr` is a jq expression for the new `open` list over `$open` (the stored list), `$at` (now), `$bg` and `$tasks` (the stored `bg`); `guard` is a jq boolean over `$r` (the stored record or `null`) and `$at`, and nothing is written unless it holds; `bg` is a JSON array for the new `bg`, `null` keeps the stored one; `bg-expr`, for an agent whose payloads name one task at a time, is a jq expression for the new `bg` over `$tasks`, `$bg` and `$at`, and takes the place of `bg` (an argument that starts with `-` is the first option, not a bg-expr). While the new `bg` names work, `done` is written as `running`. `--arg name value` and `--argjson name value` name the adapter's own variables for its expressions; nothing else is passed on to jq. |
| `clear_record [true]` | removes the session's record; with `true` one with tasks in `bg` stays. |
| `$payload`, `$US` | the hook payload as it came, and the unit separator for splitting jq output. |

The core owns the record (`agent`, `state`, `at`, `pid`, `ws`, `win`,
`open`, `bg`), the fast path, the window, the pruning and the sound; an
adapter gets all of that by calling `write_state`. Of the core's jq names
an adapter's expressions read five: `$open`, `$at`, `$bg`, `$tasks` and `$r`. Its own
variables go under any other name, and the core checks that: a variable
named like one of the core's (`CORE_NAMES`: `$key $sid $legacy $agent $st
$bg $at $pid $since $wss $wins $dead $r $open $o $c $home $tasks $b $k $child`)
is refused, so
an adapter's author need not know the list.

**What keeps the seam safe.**

- The agent's name is taken from the rows of `lib/agents/registry` that
  pass every check, and the adapter's path is built from that row's name,
  never from the argument, and
  under the plugin folder the helper itself lies in: a symlink to the helper
  is resolved first, so a file next to the symlink or in the working
  directory is never sourced. An unknown name writes one log line and
  nothing else; the log keeps its 64 KB limit on that path too.
- A session id is `[A-Za-z0-9._-]`, 1 to 128 characters, before it becomes a
  key or enters the log; anything else is one log line that does not hold
  it. `clear --sid` takes `<listed agent>:<valid id>` or a bare valid id.
  The event's name and the subcommand reach the log as their first 32
  bytes, with every other character replaced by `?`.
- Payload values stay data: they reach jq as `--arg` values, never as part
  of an expression, a path or a command line. The expressions an
  adapter hands to `write_state` are its own constant text.
- `write_state` passes on to jq only `--arg name value` and `--argjson name
  value`, under names the core's programs do not use. Any other jq option
  (one that reads a file, say), a name of the core's (`$key` would move the
  record to an id that was never checked) or an option cut short is one log
  line and no record (`tests/helper.sh` case 21i).
- An adapter has no file, no lock, no `eval`, no `source`, no redirection
  but `2>/dev/null` and no background process. `tests/helper.sh` case 21f
  checks every file in `lib/agents/` for that.

**Adding an adapter** touches no shared file: one registry row, its files,
its tests.

1. A row in `lib/agents/registry` (see "The registry" below).
2. `lib/agents/<name>.sh`: `agent_read`, `agent_event`, and the optional
   declarations of the contract.
3. `lib/agents/<name>.install.sh`: `LABEL`, `DECIDING`, `DECIDING_NEEDED`
   and, when needed, `install_check`, `install_question`, `install_note`,
   `install_declined`, `uninstall_note`.
4. The wiring: `hooks/<name>-hooks.json` (shapes `events`,
   `events-inplace`, `key`), `hooks/<name>-hooks.yaml` (`yaml`) or
   `hooks/<name>/<file>` (`file`); every command calls
   `omarchy-agent-alert --agent <name> <state>`. Retired forms go under the
   name in `hooks/retired-commands.json`; a yaml wiring's current block as
   the agent's own writers lay it out goes, verbatim, under the name in its
   `current-layouts`.
5. `docs/agents/<name>.md`: the row, the events and the rules.
6. Tests: `tests/adapters.sh` checks every row by itself; payloads under
   `tests/fixtures/<name>/`; `tests/<name>.sh` for the agent's own rules,
   which `tests/run-headless.sh` runs when it exists. Case 21f covers the
   new files by themselves.

### The registry

`lib/agents/registry` lists the agents, one row each, eight columns
separated by spaces. `#` starts a comment and `-` is an empty cell. It is
read as text, never sourced. The installer and the tests read it through
`lib/registry.sh`, which checks every cell: a row whose cells do not all
match is ignored and named by its line, and so is a later row with a name
or a process name an earlier row already has (`tests/adapters.sh` fails on
any such row in the shipped file). The helper reads it on every call in one
pass of `read` and checks, as `lib/registry.sh` does, the columns it uses:
eight columns, the name (a path, a record key and the log are built from
it) and the process names, each against its pattern and against the rows
before it. Shape, detect, home, env, file and flags it does not check.

| Column | What | Pattern |
|---|---|---|
| name | the agent, `--agent <name>`, and the name of its files | `[a-z][a-z0-9]{0,15}` |
| shape | how its hooks file is merged: `events` (a `hooks` object of event lists, Claude Code's), `events-inplace` (one group per event appended, others left in place, Codex's), `key` (one top-level `ai-dots` key), `yaml` (one verbatim block), `file` (a file of our own) | one of the five |
| detect | programs on `PATH` that mean the agent is installed; `-`: always wired | comma list, items 1-64 characters, none starting with `-` |
| comm | the agent's process names (`/proc/<pid>/comm`) | comma list of `[A-Za-z0-9._-]{1,15}` |
| home | the folder of its hooks file | `~/` and `[A-Za-z0-9._/-]`, no `..` |
| env | a variable that names the home instead, or `-` | `[A-Z_][A-Z0-9_]*` |
| file | the hooks file under the home | relative, no `..`, not ending in `/` |
| flags | `rm-empty`: the uninstaller removes a file left without hooks | `-` or `rm-empty` |

The nearest ancestor of the hook whose comm a row names decides the agent: a
record is written only when that is the agent of `--agent` (Claude Code
under a version-named comm is told by its argv0, `AGENT_ARGV0`). A hook
without such an ancestor writes nothing and logs `no <agent> process above
the hook`; a clear needs none.

Each agent's rules: [docs/agents/](agents/).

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
