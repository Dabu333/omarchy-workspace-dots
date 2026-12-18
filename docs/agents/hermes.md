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
| `pre_tool_call`, for the `clarify` tool alone (`matcher: clarify`) | `input` | a question to you opens |
| `post_tool_call` | `running` | running; the `clarify` tool's closes the question |
| `pre_approval_request` | `input` | an approval prompt opens, unless `surface` is `smart` |
| `post_approval_response` | `running` | the approval prompt closes, unless `surface` is `smart` |
| `on_session_end` | `done` | the turn is over: done, error when `failed`, cleared when `interrupted` |
| `subagent_start` | `running` | the child goes into `bg` |
| `subagent_stop` | `done` | the child leaves `bg`, its prompts close |
| `on_session_finalize` | `clear` | the record goes |

`pre_tool_call` fires before every tool call, and it is the one event whose
shell hook can block the call. It is wired for one reason: Hermes asks you a
question through its `clarify` tool, and no other event comes when the
question opens. Three things keep the entry narrow:

- **`matcher: clarify`.** Hermes starts a tool event's command only for a
  tool whose name the entry's `matcher`, a regex, matches in full
  (`agent/shell_hooks.py`). No other tool call starts the helper. The
  adapter tests the name again: in a block that lost its `matcher`, the
  helper runs before every tool call and writes nothing for any but
  `clarify`.
- **It decides nothing.** The helper prints nothing and exits 0, which gives
  Hermes no directive. A command that cannot be started, or that runs into
  its `timeout`, fails open: `fail_closed` is off unless an entry sets it,
  and `tests/adapters.sh` refuses a wiring that names it.
- **10 s at most.** Hermes itself blocks a tool call whose `pre_tool_call`
  hooks have not returned within its callback cap (30 s, unless
  `plugins.hook_callback_timeout` in your `config.yaml` says otherwise;
  `hermes_cli/plugins_dispatch.py`). Hermes stops our command after the
  entry's 10 s; the helper itself gives up a write after waiting 5 s for
  its lock.

What the entry can still cost is under "Limits": Hermes refuses a tool call
whose `pre_tool_call` fires while the same hook is still at work for another
session of the same Hermes process.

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
- **Questions.** The `clarify` tool's `pre_tool_call` is a question shown to
  you: yellow, with the request sound, until the same session's
  `post_tool_call` of `clarify` or the end of its turn. Captured: an answer
  (`post_tool_call` 18.8 s after the question opened, then the turn goes
  on, white) and Ctrl+C on the open question (`post_tool_call`, then
  `on_session_end` with `interrupted: true`: the record goes).
- **A prompt closes by its kind.** An open prompt is stored with its kind,
  `approval` or `clarify`. `post_approval_response` closes the session's
  approval and leaves its question; `post_tool_call` of `clarify` closes its
  question and leaves its approval; the `post_tool_call` of any other tool
  closes neither.

## Limits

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
- Prompts are matched per session and kind, one of a kind at a time: Hermes
  asks one approval at a time in a session, and runs `clarify` alone, never
  next to another tool of the same batch (`agent/tool_dispatch_helpers.py`).
  A denied approval was not captured; the source names `deny` as one of
  `post_approval_response`'s choices.
- A question nobody answers: from the source, not captured, Hermes goes on
  by itself after 120 s (`clarify.timeout`) and the tool returns as for an
  answer (`hermes_cli/callbacks.py`). A `post_tool_call` that never came
  would leave the dot yellow until the end of that turn.
- A subagent's question: from the source, not captured, Hermes gives a
  delegated subagent no `clarify` tool (`tools/delegate_tool_toolsets.py`).
  The adapter makes no use of that: a subagent's question would reach the
  parent's record like its approval.
