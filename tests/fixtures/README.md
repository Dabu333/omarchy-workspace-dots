# Fixtures: real hook traces, replayed in seconds

Hook traces of real interactive Claude Code sessions, captured on 2026-10-01 with Claude Code
2.1.284 (sonnet) while diagnosing three bugs (fix 1, 2, 3 below) and
the "white after green" bug. `tests/replay.sh` replays them through the helper
and checks four invariants after every event: it is the end-to-end regression check of those
four fixes. `tests/capture.sh` records new traces. Both were built as a diagnosis kit outside
git and moved here on 2026-10-01. Nothing here is part of the shipped feature: `install.sh`
installs none of it.

## Files

| File | What it is |
|---|---|
| `tests/capture.sh <ask\|plan\|bg\|bg-permission\|bg-kill\|bg-deny\|bg-two-dialogs\|bg-clear>` | Drives one real interactive Claude Code session through a scenario and records every hook payload, every keystroke it sends and every change of the helper's record. The slow, real check. `WSDOTS_SETTINGS` (a JSON object) is merged into the generated settings, e.g. `'{"promptSuggestionEnabled": false}'` |
| `tests/replay.sh [trace.jsonl]` | Replays a trace through the helper and checks invariants A/B/C/D/E. Deterministic, 0.4–5 s per trace (load 3.9). The tight loop. Without an argument: every trace in `tests/fixtures/`, one `ok:` line each, stopping at the first that breaks an invariant |
| `tests/fixtures/*.jsonl` | Traces captured on 2026-10-01 with Claude Code 2.1.284 (sonnet). One line per hook event: `{"t_ns": <epoch ns>, "payload": <hook input>}`; since fix 3 also one per keystroke: `{"t_ns", "key": "enter"\|"esc"…}` |

## Invariants (replay.sh)

- **A — no stale yellow:** no prompt is pending → the record is not `input`.
- **B — no false "finished":** a subagent runs (`SubagentStart` with an `agent_type`, no
  `SubagentStop` and no `<task-notification>` naming its id yet) → the record is neither `done`
  nor gone. An agent stopped from `/tasks` ends only by that notification. This encodes the
  owner's decision: a running subagent keeps the dot on running. Background shells count as work too, but B
  does not track them: a shell stopped from `/tasks` fires no hook, so a trace cannot show when
  it ends. `tests/helper.sh` §9b covers shells.
- **C — no lost yellow:** a prompt is pending → the record is `input`.
- **D — no false white** (added by the "white after green" ticket): nothing runs → the record
  is not `running`. Nothing runs from a `Stop` that lists no running background task (or a
  `StopFailure`, or `idle_prompt`) until the next `UserPromptSubmit` or main-thread tool event,
  while no subagent runs (as in B) and no prompt is pending. Claude Code's own agents (an
  `agent_id`, no `agent_type`: the prompt suggestion) are not work. After an Esc that ended the
  main turn, D waits for `idle_prompt`, as the helper must.
- **E — one record per process** (added with the stuck-white-dot fix, v1.4.0): every event of a trace comes from one
  claude process (the helper sees it as `AGENT_ALERT_AGENT_PID`), and a process is in one
  session at a time, so the state never holds two records. Where the event's session id has no
  record, A–D read the process's one record: right after `/clear` the dot still shows the old
  id's record.

`SessionEnd` ends every prompt. With `reason: "clear"` the running background agents carry over
into the new session id and keep working (`clear-with-bg.jsonl`); any other reason ends them.

A prompt is pending from `PermissionRequest(tool T, agent X)` until X's
`PostToolUse`/`PostToolUseFailure` of T, X's `SubagentStop`, a hand-back naming X, or (main
thread only) a prompt the owner typed. A main-thread `PreToolUse` of AskUserQuestion/ExitPlanMode
is pending until the `PostToolUse` with the same `tool_use_id`. A deny fires no hook: an Esc line
in the trace denies the dialog on screen (the oldest main-thread prompt, else the oldest
pending one). No hook can show that until X's next `PreToolUse` or `SubagentStop` (main thread: a
typed prompt, `Stop`, `idle_prompt`); A is not checked in between. Traces without key lines
(all fixtures before fix 3 except `bg-deny.jsonl`, where the Esc was added from the capture's
timestamp) contain no deny.

## Fixtures and their verdicts

