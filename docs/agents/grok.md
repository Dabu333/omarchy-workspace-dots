# Grok Build

Registry row: `grok file grok grok ~/.grok - hooks/ai-dots.json -`
(`lib/agents/registry`; the columns: [design.md](../design.md), "The registry").
Adapter `lib/agents/grok.sh`, install file `lib/agents/grok.install.sh`,
wiring `hooks/grok/hooks/ai-dots.json`, tests `tests/grok.sh` and the Grok
fixtures in `tests/fixtures/grok/`.

## Rules

`lib/agents/grok.sh`, wired by `hooks/grok/hooks/ai-dots.json` (seven
events; the table is under "Hooks" below). The rules come from two captures
of Grok Build 2.0.21 (`tests/fixtures/grok/`); the adapter's header states
every one.

- **The payload.** The event is `hook_event_name` (`UserPromptSubmit`);
  Grok's own `hookEventName` holds the snake_case form
  (`user_prompt_submit`) and is not read. The session is `session_id`.
- **Prompts.** A permission prompt fires `Notification` with
  `notification_type` `permission_prompt`, right after the tool's
  `PreToolUse`. An allow fires no event of its own: the tool's
  `PostToolUse` closes the prompt. A deny fires `PermissionDenied`, then
  `StopCancelled` with reason `permission_rejected` and no `Stop`: the turn
  is over. Other notification types light nothing.
- **Turn end.** `Stop` with reason `end_turn` is done. On exit Grok fires a
  second `Stop`, reason `shutdown`, at the same time as `SessionEnd`; in
  which order they take effect is not fixed, so it writes nothing (it would
  bring the record back after the clear).
- **Cancel.** Ctrl+C fires `StopCancelled` with reason `user_interrupt` and
  no `Stop`. `StopCancelled` of any reason clears the record without a
  sound: the session sits at its prompt, idle.
- **Subagents.** A subagent runs in the same Grok process under a session
  id of its own, and every payload about it carries `subagentType`, the
  parent's `SubagentStart` included. All of them write nothing: a record
  for the subagent would drop the parent's as another session of the
  process. The parent works (white) while it waits for the subagent.
- **Claude Code's hooks inside Grok.** Grok also runs the hooks in
  `~/.claude/settings.json`, ours included. Those calls write nothing: the
  nearest agent process above them is `grok`, not `claude` (the identity
  guard, [design.md](../design.md), "The registry"). `tests/grok.sh` checks
  that. Grok's `[compat.claude] hooks = false` turns that import off.
- **Limits.** An allowed tool that runs long keeps the dot yellow until it
  ends. Questions to you came as plain text in the captures: no event, so
  no yellow. A subagent's permission prompt was not captured; every payload
  about a subagent is dropped, so it would leave the dot white. Grok reports a failed turn as `StopFailure`, which is not
  wired yet (not captured): no red. Grok's sandbox profiles `workspace`,
  `read-only` and `strict` allow writes only in the working folder,
  `~/.grok` and temp: under them the helper cannot write its state file,
  and the session shows no dot. A Grok started under another name than
  `grok` (`gork`, `agent`) is not recognised.

## Hooks — `~/.grok/hooks/ai-dots.json`

Only when `grok` is on your `PATH` (the row's detect). A file of our own:
Grok loads every `*.json` in `~/.grok/hooks/` without a trust step and does
not rewrite it. Seven events, all calling the helper as
`…helper --agent grok <state>` in the same `[ -x …helper ] && … || true`
form as the other agents, with a 10 s timeout, 3 s for `SessionEnd` (Grok's
default there is 1.5 s).

| Event | Call | Why |
|---|---|---|
| `UserPromptSubmit` | `running` | you sent a prompt |
| `PreToolUse` | `running` | a tool is about to run |
| `PostToolUse` | `running` | the tool finished: closes an allowed prompt |
| `Notification` | `input` | `permission_prompt` only: the yellow |
| `Stop` | `done` | `end_turn` only: the turn is over |
| `StopCancelled` | `clear` | Ctrl+C or a denied prompt: idle, no sound |
| `SessionEnd` | `clear` | session gone |

The installer writes the file (mode 600) when it is missing or holds a
current or retired version of ours, and leaves a file of that name with
other content exactly as it is. `uninstall.sh` removes the file when it is
ours. By hand: `mkdir -p ~/.grok/hooks && cp hooks/grok/hooks/ai-dots.json
~/.grok/hooks/`.
