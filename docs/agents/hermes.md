# Hermes

Registry row: `hermes yaml hermes hermes ~/.hermes - config.yaml -`
(`lib/agents/registry`; the columns: [design.md](../design.md), "The registry").
Adapter `lib/agents/hermes.sh`, install file `lib/agents/hermes.install.sh`,
wiring `hooks/hermes-hooks.yaml`, tests `tests/hermes.sh` and the Hermes
fixtures in `tests/fixtures/hermes/`.

## Hooks

Hermes Agent runs shell commands as hooks from a `hooks:` key in its
`config.yaml` (the default profile's, `~/.hermes/config.yaml`). Each command
gets a JSON payload on stdin: `hook_event_name`, `session_id`, `tool_name`,
`tool_input`, `cwd` and `extra`, which holds the event's own fields. Hermes
starts the command without a shell, so the wiring is the helper's path and
its arguments, nothing else.

| Event | Subcommand | What the adapter makes of it |
|---|---|---|
| `on_session_start` | `running` | the main session's turn is on (a subagent's: nothing) |
| `pre_llm_call` | `running` | the same; fires once per turn, before the model is called |
| `post_tool_call` | `running` | running |
| `pre_approval_request` | `input` | an approval prompt opens, unless `surface` is `smart` |
| `post_approval_response` | `running` | the prompt closes, unless `surface` is `smart` |
| `on_session_end` | `done` | the turn is over: done, error when `failed`, cleared when `interrupted` |
| `subagent_start` | `running` | the child goes into `bg` |
| `subagent_stop` | `done` | the child leaves `bg`, its prompts close |
| `on_session_finalize` | `clear` | the record goes |

`pre_tool_call` is not wired: it is the event whose hook can block a tool
call, and `post_tool_call` tells the dot what it needs.

## Rules

`lib/agents/hermes.sh`, from three captures of Hermes Agent v0.21.1
(`tests/fixtures/hermes/`); the adapter's header states every rule.

- **`on_session_end` is per turn.** Despite its name it fires at the end of
  every turn, with `completed`, `failed` and `interrupted`. Ctrl+C gives
  `interrupted: true`; `completed` is `true` beside it when the model was
  answering and `false` when a `clarify` question was open. So
  `interrupted` is tested first: the record goes, without the done sound.
  A subagent's interrupted turn ends that subagent as its `subagent_stop`
  does: it leaves `bg`, its prompts close, and when it was the last one at
  work the dot turns green, with the done sound. `failed` is red; any other
  end is green, with the done sound.
- **Who works is in `bg`.** `""` while the main session's turn is on, and
  the session id of every running subagent. The core writes `done` as
  `running` while the list names anyone: the dot turns green when the last
  of them has stopped.
- **Subagents.** A subagent of `delegate_task` is a session of its own in
  the same process: its events come under its own session id.
  `subagent_start` and `subagent_stop` come under the parent's id and name
  the child (`extra.child_session_id`). The adapter declares
  `AGENT_CHILDREN=bg`, so the core hands a listed child's events to its
  parent's record. A child's `on_session_start`, `pre_llm_call` and
  `on_session_end` carry `platform: subagent` and write nothing, but for an
  interrupted `on_session_end`; its `subagent_stop` ends it. After a batch
  of delegations Hermes starts a new
  turn of the parent by itself: a new white after green is normal.
- **Who may create a record.** Only the main session's `on_session_start`
  and `pre_llm_call` (platform not `subagent`). Every other event, which a
  child can fire, writes only to a record that exists: a child's event
  that arrives before its `subagent_start` or after its `subagent_stop`
  would otherwise make a record of its own and, through the core's rule of
  one record per process, drop its parent's.
- **Approvals.** `pre_approval_request` with `surface` other than `smart`
  is a prompt shown to you: yellow, with the request sound, until the same
  session's `post_approval_response`, the end of its turn, or (for a child)
  its `subagent_stop`. With `surface: smart` Hermes's own model answers in
  under a second: nothing is written.

## Limits

- The installer appends the block only to a `config.yaml` it can read as
  plain top-level `key:` lines in the first column (a list under such a
  key may have its `- ` items in the first column too); a file with a
  `hooks:` key of your own, a byte order mark, a merge key, an indented or
  `{…}` top level, `...` or a second `---` is left as it is, and the
  installer prints what to add by hand: next to your own `hooks:` key, the
  event entries go under that key, never as a second `hooks:` key. Such a
  file that already holds our block (in any of the layouts below) and says
  `hooks` nowhere else (`hooks_auto_accept` does not count) is reported as
  holding the hooks, and left as it is. A file the installer leaves as it
  is and that already holds our block is told so, never to add the block a
  second time.
  A `config.yaml` that is exactly `{}` is one of those files: replace the
  `{}` with the block by hand (the installer does not rewrite text of
  yours to make room for it).

- **A new session id on context compression.** Hermes gives a running
  session a new id when it compresses the context, and no hook marks the
  switch. Which event of the new id comes first was not observed (the one
  `/compress` tried was refused by Hermes). Events of the new id find no
  record and write nothing until the main session's next
  `on_session_start` or `pre_llm_call`, which makes a record and drops the
  old one. Until then the old record shows the turn that was compressed,
  white.
