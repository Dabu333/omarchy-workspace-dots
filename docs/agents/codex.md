# Codex

Registry row: `codex events-inplace codex codex,codex-x86_64-un,codex-aarch64-u ~/.codex CODEX_HOME hooks.json rm-empty`
(`lib/agents/registry`; the columns: [design.md](../design.md), "The registry").
Adapter `lib/agents/codex.sh`, install file `lib/agents/codex.install.sh`,
wiring `hooks/codex-hooks.json`, tests `tests/codex.sh` and the Codex fixtures
in `tests/fixtures/codex/`.

## Rules

`lib/agents/codex.sh`, wired by `hooks/codex-hooks.json` (nine events; the
table is under "Hooks" below). The rules come from
a capture of Codex 0.175.0 (`tests/fixtures/codex/`) and from its source at
that tag; the adapter's header states every one.

- **Who works is in `bg`.** A Codex payload names one thread, and no `Stop`
  lists what still runs. So the record's `bg` holds who is at work: `""`
  while the main thread's turn is on, and the id of every running subagent.
  Each event adds or removes its own thread (the `bg-expr`), and the core
  writes `done` as `running` while the list names anyone: the dot turns
  green when the last of them has stopped, whichever that is.
- **Prompts.** `PermissionRequest` opens an approval prompt for its thread,
  stored with the call's fingerprint: `sha1(tool_name, tool_input)` without
  the `description` Codex adds to `tool_input` in that event only. It closes
  with the thread's `PostToolUse` of that fingerprint, with the thread's
  next `PreToolUse` 2 s or more after it (a decline that lets the turn go on
  fires no hook; a younger prompt is a sibling's of the same batch), with
  your next prompt, and with the end of the thread's turn. The main thread's
  `request_user_input` is a question: yellow from its `PreToolUse` until
  the main thread's next event.
- **Interrupt.** Esc fires `Interrupt` for the main thread only and stops no
  subagent. The main thread's prompts close; the dot is green once no
  subagent is listed.
- **Limits.** Outside plan mode Codex refuses `request_user_input` after its
  `PreToolUse`, and no payload says which mode is on: the dot is yellow
  until the thread's next event. Codex reports no failed turn, so a Codex
  session never shows red. A subagent that fails, is interrupted or is
  closed fires no `SubagentStop`: it stays listed, and the dot white, until
  your next prompt, which starts the list afresh; a subagent still at work
  then is listed again by its next tool event.
- **Codex's review, and why the wiring is frozen.** Codex runs a hook only
  after you have confirmed it in Codex's own review, and remembers the
  review as a hash over the entry: event, matcher, command, timeout, async
  flag, status message. The installer writes `hooks.json` and nothing else:
  no trust record, no flag that skips the review. A change to one of the
  nine entries would make every user review that hook again, so
  `tests/codex.sh` holds their hashes, computed as Codex 0.175.0 computes
  them, and fails when one moves.


## Hooks — `~/.codex/hooks.json`

Only when `codex` is on your `PATH` (the row's detect). Nine events, all
calling the helper as `…helper --agent codex <state>` (see `hooks/codex-hooks.json`; the same
`[ -x …helper ] && … || true` wrapper, a 10 s timeout, 3 s for `Interrupt`
and `SessionEnd`, to which Codex gives no more). The rules behind the table:
"Rules" above.

| Event | Call | Why |
|---|---|---|
| `UserPromptSubmit` | `running` | you sent a prompt: every open prompt closes, and only the main thread counts as working |
| `PreToolUse` | `running` | a tool is about to run, so its thread works. Closes that thread's question and its approval prompts that are 2 s old or older (a decline that lets the turn go on fires no hook). The main thread's `request_user_input` → `input` instead (Codex is asking you) |
| `PostToolUse` | `running` | the tool finished: closes that thread's question and its approval prompt for this call |
| `SubagentStart` | `running` | a subagent works |
| `PermissionRequest` | `input` | the approval dialog is about to open: the immediate yellow |
| `Stop` | `done` | the main thread's turn is over: green once no subagent works, white until then |
| `SubagentStop` | `done` | that subagent has stopped: green when it was the last one at work |
| `Interrupt` | `done` | Esc: as `Stop`. It stops no subagent |
| `SessionEnd` | `clear` | session gone |

**Codex's review.** Codex runs a hook only after you have confirmed it. At
its next start Codex asks you to review the new hooks (later: `/hooks`
inside Codex); ours are the nine entries titled
`ai_dots: update the workspace dot`. Until you confirm them, Codex sessions
show no dot. The installer cannot do this for you and does not try: it
writes no trust record and uses no flag that skips the review. The nine
entries stay byte for byte the same from release to release
(`tests/codex.sh` checks their hashes), so an update asks for no new review.

The installer appends one group of ours to the end of each event's list,
only where that exact group is not there yet, and takes out entries of ours
elsewhere (ours: a command equal to one in `hooks/codex-hooks.json`); your
own hooks, a wrapper of the helper included, keep their places and their text. The file gets mode
600, and a backup `<file>.ai-dots.bak.<epoch>` when an existing file changes.
For this file and for `settings.json` alike, the backup comes first: when it
cannot be written, `install.sh` and `uninstall.sh` end with an error and
leave the file exactly as it is.
`uninstall.sh` removes exactly our entries, removes the file after a backup
when nothing else is left in it, and leaves what Codex noted about its review in
`config.toml` alone. By hand:
`jq '{hooks: .}' hooks/codex-hooks.json > ~/.codex/hooks.json`
(only if you have no `hooks.json`).