- **Several sessions at work in one Hermes process** (subagents that
  `delegate_task` runs side by side).
  Hermes runs the hooks of `on_session_start`, `pre_llm_call`,
  `post_tool_call`, `on_session_end` and `pre_tool_call` under a watchdog
  (`hermes_cli/plugins_dispatch.py`), and a hook that fires while the same
  hook is still at work for another session is not run. For the first
  four the helper misses that event: a missed `on_session_end` leaves the
  dot white until that session's next event. For `pre_tool_call` Hermes
  refuses the tool call instead ("pre_tool_call plugin callback timed out
  or is still running"), whatever the tool: the matcher is tested inside
  the hook. The window is the hook's own run: about half a millisecond for
  a tool the matcher does not name, one helper run (about 20 ms) for
  `clarify`. Measured with Hermes Agent v0.21.1's dispatch code and a
  `pre_tool_call` entry with `matcher: clarify`: three sessions each
  starting a tool every 0.1 s on average had 13 of 1200 calls refused,
  every 1 s none of 180; one session alone, none of 2000. Within one
  session Hermes runs the `pre_tool_call` hooks of a batch one after the
  other (`agent/tool_executor.py`). Not seen in a live session. With
  `plugins.hook_callback_timeout: 0` in `config.yaml` Hermes runs its hooks
  without the watchdog, and the same measurement had none of 16000 calls
  refused; that setting is yours, the installer never writes it.
- The same watchdog with a `plugins.hook_callback_timeout` shorter than one
  helper run (about 20 ms; up to 5 s while the state's lock is busy):
  Hermes refuses the `clarify` call the hook did not return for, and every
  tool call of the next 60 s. The default is 30 s.
- `failed: true` was not seen in a capture; the field is in Hermes's
  source and its documentation.
- `pre_llm_call`'s payload holds the conversation so far: the helper reads
  it once per turn, and keeps nothing of it but the fields named above.
- Profiles: only the default profile (`~/.hermes`) is wired.

## When Hermes rewrites `config.yaml`

Hermes saves `config.yaml` itself (a model switch, an MCP server added, a
setup step, `hermes migrate xai`, the setup of its holographic memory
plugin), through four YAML serialisers: PyYAML with Hermes's own indenting
dumper, ruamel with Hermes's indents, ruamel with its own
(`hermes_cli/xai_retirement.py`) and PyYAML as it comes
(`plugins/memory/holographic/__init__.py`). All of them fold our long
command lines, two set the entries flush with their event, one sorts the
events: the block keeps its meaning, the `matcher` line included, and its
consent (the command strings are the same), but not its text. Together
they give it nine layouts and turn each of them into one of them again
(Hermes Agent v0.21.1's own writers, run on the block;
`tests/fixtures/hermes/rewritten-*.yaml`). ruamel leaves a blank at the end
of some lines; four more layouts are those four without them, as an editor
that trims lines saves them (`*-trimmed.yaml`).
Those thirteen are listed under `hermes` in `hooks/retired-commands.json`, so
the installer and the uninstaller know the rewritten block as ours: an
install puts the current block at the end in its place, an uninstall takes
it out. A layout a later Hermes writes differently is not known: the
uninstaller then says the file holds none of our hooks, and the `hooks:`
key is yours to delete by hand.

A hook whose helper is gone (the plugin removed, the block still there)
does not stop Hermes: it cannot start the command, logs a warning and goes
on (`agent/shell_hooks.py`, a spawn error fails open).

## Consent, and why the wiring is frozen

Hermes runs a shell hook only once you have allowed it: at its next start
in a terminal it asks "Allow this hook to run? [y/N]" once for each pair of
event and command (an entry's `matcher` is no part of the pair), and keeps
the answer in its own allowlist. The TUI, the
desktop app and the gateway never ask; they skip a hook that was not
allowed yet. The installer writes the block into `config.yaml` and nothing
else: no allowlist entry and no switch that skips the question. A change to
a command string would make every user allow that hook again, so
`tests/hermes.sh` holds the ten pairs and fails when one moves.

Hermes reads its hooks at start: a session that was running before the
install shows no dot until Hermes is started again.
