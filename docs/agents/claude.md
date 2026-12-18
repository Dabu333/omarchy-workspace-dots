# Claude Code

Registry row: `claude events - claude,claude.exe ~/.claude - settings.json -`
(`lib/agents/registry`; the columns: [design.md](../design.md), "The registry").
Adapter `lib/agents/claude.sh`, install file `lib/agents/claude.install.sh`,
wiring `hooks/claude-hooks.json`, tests `tests/helper.sh`, `tests/replay.sh`
(its traces are `tests/fixtures/*.jsonl`) and the real-bar suites of
[tests.md](../tests.md).

Claude Code is wired always (detect `-`): an older or missing `claude` gives
a warning, not a skip. A Claude Code whose process runs under a version
number (a launcher that execs `~/.local/share/claude/versions/<version>`)
is told by its argv0 (`AGENT_ARGV0` in the adapter).

## Rules

The rules of the adapter are those of [design.md](../design.md) from "Design
rules that keep it from being annoying" on: Claude Code was the first agent,
and the core's record (`open`, `bg`) was shaped by it.

## Hooks — `~/.claude/settings.json`

Ten events, all calling the helper (see `hooks/claude-hooks.json`; every
command is wrapped as `[ -x …helper ] && …helper <state> || true` with a 10 s
timeout; `…helper` is `~/.config/omarchy/plugins/dabu333.workspace-dots/bin/omarchy-agent-alert`). For one tool call Claude Code runs them in this order:
`PreToolUse` → permission rules → `PermissionRequest` → dialog (plus a
`Notification` 6 s later if you have not answered) → on approval: the tool
runs → `PostToolUse` or `PostToolUseFailure`. On a deny nothing else fires.

| Event | Call | Why |
|---|---|---|
| `UserPromptSubmit` | `running` | you sent a prompt: every open prompt closes (after a plain deny or Esc this is what turns yellow back to white). A prompt Claude Code submits by itself — a background task reporting back (`<task-notification>…`), a message from another session — is not you: it closes only the prompts of the tasks it names, which have stopped |
| `PreToolUse` (all tools) | `running` | a tool is about to run. It fires **before** the permission dialog, so it is **not** an approval signal. `AskUserQuestion` / `ExitPlanMode` → `input` instead (Claude is asking you). While a prompt is open, a `PreToolUse` from the thread or agent that asked, within 2 s of its prompt, is a sibling of the same batch and leaves it open; a later one means that dialog was resolved (a deny fires no hook) → the prompt closes. Tools of anyone else leave it open |
| `PostToolUse` | `running` | the tool finished. When the thread or agent that called it has a prompt open with this tool's fingerprint, or one without, this is the **approval signal**: that prompt closes (white once none is open) |
| `PostToolUseFailure` | `running` | same, for an approved tool that then failed |
| `PermissionRequest` | `input` | the permission dialog is about to open: the immediate yellow. Adds the prompt to `open`, with the tool fingerprint and who asked (no stdout → normal prompting continues) |
| `Notification` (matcher `permission_prompt\|agent_needs_input\|elicitation_dialog\|elicitation_url_dialog\|idle_prompt`) | `input` | the 6 s-late backup for prompts (it opens one only when none is open) and the only signal for elicitation dialogs; `idle_prompt` (60 s of silence) closes Claude's own prompt and turns a white/yellow record **green**, because Esc and a plain deny end a turn without `Stop` (an agent's prompt stays open); it is ignored while background tasks run (`bg` non-empty), since Claude Code sends it 60 s after `Stop` even then. Every notification is ignored when the record changed less than 2 s ago (late news about a prompt that was just answered) |
| `Stop` | `done` | turn finished (ignored with `stop_hook_active`, the auto-compact boundary). Its `background_tasks` lists the subagents and background shells still running; while any runs the helper writes `running` instead and keeps their ids in `bg`. Each that ends on its own, and an agent you stop from `/tasks`, hands a turn back to Claude, and that turn's `Stop` brings the new list. Claude's own prompts end with its turn; a background agent's prompt stays open while the list names that agent |
| `StopFailure` | `error` | turn failed |
| `PostCompact` | `running` | after an **auto**-compact the agent carries on; the helper reads `trigger` and turns a **manual** `/compact` into `clear` |
| `SessionEnd` | `clear` | session gone — `/exit`, and closing the terminal (SIGHUP) |

Every prompt has an owner: Claude's main thread, or the background subagent
whose `agent_id` its `PermissionRequest` carries. Only the owner's own events
close it — or its hand-back, a `Stop` that no longer lists it running, a
prompt you type; events of anyone else never do. Claude Code shows a
main-thread dialog before an agent's that is already open, so prompts are not
answered in the order they opened, and the dot stays yellow until the last
one is answered.

Claude Code's own agents are nobody's work. Right after a turn's `Stop` it
forks the conversation to suggest your next prompt (the grey text in the
input box). That fork's payloads carry an `agent_id` but no `agent_type` (a
subagent's carry both), and every tool it tries is denied, so only its
`PreToolUse` fires. Tool events of such an agent act only on a white or
yellow record, never on a green, red or acknowledged one.

The installer takes every hook of ours out and appends the current set, so
re-running it after an upgrade never leaves a stale wiring behind. A hook is
ours when its command equals one this plugin writes (`hooks/claude-hooks.json`)
or an older release wrote (`hooks/retired-commands.json`); a hook of yours
that mentions or wraps the helper is yours and stays, as do all others. It writes
through a symlinked `settings.json` onto the real file (mode 600). The state
file it only creates when missing; it never resets it. By hand:
`jq --slurpfile h hooks/claude-hooks.json '.hooks = $h[0]' ~/.claude/settings.json`
(only if you have no other hooks).
