# ai_dots

**Stop cycling through workspaces to check.** Start your AI coding agents on
several workspaces and stay on the one in front of you: each workspace
number in the Omarchy bar carries a dot that tells you what its agent is
doing.

![Animation of the ai_dots card: in the bar and on a glass plate the workspace numbers 1 to 4 carry a white, a yellow, a green and a red dot; white pulses slowly, yellow twice as fast. A spotlight moves through the states in turn: waiting, done, failed, working. The dot on the i of the ai_dots lettering takes that state's colour, its number, dot and word are lit, the other three dimmed.](assets/readme/card.gif)

## Why ai_dots

- **Know where you are needed.** A yellow dot means an agent is blocked on
  your answer. You see it on the workspace number, from any workspace.
- **Multitask without checking.** White is still working, green is
  finished, red has failed.
- **Hear it too.** A sound plays when a session finishes, fails or needs you.
- **Dots that stay right.** Move a terminal to another workspace and its dot
  moves with it. Works across several monitors.
- **Five agents, one bar.** Claude Code, Codex, Hermes, Antigravity and Grok
  Build show in the same pills, with the same colours; terminals running
  herdr work too (each agent: [docs/agents/](docs/agents/)).
- **Fits your desktop.** The dots take your theme's colours, and
  `uninstall.sh` removes what `install.sh` added.

![Simulated screen recording of an Omarchy desktop with five workspaces: 1 Claude Code, 2 Codex, 3 Hermes, 4 Grok Build, 5 herdr with a Codex and a Claude Code pane. A magnified view of the bar shows each workspace number with its dot, all white: working. Workspace 2 turns yellow, Codex needs you; the user clicks 2, approves the command, and the dot turns white. Workspace 3 turns green, Hermes is done; the user reads the result and starts the next task, white again. Workspace 5 turns red, Claude Code's turn failed; the user retries. Workspace 4 is still white, still working. Closing card: Stay where you are. The bar tells you who needs you.](assets/readme/demo.gif)

## Quick start

In a terminal inside your Omarchy session:

```bash
omarchy plugin add https://github.com/Dabu333/omarchy-workspace-dots
~/.config/omarchy/plugins/dabu333.workspace-dots/install.sh
```

The first command adds the plugin, the second connects your agents. It asks
before it changes each agent's settings. Details: [Install](#install).

## The dots

![Drawing of a bar with five pills and a legend: 1 white dot, working; 2 yellow dot, needs you; 3 green dot, finished; 4 red dot, failed; 5 no dot, no session. White and yellow pulse; green and red stay until you have seen the workspace.](assets/readme/states.png)

Workspace pills in the Omarchy bar carry a status light for the
coding-agent sessions on that workspace — top-left of the pill, visible on the focused
workspace too. The table shows Claude Code's sessions; the other agents
follow below it.

| Dot | Meaning | Colour | Pulse | Goes away when |
|---|---|---|---|---|
| **white** | Claude is **working** — on its turn, or on background subagents and shells that turn started | bar `foreground` (theme text colour) | slow (700 ms) | the next state change (done / input / error / session end). A turn that ends while its background work still runs stays white until the last of it has reported back |
| **yellow** | Claude **needs you** — permission prompt, question, plan approval, elicitation | theme `colors.toml` `yellow` (fallback `#e0af68`) | fast (350 ms) | Claude actually gets your answer. **Approve** → white as soon as the approved tool finishes (at once for quick tools; a long command stays yellow until it ends). **Deny and tell Claude what to do** → white on its next tool call, green if it only replies. **Plain deny or Esc** → yellow until you type the next prompt (→ white) or Claude has sat idle for 60 s (→ green). **A background agent's prompt** works the same for that agent; deny or Esc → white on its next tool call, or when it reports back. **Several prompts open at once** (Claude's and its agents') → yellow until the last one is answered. **Never** by just visiting the workspace |
| **green** | Claude **finished** its turn, and nothing it started in the background still runs | theme `colors.toml` `green` (fallback `#9ece6a`) | none | its workspace has been on screen and then **leaves** it |
| **red** | the turn **failed** (API error, rate limit, network, crash) | `bar.urgent` | none | same as green |

Tool failures are not errors here — Claude handles those itself and stays
white. For yellow, green and red the workspace number takes the same colour;
a merely running session leaves the number alone. Green, red and yellow also
play a sound (see Sound).

A Codex session shows white, yellow and
green in the same way, by Codex's own events
([docs/agents/codex.md](docs/agents/codex.md)); it never shows red, because
Codex reports no failed turn (see Known limits). A Hermes session shows all
four colours; an Antigravity session white and green; a Grok Build session
white, yellow and green
([docs/agents/hermes.md](docs/agents/hermes.md),
[antigravity.md](docs/agents/antigravity.md),
[grok.md](docs/agents/grok.md)).

![Animation of one pill: white dot with slow pulse (working), yellow dot with fast pulse (needs you), white again (you answered), green dot and green number (finished), then no dot once you have seen the workspace and left it.](assets/readme/lifecycle.gif)


v1.8.0 adds Hermes, Antigravity and Grok Build: their sessions get dots in the same pills (checked with **Hermes Agent v0.21.1**, **Antigravity CLI 1.5.32** and **Grok Build 2.0.21**). Claude Code's and Codex's hooks are unchanged; backups are now named `<file>.ai-dots.bak.<epoch>`.
v1.7.2 made that backup a hard rule: when it cannot be written, `install.sh` and `uninstall.sh` stop and leave your `settings.json` and Codex's `hooks.json` exactly as they are; the dots and the hooks are unchanged.
v1.7.1 made `install.sh` and `uninstall.sh` touch only the hooks this plugin wrote, matched by their exact command, and back a file up before they change it.
v1.7.0 added Codex: its sessions get dots in the same pills (checked with **Codex 0.175.0**). For Claude Code nothing visible changed, and its hooks are the ones v1.6.2 wrote.
v1.6.2 made an update keep the dots of live sessions: the installer no longer resets the state. v1.6.1 hardened the helper's lock; v1.6.0 is v1.5.2 under its new name, ai_dots. The dots behave as before.
v1.5.2 is v1.5.1 with a shorter README and a tidier installer. v1.5.1 was built and verified on **Omarchy 4.6.0-1 /
Hyprland 0.57.2 / Quickshell 0.3.2 / Claude Code 2.1.337**, terminal `foot`.
v1.5.0 was verified on the same stack and installed by this README alone on
a fresh Omarchy 4.6.1 in a virtual machine. What changed in
each version, and what the older ones were verified on:
[CHANGELOG.md](CHANGELOG.md).

---

## Several sessions

Each agent session has its own record, keyed by agent
and session id, and each record holds the **window address(es)** of the terminal the session runs in.
The bar maps those addresses to workspaces live:

- **Most pressing state wins.** When several sessions share a workspace the
  pill shows the highest of yellow > red > green > white, and reveals the next
  one as prompts are answered or finished sessions are acknowledged.
- **Finished sessions are acknowledged one by one.** When a workspace leaves
  the screen, exactly the green/red records shown there at that moment are
  hidden and deleted. A session still running or waiting on that workspace
  keeps its dot, and a session that finishes there later shows green again.
  "On screen" is the set of active workspaces over all monitors, so focusing
  another monitor acknowledges nothing; a special workspace (scratchpad)
  covers a monitor without replacing its workspace, so toggling it neither
  acknowledges nor swallows anything.
- **Background work counts as working.** A session whose turn ended while
  background subagents or shells it started still run stays white, so
  leaving its workspace acknowledges nothing. It turns green once the last
  of them has reported back and Claude's reply to that has ended.
- **The dot follows a moved window.** Move the terminal to another workspace
  (keyboard, mouse, dispatcher) and the dot moves with it, with no hook event
  in between.
- **A closed window shows no dot.** Closing the terminal ends the session
  (Claude Code runs `SessionEnd` on SIGHUP); a session killed outright leaves
  a record that matches no window, so it shows nowhere and is pruned on the
  next write by any session.

## Sound

When a session's dot turns green, red or yellow, the helper plays one of
herdr's two notification sounds:

| The dot turns | Sound |
|---|---|
| **green** (finished) or **red** (failed) | `done.mp3` |
| **yellow** (needs you) | `request.mp3` |

- **One sound per change.** Only a change of the session's state into
  finished, failed or waiting rings. A second prompt while the dot is already
  yellow, a repeated finish, a dot turning white and a session ending are
  silent. A background agent's prompt turns the dot yellow, so it rings
  `request.mp3`; the 60 s `idle_prompt` correction after Esc turns it green
  and rings `done.mp3`.
- **Also on screen.** It rings even when you are looking at the session's
  workspace.
- **Not in herdr.** For a session in a herdr pane the helper plays nothing:
  herdr plays the same two sounds itself (by default). `request.mp3` rings
  whenever a pane starts waiting for you. `done.mp3` rings when a pane
  finishes, except for a pane in the herdr tab you are looking at while
  herdr's window has the focus: so for a pane in another herdr workspace or
  tab and, once another window has the focus, for every pane. With no herdr
  window open herdr rings for none; with several, the one you used last
  counts (herdr 0.8.2, `src/app/actions.rs`,
  `notification_sound_for_state_change_with_agent_labels` and
  `active_tab_suppresses_notifications`).
- **Detached.** The hook returns at once; the sound plays in its own
  process with the first player of a fallback list that plays it: `paplay`,
  `pw-play`, `ffplay`, `mpg123`, `mpv` (15 s limit each). The
  files live in the plugin folder, in `assets/sounds/`; without
  them, or without any of the players, there is no sound and nothing else
  changes.
- **To mute Claude Code's sessions,** set `AGENT_ALERT_SOUND=off` for its hooks, in
  `~/.claude/settings.json`: `"env": { "AGENT_ALERT_SOUND": "off" }`.
  Sessions started after the change are muted.

The sounds are herdr's (<https://github.com/herdrdev/herdr>, tag `v0.8.2`,
`assets/sounds/`), unchanged, under the Apache License 2.0; see
`assets/sounds/LICENSE`.

---

## Install

### On a new machine — two commands

ai_dots is an Omarchy shell plugin. `omarchy plugin add` clones the
public repo over HTTPS into `~/.config/omarchy/plugins/dabu333.workspace-dots`
(no GitHub account, no `gh`, no SSH key); `install.sh` from that folder then
builds the widget and wires up the hooks. Everything runs from that one
folder: nothing is copied to another place. Run both in a terminal **inside
your Omarchy session**: the bar has to be running, because `omarchy plugin`
talks to it.

```bash
omarchy plugin add https://github.com/Dabu333/omarchy-workspace-dots
~/.config/omarchy/plugins/dabu333.workspace-dots/install.sh
```

`omarchy plugin add` asks whether to enable the plugin; either answer works,
`install.sh` enables it if it is not. Enabled, it takes the place of
Omarchy's own workspace widget in the bar. If another workspace widget
holds that place (for example "My Workspaces", made by `omarchy plugin
clone omarchy.workspaces`), `install.sh` asks to replace it, so the bar never
shows two rows of workspace numbers; answer n and it stays. Beyond that it puts **one
question**, before it changes Claude Code's settings, and asks for **no
`sudo` password** unless one of three small packages is missing (see
[What the installer does](docs/install.md#what-the-installer-does)).

**With Codex** (`codex` on your `PATH`) the installer puts a **second
question**, before it appends nine hooks to `~/.codex/hooks.json`
(`$CODEX_HOME/hooks.json` when that is set). Your own hooks there keep their
places; an existing file is backed up first. Then one step is yours: Codex
runs a hook only after you have confirmed it in its own review. At its next
start Codex asks you to review the new hooks (later: `/hooks` inside Codex);
ours are the nine entries titled `ai_dots: update the workspace dot`. Until
you confirm them, Codex sessions show no dot. The installer writes no trust
record and skips no review. Answering no leaves the file as it is; Claude
Code's dots work without it.

**With Hermes, Antigravity or Grok Build** (`hermes`; `agy` or
`antigravity`; `grok` on your `PATH`) the installer puts **one more question
for each**, before it changes that agent's file: nine hooks as a `hooks:`
block appended to `~/.hermes/config.yaml`, two hooks under the key
`"ai-dots"` in `~/.gemini/config/hooks.json`, seven hooks in a file of our
own, `~/.grok/hooks/ai-dots.json`. What else is in those files stays as it
is; an existing `config.yaml` or `hooks.json` is backed up first. For Hermes
one step is yours: the next time you start `hermes` in a terminal it asks
"Allow this hook to run? [y/N]" once for each of the nine; answer y. Until
then, and in a Hermes session that was already running, no dot shows.
Antigravity and Grok Build run the hooks without a review. Antigravity needs
CLI 1.5.22 or newer; the installer warns about an older one. Each agent's
events, rules and limits: [docs/agents/](docs/agents/).

**Update:**

```bash
omarchy plugin update dabu333.workspace-dots
~/.config/omarchy/plugins/dabu333.workspace-dots/install.sh
```

`omarchy plugin update` fast-forwards the plugin folder, and with it the
helper the hooks call. `install.sh` then rebuilds the widget and brings the
hooks in `settings.json` up to date; it asks only when they changed. Without
`install.sh` the widget is rebuilt at your next login. Codex's nine hooks stay
byte for byte the same from release to release, so an update asks for no new
review in Codex. Coming from v1.6.2 or older with Codex installed,
`install.sh` puts the Codex question once.

**Coming from an older install** (the one-line `git clone` into
`~/.local/share/omarchy-workspace-dots`, plugin `<user>.workspaces`): run the
two commands above. `install.sh` finds the old `<user>.workspaces` plugin by
its `.dots-sync` stamp, disables and removes it, and puts the new plugin at
the same place in the bar. The old clone in `~/.local/share` is no longer
used; delete it when you like.

Installs up to v1.4.0 also left root-owned copies of the helper, the builder
and the sounds in `/usr/local`. Nothing uses them any more; `install.sh` ends
by printing the one `sudo rm -rf …` command that removes them.

### More

- [docs/install.md](docs/install.md): every step of the installer, the
  question it asks, dependencies, installing from a checkout, each step by
  hand, the state file, and how to verify an install.
- [docs/agents/](docs/agents/): one page per agent, with its hooks, the
  rules behind its colours and its limits.
- [docs/design.md](docs/design.md): how the helper finds the workspace of a
  session, and the design rules behind the dots.
- [docs/tests.md](docs/tests.md): the test scripts, what each checks and
  needs.
- [CHANGELOG.md](CHANGELOG.md): versions, and the way back to an older one.

---

## Known limits

- **Approval shows when the tool finishes**, not when you press Yes: no hook
  fires between the dialog closing and the tool ending. A long approved
  command stays yellow until it is done.
- **Plain deny and Esc** leave Claude idle without any hook. The dot stays
  yellow until you type (white) or 60 s pass (green).
- **Deny or Esc on a background agent's dialog** fires no hook either. Its
  prompt closes when that agent starts its next tool, or when it reports
  back if it stops instead.
- **No pill, no dot**: a session on a special workspace (the scratchpad) has
  no pill to light. Workspaces above 10 do have pills: each monitor's bar
  shows its own block of ten (11–20 as pills 1–10 on the second monitor).
- **tmux/zellij** are not resolved (see
  [How the workspace is found](docs/design.md)).
- **Single-process terminals.** A terminal that runs all its windows in one
  process is ambiguous as soon as those windows are on **different**
  workspaces: its sessions get no dot and no sound. Ghostty does this as
  installed (its desktop file starts it with `--gtk-single-instance=true`);
  so do `foot --server` and kitty `--single-instance`. Plain `foot` starts
  one process per window and works.
- **Several herdr windows on one herdr server** all light up for a session
  in any of them, whichever herdr workspace or tab each one shows.
- **Headless `claude -p`** never opens a permission dialog, so it never
  shows yellow; white and green work.
- **Same-second finish twice.** The acknowledgement deletes "the done/error
  record of session S written at second T". A session that finishes and
  then fails within the same second, exactly while its workspace leaves the
  screen, loses the red dot with the green one.
- **`idle_prompt` is a 60 s guess.** After an Esc the dot turns green only
  when Claude Code reports idleness; the threshold is Claude Code's, not
  ours.
- **Background shells count as work.** A dev server started with
  `run_in_background`, or a `Monitor`, keeps the dot white while it runs, for
  at most 60 minutes after the last hook event (the ceiling below).
- **60-minute ceiling for white.** A record that stays `running` without any
  hook event for 60 minutes shows green: it catches every "white never ends"
  path. A busy session's record is refreshed at least every 20 minutes. The
  other side of the coin: a single tool call that runs longer than 60 minutes
  with no other hook event in between turns green while it still works.
- **A background shell stopped from `/tasks`** fires no hook. The dot stays
  white until your next turn ends or the session ends. A shell that ends on
  its own, and an agent stopped from `/tasks`, hand a turn back to Claude and
  release the white within seconds.
- **Background tasks need `background_tasks` in the `Stop` payload**
  (verified on Claude Code 2.1.284). Without it the dot turns green at the
  end of the turn while background agents still work, as before, and a
  background agent's open prompt closes with the turn.
- **Codex: no red dot.** Codex reports no failed turn, so a Codex session
  never shows red.
- **Codex: a refused question shows yellow.** Outside plan mode Codex
  refuses its own `request_user_input` after the hook has fired, and no
  payload says which mode is on. The dot is yellow until that session's next
  event.
- **Codex: a subagent that ends without `SubagentStop`** (it failed, was
  interrupted or was closed) keeps the dot white until your next prompt. Esc
  stops the main thread only, no subagent.
- **Codex was checked with 0.175.0**; the limits above are that version's.
- **Hermes: a `clarify` question shows no yellow**; approval prompts do.
  Only the default profile (`~/.hermes`) is wired. Checked with Hermes Agent
  v0.21.1; all limits: [docs/agents/hermes.md](docs/agents/hermes.md).
- **Antigravity: no yellow, no red.** It fires no event for a prompt or a
  question, and a failed turn ends green. Esc fires no event either: a
  cancelled turn stays white until your next prompt ends. Checked with
  Antigravity CLI 1.5.32; all limits:
  [docs/agents/antigravity.md](docs/agents/antigravity.md).
- **Grok Build: no red**, and a question Grok asks as plain text shows no
  yellow; permission prompts do. Under its sandbox profiles `workspace`,
  `read-only` and `strict` the helper cannot write its state file: no dot.
  Checked with Grok Build 2.0.21; all limits:
  [docs/agents/grok.md](docs/agents/grok.md).
- **`claude --agent` sessions are not captured.** Claude Code then puts the
  session's `agent_type` on main-thread events too. If the prompt
  suggestion's events carry it as well, they count as a subagent's, and the
  dot can turn white again about 2 s after green until the next turn ends.

## Troubleshooting

| Symptom | Check |
|---|---|
| No dot ever | `cat ~/.local/state/omarchy/agent-alerts.json` right after sending a prompt. Empty → hooks not active (`/hooks` in that session, or restart it). Has an entry → widget: `omarchy restart shell`. |
| No dot for Codex sessions, while Claude Code's dots work | Codex has not run the hooks yet: `/hooks` inside Codex, and confirm the nine entries titled `ai_dots: update the workspace dot`. None listed there → `jq 'keys' ~/.codex/hooks.json` (`$CODEX_HOME/hooks.json` when that is set); no file or none of the nine events → re-run `install.sh` and answer y to the Codex question. |
| No dot for Hermes sessions | Hermes has not been allowed to run the hooks yet, or the session was running before the install: start `hermes` anew in a terminal and answer y to each "Allow this hook to run?". `grep -c omarchy-agent-alert ~/.hermes/config.yaml` prints 0 → re-run `install.sh` and answer y to the Hermes question. |
| No dot for Antigravity sessions | `agy --version` and `antigravity --version`: a CLI older than 1.5.22 writes nothing; update it. |
| Two rows of workspace numbers | Another workspace widget is in the bar next to ai_dots: `omarchy plugin list \| grep -i workspaces` lists every one marked `enabled`. Re-run `~/.config/omarchy/plugins/dabu333.workspace-dots/install.sh` and answer Y (or add `--replace-widget`): it replaces the other one at its place (its folder stays; `omarchy plugin enable <id>` brings it back). |
| Workspace numbers are there, but no dots (for example after dragging the workspaces off the bar and putting them back) | `omarchy plugin list \| grep -iE 'dots\|workspaces'`. `omarchy.workspaces enabled` and `dabu333.workspace-dots disabled` means the bar shows Omarchy's stock widget, which has no dots. Removing ai_dots from the bar takes the dots with it; putting back `omarchy.workspaces` brings the numbers back without them. Fix: `omarchy plugin enable dabu333.workspace-dots`; it takes the stock widget's place. |
| Entry has `"win": []` or the dot is on the wrong workspace | The window was not resolved; you are probably in a multiplexer. `tr '\0' '\n' </proc/$(pgrep -x claude \| head -1)/environ \| grep -i herdr` — if herdr, make sure `ss` (iproute2) is installed. |
| Yellow never turns white after approval | Check the approved tool has finished; then `jq '.sessions[].open' ~/.local/state/omarchy/agent-alerts.json` — an entry that never clears means `PostToolUse` / `PostToolUseFailure` are not hooked (`/hooks`, or re-run `install.sh`). |
| White comes back about 2 s after green and stays until the next turn ends | The helper the hooks call predates the prompt-suggestion rule (v1.1.1). `grep -o '[^ ]*omarchy-agent-alert' ~/.claude/settings.json \| sort -u` prints which file they call: anything other than the one in the plugin folder → re-run `install.sh`; the one in the plugin folder → `omarchy plugin update dabu333.workspace-dots`. In a `claude --agent` session see "Known limits". |
| No sound | `echo $AGENT_ALERT_SOUND` in the session's environment (`off` mutes); `ls ~/.config/omarchy/plugins/dabu333.workspace-dots/assets/sounds` (missing → `omarchy plugin update dabu333.workspace-dots`); `paplay ~/.config/omarchy/plugins/dabu333.workspace-dots/assets/sounds/done.mp3` plays it by hand. A session in herdr gets herdr's sound, not ours (see Sound). |
| `paplay … done.mp3` by hand is silent too, while other programs play sound | WirePlumber keeps one volume per program and gives it to every later stream of that program: `grep application.name:paplay ~/.local/state/wireplumber/stream-properties` shows `channelVolumes` of 0. Set it back to 100 % (plays the sound once): `paplay ~/.config/omarchy/plugins/dabu333.workspace-dots/assets/sounds/done.mp3 & sleep 0.3; pactl set-sink-input-volume "$(pactl -f json list sink-inputs \| jq '[.[] \| select(.properties."application.name" == "paplay")][0].index')" 100%`. herdr's sounds go through `paplay` too. |
| A dot keeps pulsing white after the chat ended | `jq '.sessions[] \| {state, bg, pid, at}' ~/.local/state/omarchy/agent-alerts.json`. A non-empty `bg` is a background task still running (a dev server, a watcher: `/tasks` in that session lists it; background shells count as work). Then `cat ~/.local/state/omarchy/agent-alert.log`: a line there is a write the helper dropped. |
| Yellow/green look wrong | The theme's `colors.toml` lacks `yellow`/`green` → the Tokyo Night fallbacks are used. Add the keys to a custom theme overlay. |
| Running dot hard to see | It uses the bar `foreground` (theme text colour), so it is as visible as the workspace numbers themselves. |
| Widget warnings | Only in `/run/user/1000/quickshell/by-pid/<pid>/log.log` (`qs list --all` prints the pid), never journalctl. |
| Widget edited but unchanged | Saving under `~/.config/omarchy/plugins/` logs a reload but the bar keeps the old code: `omarchy restart shell`. |
| `omarchy plugin update` refuses (local edits, diverged, or a tag checked out) | `git -C ~/.config/omarchy/plugins/dabu333.workspace-dots status`; `checkout main`, stash or `reset --hard origin/main` there, then update again. `build/` is git-ignored and never the cause. |
| Notification "Workspace dots are off" | An Omarchy update changed the stock workspace widget at one of the patch's two anchors, or the patched widget failed to load; the bar runs the stock widget without dots. `~/.config/omarchy/plugins/dabu333.workspace-dots/bin/omarchy-workspace-dots-sync --check` shows the hunk that no longer fits. Fix: update the plugin (`omarchy plugin update dabu333.workspace-dots`, then re-run `install.sh`); as a developer, regenerate `plugin/workspaces-dots.patch` against the new stock file, run `tests/sync.sh`, refresh `tests/fixtures/stock-Workspaces-4.5.0.qml`. |
| Every pill grey, no workspace marked, no dots (Omarchy ≥ 4.5 with v1.2.0 or older) | v1.2.0 kept a full copy of the Omarchy 4.0.1 widget, which knows only workspaces 1–10. Update to v1.3.0 or newer (see Install). |
| Installer warns about the Claude Code version | `PermissionRequest` / `StopFailure` / `PostCompact` / `PostToolUseFailure` need Claude Code ≥ 2.1.241; older versions never light yellow or red. Update Claude Code, the hooks are already in place. |

## Uninstall

```bash
~/.config/omarchy/plugins/dabu333.workspace-dots/uninstall.sh
omarchy plugin remove dabu333.workspace-dots
```

`uninstall.sh` removes what `install.sh` added, without `sudo`: it strips
the hooks first (settings backed up, written through a symlink onto the real
file), takes our nine hooks out of Codex's `hooks.json` (backed up; removed
when it held nothing else; what Codex noted about its review in
`config.toml` stays), takes our block out of Hermes's `config.yaml` (backed
up; it prints the `hermes hooks revoke` lines that drop your answers from
Hermes's allowlist, and runs none of them), takes the key `"ai-dots"` out of
Antigravity's `hooks.json` (backed up; removed when it held nothing else),
removes `~/.grok/hooks/ai-dots.json` when it is ours, disables the plugin (Omarchy's own workspace widget comes back in its
place) and an old `<user>.workspaces` plugin of ours, removes `build/`, the
two Omarchy hooks, the state file, its temp files and the drop log (these
three under the helper's lock; if a session is writing for 10 s on end, it
leaves them and prints the `rm -f` command).
`omarchy plugin remove` then deletes the plugin folder, and with it the
helper, the builder and the sounds.

**Keep that order.** `omarchy plugin remove` runs no script of the plugin.
Run alone, it leaves the ten hooks in `~/.claude/settings.json`, the nine in
Codex's `hooks.json`, the hooks of Hermes, Antigravity and Grok Build, the
two Omarchy hook files and the state file behind. They do nothing once the folder
is gone (each hook first checks that its script exists), but they stay until
you remove them.

If an install up to v1.4.0 left root-owned copies in `/usr/local`,
`uninstall.sh` ends by printing the `sudo rm -rf …` command that removes
them.

## Feedback welcome

A dot that shows the wrong colour, a sound at the wrong moment, a setup this
was not tried on (another terminal, another multiplexer, another agent): please
tell me.

- **Bug:** [open a bug report](https://github.com/Dabu333/omarchy-workspace-dots/issues/new?template=bug.md).
  It asks for your Omarchy version, your agent and its version, your terminal, what the
  dot did and what you expected.
- **Idea:** [open an idea](https://github.com/Dabu333/omarchy-workspace-dots/issues/new?template=idea.md).

Check "Known limits" and "Troubleshooting" above first; your case may already
be there.

## Licence

MIT, see [LICENSE](LICENSE). The two sounds are herdr's, under the Apache
License 2.0 (see Sound).

---

## For AI assistants

`SKILL.md` is written so an agent can reproduce or adapt this on another
Omarchy machine without rediscovering the traps described here and in
`docs/`.
