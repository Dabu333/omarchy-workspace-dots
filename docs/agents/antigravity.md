# Antigravity

Registry row: `antigravity key agy,antigravity agy,antigravity ~/.gemini/config - hooks.json rm-empty`
(`lib/agents/registry`; the columns: [design.md](../design.md), "The registry").
Adapter `lib/agents/antigravity.sh`, install file
`lib/agents/antigravity.install.sh`, wiring `hooks/antigravity-hooks.json`,
tests `tests/antigravity.sh` and the fixtures in `tests/fixtures/antigravity/`.

This is the Antigravity CLI (`agy`, also installed as `antigravity`), a
terminal agent. Both names are process names of the row: a hook belongs to
Antigravity when the nearest agent process above it is one of them.

## Rules

`lib/agents/antigravity.sh`, wired by `hooks/antigravity-hooks.json` (two
events; the table is under "Hooks" below). The rules come from a capture of
Antigravity CLI 1.5.32 (`tests/fixtures/antigravity/`); the adapter's header
states every one.

- **One record per conversation tree.** The record's key is the payload's
  `rootConversationId`. A sub-agent runs in a conversation of its own
  (`conversationId` differs from `rootConversationId`) and fires the same
  events as its parent; its events go to the parent's record and never
  create one.
- **Running** from `PreInvocation`, which fires before every model call.
  `PreToolUse` and `PostToolUse` would mean running too; they are not wired
  (see "Hooks").
- **Done** only from a `Stop` of the root conversation with `fullyIdle:
  true`. The root fires `Stop` with `fullyIdle: false` while a sub-agent or a
  background command still runs, and a second `Stop` with `fullyIdle: true`
  when that work has ended. A sub-agent's own `Stop` says `fullyIdle: true`
  while its parent works on. Both of those leave the dot white.
- **Limits.**
  - Esc fires no event: no `Stop`, no `PostInvocation` (one observation). A
    cancelled turn stays white until your next prompt ends, or until the
    record is pruned.
  - No event fires for a permission prompt or a question: an Antigravity
    session never shows yellow.
  - No event ends a session: the record goes when its process has gone (the
    core's pruning).
  - A failed turn (`terminationReason: "ERROR"`) was not captured: an
    Antigravity session never shows red; such a turn ends green.
  - A CLI older than 1.5.22 sends no `rootConversationId`: its hooks write
    nothing. The installer warns about such a version.

## Hooks — `~/.gemini/config/hooks.json`

Only when `agy` or `antigravity` is on your `PATH` (the row's detect). Our
hooks are the value of one top-level key, `"ai-dots"`; every other key of
the file is yours and stays as it is. Both call the helper as
`…helper --agent antigravity <state>` (see `hooks/antigravity-hooks.json`;
the same `[ -x …helper ] && … || true` wrapper as the other agents, a 10 s
timeout). Hooks in your own `hooks.json` run without a trust step.

| Event | Call | Why |
|---|---|---|
| `PreInvocation` | `running` | a model call starts |
| `Stop` | `done` | the run loop ended: green when it is the root's and nothing works on (`fullyIdle: true`) |

Not wired: `SessionStart` (Antigravity's `/hooks` screen does not list it and
sets it to `null` when it saves the file; `PreInvocation` comes right after
it), `PreToolUse` (it can decide a tool call, and the next `PreInvocation`
marks the same work), `PostToolUse` and `PostInvocation` (they add a hook
call per tool or model call and change no colour).

**The `/hooks` screen.** It lists our two entries as `[ai-dots] …` and lets
you switch them off and on. Saving rewrites the whole file: other indent and
key order, `"enabled"` dropped, `"SessionStart": null` added. The installer
and the uninstaller still take such a value as ours: they compare after
dropping every `enabled` key and every event whose value is `null`. A value
under `"ai-dots"` that is not ours, or a file that is no JSON object, is left
exactly as it is, with a warning.

`install.sh` adds the key (mode 600; a backup `<file>.ai-dots.bak.<epoch>` when an
existing file changes) and leaves an equal one as it is. `uninstall.sh`
removes the key, and removes the file after a backup when nothing else is
left in it. By hand: `jq '{"ai-dots": .}' hooks/antigravity-hooks.json >
~/.gemini/config/hooks.json` (only if you have no `hooks.json`).