| Fixture | Scenario | before the fixes | fix 1 | fix 2 | fix 3 | white-after-green fix |
|---|---|---|---|---|---|---|
| `ask.jsonl` | AskUserQuestion answered | RED A 3 s | GREEN | GREEN | GREEN | GREEN |
| `plan.jsonl` | plan mode, ExitPlanMode approved | GREEN | GREEN | GREEN | GREEN | GREEN |
| `bg-one-agent.jsonl` | one background agent, short | RED B < 1 s | same | GREEN | GREEN | GREEN |
| `bg-two-agents.jsonl` | A short, B ~90 s after the main turn ended | RED B 11 s | same | GREEN | GREEN | GREEN |
| `bg-kill.jsonl` | `capture.sh bg-kill`: shell ends on its own; shell, then agent stopped from `/tasks` | RED B < 1 s | same | GREEN | GREEN | GREEN |
| `bg-kill-tmux.jsonl` | the same by hand in tmux; the stopped shell stays in `bg` 141 s until the next prompt; the prompt suggestion runs Bash `true` (a shell still listed: no D) | RED B 1 s | same | GREEN | GREEN | GREEN |
| `bg-monitor-permission.jsonl` | B asked to use Monitor; dialog open ~298 s | RED A 1 s, B 3 s, C 5 s | same | RED A 1 s, C 5 s | GREEN | GREEN |
| `bg-permission-lost-yellow.jsonl` | B asks to `touch`, A hands back meanwhile | RED B 3 s, C 9 s | same | RED C 9 s | GREEN | GREEN |
| `bg-permission-stuck-yellow.jsonl` | same scenario, second run; the prompt suggestion runs `ls` after the last `Stop` | RED A 32 s, B 2 s, C 4 s, D 1 s | same | RED A 32 s, C 4 s, D 1 s | RED D 1 s | GREEN |
| `bg-deny.jsonl` | `capture.sh bg-deny`: B's `touch` denied with Esc, B carries on with 2 × `sleep 8` | RED A 20 s, B 1 s | same | RED A 20 s | GREEN | GREEN |
| `bg-two-dialogs.jsonl` | `capture.sh bg-two-dialogs` phases 1–2: an agent's and a main-thread dialog open at once, both orders | RED B 3 s, C 5 s | same | RED C 5 s | GREEN | GREEN |
| `bg-two-dialogs-2.jsonl` | the same, second run, plus phase 3: two agents' dialogs | RED B 6 s, C 8 s | same | RED C 8 s | GREEN | GREEN |
| `bg-deny-2.jsonl` | `capture.sh bg-deny` with the fix 3 helper (Esc recorded by the capture); the prompt suggestion runs `ls` 1.7 s after the last `Stop` | RED A 18 s, B < 1 s, D 3 s | same | RED A 18 s, D 3 s | RED D 3 s | GREEN |
| `bg-deny-nosuggest.jsonl` | `capture.sh bg-deny` with `WSDOTS_SETTINGS='{"promptSuggestionEnabled": false}'`: no prompt-suggestion fork at all | RED A 19 s, B < 1 s | same | RED A 19 s | GREEN | GREEN |

Since the white-after-green fix every fixture replays GREEN, D included. D was added after the older columns had
been filled; every column was replayed again with today's `replay.sh` (A, B and C unchanged) and
each commit's helper, and the `bg-deny-2.jsonl` cells of the older commits were filled in then.
When the kit moved into `tests/`, all 70 cells were replayed again (each commit's helper and
wiring) and compared by script: the "before the fixes" cells of `bg-kill.jsonl` and `bg-kill-tmux.jsonl`
were filled in, and the B < 1 s of `bg-deny-2.jsonl` and `bg-deny-nosuggest.jsonl` before the fixes
and under fix 1 was added (their first `Stop` writes `done` while B runs; the summary line rounds
it to `B=0`).

### Added for the stuck-white-dot fix (2026-12-03, Claude Code 2.1.336, sonnet)

| Fixture | Scenario | v1.3.0 | stuck-white-dot fix (v1.4.0) |
|---|---|---|---|
| `clear-with-bg.jsonl` | `capture.sh bg-clear`: one background agent (5 × `sleep 8`), `/clear` while it runs; `SessionEnd` fires with `reason: "clear"`, the agent's later events carry the new session id | RED B 6 s | GREEN |
| `clear-with-bg-lost-end.jsonl` | the same trace without the `/clear` `SessionEnd` line: a lost write (lock busy, hook killed), as seen live on 2026-12-03 with 9 agents | RED E 45 s | GREEN |