- A subagent that ends without `subagent_stop` and without an interrupted
  `on_session_end` stays listed, and the dot white, until the main
  session's interrupted turn or its
  `on_session_finalize`. The one subagent captured sent one.
- Approvals are matched per session, one at a time: Hermes asks one
  approval at a time in a session. A denied approval was not captured; the
  source names `deny` as one of `post_approval_response`'s choices.
- A `clarify` question does not turn the dot yellow. The only event Hermes
  fires for it is `pre_tool_call`, and in Hermes before v2026.9.21 a hook on
  that event can make Hermes refuse tool calls of sessions that run side by
  side (seen on v0.21.1, which is v2026.9.7; from v2026.9.21 the source no
  longer does it, not measured here).
- **Several sessions at work in one Hermes process** (subagents that
  `delegate_task` runs side by side).
  Hermes runs the hooks of `on_session_start`, `pre_llm_call`,
  `post_tool_call` and `on_session_end` under a watchdog
  (`hermes_cli/plugins_dispatch.py`), and a hook that fires while the same
  hook is still at work for another session is not run: the helper misses
  that event. A missed `on_session_end` leaves the dot white until that
  session's next event. With `plugins.hook_callback_timeout: 0` in
  `config.yaml` Hermes runs its hooks without the watchdog; that setting is
  yours, the installer never writes it.
- `failed: true` was not seen in a capture; the field is in Hermes's
  source and its documentation.
- `pre_llm_call`'s payload holds the conversation so far: the helper reads
  it once per turn, and keeps nothing of it but the fields named above.
  A payload above 64 KB reaches jq through a bash here-string, which bash
  stages in a temp file in `$TMPDIR` (default `/tmp`, mode 400) that it
  unlinks at once: for that moment the conversation lies on disk, readable
  only by you.
- The helper creates its state folder (`~/.local/state/omarchy`) before it
  sets `umask 077`, so the folder gets your usual mode (755 under umask
  022), and its lock is a `flock` on that folder: another user could hold
  the lock and stall every hook for 5 s (the change dropped and logged)
  only if your home lets other users in (a new home is 700 on Omarchy:
  `HOME_MODE 0700` in `/etc/login.defs`).
- Profiles: only the default profile (`~/.hermes`) is wired.

## When Hermes rewrites `config.yaml`

Hermes saves `config.yaml` itself (a model switch, an MCP server added, a
setup step, `hermes migrate xai`, the setup of its holographic memory
plugin), through four YAML serialisers: PyYAML with Hermes's own indenting
dumper, ruamel with Hermes's indents, ruamel with its own
(`hermes_cli/xai_retirement.py`) and PyYAML as it comes
(`plugins/memory/holographic/__init__.py`). All of them fold our long
command lines, two set the entries flush with their event, one sorts the
events: the block keeps its meaning and its consent (the command strings
are the same), but not its text. Together they give it nine layouts and
turn each of them into one of them again (Hermes Agent v0.21.1's own
writers, run on the block; `tests/fixtures/hermes/rewritten-*.yaml`).
ruamel leaves a blank at the end of some lines; four more layouts are those
four without them, as an editor that trims lines saves them
(`*-trimmed.yaml`). Those thirteen are listed verbatim under
`current-layouts.hermes` in `hooks/retired-commands.json`: the current
block in another layout, not a retired one. An install over any of them
says the file already holds the hooks and writes nothing (no question, and
no consent prompts announced: Hermes already has your answers for those
command strings); an uninstall takes the block out. The block is matched
byte for byte, never by reading its meaning, so nothing that differs from
our text by one byte is taken or removed as ours. A layout a later Hermes
writes differently is not known: the installer then sees a `hooks:` key of
yours and adds nothing, the uninstaller says the file holds none of our
hooks, and the `hooks:` key is yours to delete by hand.

A hook whose helper is gone (the plugin removed, the block still there)
does not stop Hermes: it cannot start the command, logs a warning and goes
on (`agent/shell_hooks.py`, a spawn error fails open).

## Consent, and why the wiring is frozen

Hermes runs a shell hook only once you have allowed it: at its next start
in a terminal it asks "Allow this hook to run? [y/N]" once for each pair of
event and command, and keeps the answer in its own allowlist. The TUI, the
desktop app and the gateway never ask; they skip a hook that was not
allowed yet. The installer writes the block into `config.yaml` and nothing
else: no allowlist entry and no switch that skips the question. A change to
a command string would make every user allow that hook again, so
`tests/hermes.sh` holds the nine pairs and fails when one moves.

`uninstall.sh` takes the block out and leaves your answers in Hermes's
allowlist. It prints one `hermes hooks revoke '<command>'` line for each of
the four distinct command strings (`revoke` takes one exact command string
and drops its entries for every event, `hermes_cli/subcommands/hooks.py`);
it runs none of them.

Hermes reads its hooks at start: a session that was running before the
install shows no dot until Hermes is started again.