## Usage

From the checkout:

```bash
tests/replay.sh                                       # every trace, ~25 s
tests/replay.sh tests/fixtures/ask.jsonl              # one trace, full timeline
for f in tests/fixtures/*.jsonl; do QUIET=1 tests/replay.sh "$f" | tail -2; done   # one verdict column
tests/capture.sh ask                                  # real session, ~20 s (bg, bg-kill: ~2 min)
tests/replay.sh "$XDG_RUNTIME_DIR/wsdots-diag/ask/payloads.jsonl"
```

As in every script under `tests/`, the helper under test is the checkout's;
`WSDOTS_HELPER=~/.config/omarchy/plugins/dabu333.workspace-dots/bin/omarchy-agent-alert` in front of a command tests the installed one. For an
older commit's column: `git show <commit>:bin/omarchy-agent-alert >/tmp/h && chmod +x /tmp/h`,
then `WSDOTS_HELPER=/tmp/h` in front of the loop, and that commit's `hooks/claude-hooks.json`
as `WSDOTS_WIRING`.

- **replay.sh** runs the helper under test (`WSDOTS_HELPER`, default: the checkout's). The helper's `AGENT_ALERT_NOW` seam hands it each event's own capture second as `NOW`, so
  freshness and the 60-s `idle_prompt` gap behave as they did live, without sleeping. The window
  resolves through the helper's `AGENT_ALERT_CLIENT_MAP` seam. State goes to a temp
  `XDG_STATE_HOME`. Which event calls which subcommand, matchers included, is read from
  `hooks/claude-hooks.json` (`WSDOTS_WIRING`), so newly wired events are replayed as wired.
  `QUIET=1` prints only violations. Exit 0 = GREEN, 1 = RED, also for a trace that cannot be
  read or holds no hook event.
- **capture.sh** runs `claude --settings <generated> --permission-mode default|plan` in a
  pseudo-terminal (`tests/pty-driver.py`), with cwd = the repo (already trusted: no trust dialog,
  no edit of `~/.claude.json`). The settings are the repo's wiring aimed at the helper under test,
  writing to `$OUT/state`, plus a recorder on every event. The hooks from
  `~/.claude/settings.json` run too, but with `XDG_STATE_HOME=$OUT/sink`. The real bar and
  `~/.local/state` are untouched. Each run costs one short sonnet session (`WSDOTS_MODEL`). The
  payloads name a transcript path under `~/.claude/projects/`, but Claude Code did not keep
  those files (checked on 2026-10-01 for all seven fixtures). The trace in `payloads.jsonl` is
  the only record. Output defaults to `$XDG_RUNTIME_DIR/wsdots-diag/<scenario>/` (tmpfs). To
  keep a trace, read it, copy it into `tests/fixtures/` and add its row to the table above.
- The `bg*` scenarios depend on the model following the prompt (it once backgrounded `sleep 70`
  and once used Monitor). Read the trace before trusting a verdict.

## Facts established with these tools (Claude Code 2.1.284; do not re-research)

- Claude Code 2.1.336 (2026-12-03, `capture.sh bg-clear`): `/clear` with a background agent
  running fires `SessionEnd {reason: "clear"}` for the old id, then `SessionStart {source:
  "clear"}` with a new id. The agent keeps running; its tool events and its `SubagentStop` carry
  the new id, and its hand-back is a turn of the new session.

- `PostToolUse(AskUserQuestion).tool_input` = the asked input plus `answers` and `annotations`.
  `questions` is byte-identical, and `tool_use_id` is the same as in `PreToolUse`.
- `ExitPlanMode.tool_input` is `{}` in `PreToolUse`, `PermissionRequest` and `PostToolUse`.
- `Stop.background_tasks`: `[{id, type: "subagent"|"shell", status: "running", description,
  agent_type}]`, or `[]`.
- `SubagentStart {agent_id, agent_type}` and `SubagentStop {…, agent_transcript_path,
  background_tasks}` fire for background agents. Internal helper agents fire `SubagentStop` with
  `agent_type ""` and no `SubagentStart`, and can run tools with an `agent_id`.
- A hand-back is `SubagentStop`, then in the same millisecond a main `UserPromptSubmit` whose
  prompt starts with `<task-notification>` (the owner's session also showed `Another Claude
  session sent a message: <agent-message …>`), then a main turn ending in `Stop`.
- `idle_prompt` fires 60 s after the main turn's last `Stop` even while background agents work.
  It did not fire while a subagent's permission dialog was open.
- A subagent's `PermissionRequest` has `agent_id`/`agent_type`, no `tool_use_id`. The TUI shows it
  as "`<Tool>` from the general-purpose agent … Do you want to proceed?".
- The hook's `tool_input` is normalised by Claude Code. Never fingerprint from transcripts.

### Added by fix 2 (2026-10-01, Claude Code 2.1.284; `bg-kill*.jsonl`)

- A background shell (Bash `run_in_background`, or Monitor) is listed in `Stop.background_tasks`
  as `{id: "b…", type: "shell", status: "running", description, command}`. Its `PostToolUse`
  returns `tool_response.backgroundTaskId` (Monitor: `taskId`).
- A background shell that ends on its own starts a main turn: `UserPromptSubmit` whose prompt is
  a `<task-notification>` with `<status>completed</status>`, then `Stop` with the new list. No
  `SubagentStop`. Seen 23 s after a `sleep 25` started.
- `/tasks` with a single task opens straight into its details ("Shell details", or the agent's
  progress); `x` stops it, `f` foregrounds an agent.
- An agent stopped from `/tasks` hands back within 77 ms: main `UserPromptSubmit`,
  `<task-notification>` with `<status>killed</status>`, `<summary>Agent "…" was stopped by
  user</summary>` and a note that "the same task-id may notify more than once" (an agent can be
  resumed). `Stop` with the new list follows 1.3 s later. **No `SubagentStop`** for that agent
  (watched 20 s).
- A shell stopped from `/tasks` fires **no hook at all** (watched 60 s, then 128 s). Claude
  learns of it with the next prompt ("Task … was stopped by the user"), and that turn's `Stop`
  no longer lists it.
- `idle_prompt` did **not** arrive in the tmux run for 153 s after a `Stop` that listed a
  running shell (stopped from `/tasks` 12 s later). After a later `Stop` with `[]` it came after
  exactly 60 s, and in `capture.sh bg` (pty) 60 s after a `Stop` while agent B ran. Cause not
  established (tmux focus, or the shell).
- The Read permission dialog in 2.1.284 reads "1. Yes / 2. Yes, and switch to accept edits
  (auto-approve file edits and common file commands) for this session / 3. No".
  `tests/hooks.sh` (b) typed `2` for "No" and therefore approved; it failed at "500 ms after the
  new prompt the record should be running" (2026-10-01 03:38). Not caused by fix 2. Fixed:
  (b) now types the number of the option labelled "No" as drawn on screen (`option_no`). On
  2.1.284 `3` denies outright ("Interrupted · What should Claude do instead?"), and the message
  typed next becomes a new prompt (`UserPromptSubmit`), as `2` did on 2.1.258.

### Added by fix 3 (2026-10-01, Claude Code 2.1.284; `bg-deny*.jsonl`, `bg-two-dialogs*.jsonl`)

- **Deny (Esc) of a subagent's dialog fires no hook**: no `PostToolUseFailure`, no
  `Notification`. The agent gets the refusal and goes on; its next `PreToolUse` came 2.1 s
  (`bg-deny.jsonl`) and 1.4 s (`bg-deny-2.jsonl`) after the Esc. With the main thread idle the
  Esc reached nothing else.
- **A main-thread dialog is shown before an agent's dialog that is already open**, in 3 of 3
  runs of `capture.sh bg-two-dialogs` phase 1. Third run (live, not kept as a fixture): agent B
  asked at 7.83 s, the main thread at 14.07 s; the Enter at 17.14 s approved the main thread's
  `touch` (`PostToolUse` 17.18 s), B's dialog was drawn again, and the Enter at 20.26 s approved
  it (20.39 s). Phase 2 (main thread first, then an agent): main thread first, 3 of 3. Phase 3
  (two agents, C about 8 s before D): C first, i.e. request order, 2 of 2.
- A `Notification` (`permission_prompt`) carries no `agent_id`. Every payload has a `prompt_id`,
  the id of the newest main-thread prompt (it changes at each `UserPromptSubmit`, hand-backs
  included), so it cannot tell whose dialog a notification is about.
- `Stop.background_tasks[].id` of a subagent is the `agent_id` its hook payloads carry. A
  `SubagentStop`'s `background_tasks` still lists the stopping agent as `running`.
- Every `<task-notification>` of an agent carries `<note>A task-notification fires each time
  this agent stops with no live background children of its own. … the same task-id may notify
  more than once.</note>`: a hand-back naming an agent means that agent has stopped.
- The 6-s `permission_prompt` came about 6 s after an agent's `PermissionRequest` also when a
  main-thread dialog had opened in between.
- **Fixed by the white-after-green fix:** an internal agent (an `agent_id`, no
  `agent_type`, no `SubagentStart`) can run a tool after the last `Stop`; its `PreToolUse` turned
  `done` back into `running` until the next turn ended or the session ended. `bg-deny-2.jsonl`
  38.59 s, `bg-permission-stuck-yellow.jsonl` 61 s. Invariant D checks it now.

### Added by the "white after green" ticket (2026-10-01, Claude Code 2.1.284; `bg-deny-nosuggest.jsonl`)

- **The agent that runs tools after a `Stop` is the prompt suggestion** (the grey "what you might
  type next" in the input box). In the 2.1.284 binary: a fork with `querySource:
  "prompt_suggestion"`, `skipTranscript: true` and a `canUseTool` that denies every tool ("No
  tools needed for suggestion"). It reuses the main conversation's tools (`cacheSafeParams`), so
  the model can try one: `PreToolUse` fires, then the deny, and nothing else (5 of 5 tool events
  in the fixtures have no `PostToolUse`).
- **When it runs** (binary 2.1.284): after a main-thread turn of the interactive REPL. Skipped
  when the terminal is unfocused, with fewer than 2 assistant messages, after an API error, in
  plan mode, with a pending sandbox/worker permission or elicitation, when rate-limited, with a
  cold cache, after a streak of unused suggestions (then only every Nth turn), and when off:
  `CLAUDE_CODE_ENABLE_PROMPT_SUGGESTION` (parsed boolean, wins), feature flag
  `tengu_chomp_inflection`, non-interactive, swarm teammate, `promptSuggestionEnabled: false`.
- In the 13 fixtures captured with the default, a fork followed 38 of 41 main `Stop`s, its first
  event 1.0–3.5 s after it (none after the only `Stop` of `ask` and of `plan`, plan mode being a
  skip reason, and after one of `bg-kill`'s five). Its first event is usually a `SubagentStop` with
  `agent_type ""`; 5 forks tried a tool first (4 × `ls` of the capture directory, 1 × `true`),
  1.4–2.2 s after `Stop`. Only the two with no background task still listed showed the bug.
- `capture.sh bg-deny` with `WSDOTS_SETTINGS='{"promptSuggestionEnabled": false}'`
  (`bg-deny-nosuggest.jsonl`): 0 events with an `agent_id` and no `agent_type` in 17, record green
  from the last `Stop` (40.88 s) until `/exit`. The same scenario with the default: 3
  (`bg-deny.jsonl`) and 2 (`bg-deny-2.jsonl`).
- A second kind of internal agent fires only a `SubagentStop`, 22–56 s after a `Stop`, while a
  background agent runs (`bg-deny` +30.1 s, `bg-monitor-permission` +22.7 s,
  `bg-permission-lost-yellow` +21.9 s, `bg-permission-stuck-yellow` +23.2 s, `bg-two-agents`
  +24.9 s and +56.1 s). It never ran a tool. Not identified (`agent_summary` is a `querySource`
  in the binary, unverified). None appeared in `bg-deny-nosuggest.jsonl`, where B ran 31 s.
- Hooks docs, "Hook locations": a subagent's tool events carry `agent_id` **and** `agent_type`.
  "Common input fields": `agent_type` is also present when the session uses `--agent`. Not
  captured: whether the fork carries the session's `agent_type` in a `claude --agent` session
  (README "Known limits").

## Codex traces (`codex/`, 2026-12-15, Codex 0.175.0, gpt-6.3-astra)

Hook traces of real interactive Codex sessions, in the same line format
(`{"t_ns", "payload"}` per hook event, `{"t_ns", "key"}` per keystroke).
`tests/codex.sh` replays them through the helper as `hooks/codex-hooks.json`
wires it and checks invariants A to E after every event; `tests/replay.sh`
does not read this folder. One capture run with a hook on every Codex event,
split by Codex process into three traces. Scrubbed before they entered git:
the capture's record of the hook's ancestor processes is dropped, the user
name in every path is replaced by `user`, and the encrypted task text Codex
puts into `spawn_agent`'s `tool_input.message` is replaced by a placeholder
(the same one in the call's `PreToolUse` and `PostToolUse`).

| Fixture | Scenario |
|---|---|
| `codex/plain.jsonl` | one prompt answered without a tool, then the session ends: `SessionStart`, `UserPromptSubmit`, `Stop`, `SessionEnd` |
| `codex/new.jsonl` | one Codex process with two `SessionStart`s under one session id, a prompt and a `Stop` after each, no `SessionEnd` |
| `codex/session.jsonl` | 51 events in one session: a shell command approved; one declined with Esc at the dialog (`Interrupt`); a running `sleep 40` stopped with Esc; `request_user_input` refused outside plan mode, then answered; a subagent the main thread waits for; a subagent that outlives the main turn (`Stop` first, `SubagentStop` later); a compact; the end |

Facts these traces established (Codex 0.175.0):

- A subagent's events carry the main session's `session_id` plus its own
  `agent_id` and `agent_type`. `Stop` and `Interrupt` carry no `agent_id`.
- `PermissionRequest` carries no `tool_use_id`, and its `tool_input` has a
  `description` that the call's `PreToolUse` and `PostToolUse` lack.
- Esc at an approval dialog fires `Interrupt` and no `PostToolUse`.
- Outside plan mode `request_user_input` fires its `PreToolUse` and nothing
  else; the turn's `Stop` follows.
- `SessionStart`, `PreCompact` and `PostCompact` fire and are not wired: the
  helper has no use for them.

## Hermes traces (`hermes/`, 2026-12-18, Hermes Agent v0.21.1, claude-haiku-5-5)

Hook traces of real interactive Hermes sessions in a terminal, one line per
hook event (`{"t_ns", "payload"}`), from three capture runs with a shell
hook on every event. `tests/hermes.sh` replays them through the helper as
`hooks/hermes-hooks.yaml` wires it and checks its invariants A to E after
every event; `tests/replay.sh` does not read this folder. Scrubbed before
they entered git, by an allowlist: of a payload only `hook_event_name`,
`session_id`, `tool_name`, an emptied `tool_input` and those fields of
`extra` that hold an id, the model, the platform, the surface, a status, a
flag, a reason, a duration or a choice are kept. The working directory, tool
inputs and results, approval commands, subagent goals and summaries, and the
conversation that `pre_llm_call` carries are dropped, and so is the
capture's record of the hook's ancestor processes.

| Fixture | Scenario |
|---|---|
| `hermes/session.jsonl` | run 1, three session ids: turns with `terminal`, `web_search` and `web_extract` calls, an approval answered by Hermes's own model (`surface: smart`), `/new` |
| `hermes/interrupt.jsonl` | run 2: Ctrl+C while the model answers: `on_session_end` with `interrupted: true` and `completed: true` |
| `hermes/approval.jsonl` | run 2: two `terminal` commands, each approved by hand (`surface: cli`, 24 s and 10 s after the prompt opened) |
| `hermes/delegation.jsonl` | run 2: a smart approval; a `delegate_task` subagent under a session id of its own (`subagent_start`, the child's events, `subagent_stop`), then the parent turn Hermes starts by itself; two more turns |
| `hermes/clarify.jsonl` | run 3, three turns: a `clarify` question answered after 18.8 s (`pre_tool_call`, `post_tool_call` with `status: ok`, `on_session_end`); Ctrl+C before the model asks (`interrupted: true`, `completed: true`); Ctrl+C on the open question 3.4 s after it opened (`post_tool_call` with `status: ok`, then `on_session_end` with `interrupted: true` and `completed: false`); the exit |

`hermes/rewritten-*.yaml` are no traces: the thirteen layouts of the block
in `hooks/hermes-hooks.yaml` that Hermes Agent v0.21.1's own `config.yaml`
writers leave behind, generated by running those writers on the block in a
scratch Hermes home until no writer gave a new layout. The name says which:
`pyyaml` or `ruamel` (the serialiser; `ruamel-quoted` where it kept our
quotes), `-sorted` (the events in alphabetical order), `-flush` (the
entries flush with their event), `-trimmed` (a `ruamel` layout without the
blanks ruamel leaves at line ends). `tests/hermes.sh` checks that each says
what the block says, is listed under `current-layouts.hermes` in
`hooks/retired-commands.json` (and not under `hermes`, the retired blocks),
is left byte for byte by an install and taken out by an uninstall.
