# Changelog

- **v1.8.2** (this): fifth round of the marketplace review. In v1.8.1
  one answer covered two changes: `install.sh --yes` added the hooks and
  also replaced another workspace widget in the bar (your own clone, or
  Omarchy's own next to ai_dots), and `SKILL.md` told an agent to run
  `--yes` even after you had said no to the replacement. Now `--yes`
  answers only the hooks questions. Replacing a widget takes its own
  consent: a yes on the terminal (asked in a run without `--yes`), or the
  new option `--replace-widget`. A run with `--yes` asks nothing: without
  `--replace-widget` the other widget stays, and the installer prints the
  command to remove it later. `SKILL.md` has an agent ask the two
  questions separately and add `--replace-widget` only on a yes to the
  widget. With the same eye on `uninstall.sh`: it removes the stock widget
  only when its own step brought it back, so a stock widget you kept next
  to ai_dots stays. The hook entries are unchanged, so no agent asks you
  to review them again.
- **v1.8.1**: never two rows of workspace numbers. When another
  clone of Omarchy's workspace widget (your own "My Workspaces", made by
  `omarchy plugin clone omarchy.workspaces`) holds its place in the bar,
  Omarchy added ai_dots next to it instead of in its place. `install.sh` now
  asks to replace such a widget (`--yes` answers yes): it disables it, so
  the stock widget returns to its place, and enables ai_dots there; the
  other plugin's folder stays. The stock widget next to ai_dots is asked
  about the same way, and an old install of ours next to such a clone gets
  both questions. When a widget cannot be disabled, ai_dots is enabled all
  the same and the command to finish by hand is printed. `uninstall.sh` no
  longer moves the restored stock widget to the end of the bar's left
  section, and leaves one row when your own clone stays in the bar. Names
  and ids of other plugins are printed without control characters. The bar is changed
  only through `omarchy plugin enable/disable`.
- **v1.8.0**: Hermes, Antigravity and Grok Build sessions get dots
  too, in the same pills. `install.sh` wires an agent only when its program
  is on your `PATH` (`hermes`; `agy` or `antigravity`; `grok`), and asks
  before each file it changes: nine hooks as a `hooks:` block appended to
  `~/.hermes/config.yaml`, two under the key `"ai-dots"` in
  `~/.gemini/config/hooks.json`, seven in a file of our own,
  `~/.grok/hooks/ai-dots.json`. `uninstall.sh` removes exactly those.
  Hermes asks "Allow this hook to run?" once for each of its nine hooks at
  its next start in a terminal; the installer writes no allowlist entry.
  Colours: Hermes shows all four; Antigravity white and green; Grok Build
  white, yellow and green. Known limits, events and rules of each:
  `docs/agents/hermes.md`, `docs/agents/antigravity.md`,
  `docs/agents/grok.md`. Checked with Hermes Agent v0.21.1, Antigravity CLI
  1.5.32 (1.5.22 or newer is needed) and Grok Build 2.0.21.
  Under the hood the helper and the installer read their agents from one
  table, `lib/agents/registry`, and a hook writes only when the nearest
  agent process above it is its own agent: Claude Code's hooks that Grok
  Build also runs write nothing.
  Installer and helper, hardened:
  backups are now named `<file>.ai-dots.bak.<epoch>`, and only files of
  that name are pruned (the `<file>.bak.<epoch>` backups of releases up to
  1.7.2 stay; they are yours to delete). The plan, the backup and the new
  file are made from one snapshot of a hooks file, and the new file
  replaces it only while it still equals that snapshot; when the agent or
  an editor saved it in between, the installer plans again, three tries in
  all, then leaves the file as it is. The installer appends its block only
  to a Hermes `config.yaml` it can read as plain top-level `key:` lines;
  with a `hooks:` key of your own it says so and prints the entries to add
  under that key, and a file that already holds the block is never told to
  add it again. A read-only hooks file is read and replaced like any other, and
  stays read-only. A block that Hermes itself rewrote in another layout is
  taken as the current one: no new question, and `uninstall.sh` removes it.
  `uninstall.sh` prints the `hermes hooks revoke '<command>'` lines that
  drop your answers from Hermes's allowlist; it runs none of them. A `$USER`
  that is no plain name no longer reaches the `rm -rf` of the old plugin
  folder. The helper no longer runs a program named in
  `AGENT_ALERT_PLAYER`.
  Claude Code's and Codex's hooks are unchanged, so neither asks for a new
  review.
  The README opens with what the plugin does for you and a two-command
  quick start; the marketplace card is now an animation (`preview.gif`,
  rendered with `preview.png` and `assets/readme/card.gif` by
  `assets/preview/render.sh`) and lists the five agents.
- **v1.7.2**: fourth round of the marketplace review. The backup
  that comes before every change to Claude Code's `settings.json` or Codex's
  `hooks.json` could fail without stopping the script: a failed copy was
  swallowed, and `uninstall.sh` then replaced or removed the original all
  the same. The backup is now a hard guard, one rule in
  `lib/install-common.sh` that the installer and the uninstaller both pass:
  without a complete backup the script ends with an error, before it prunes
  older backups and before it touches the original. The copy is written
  into a file that is private (mode 600) from its first byte and gets its
  name only when it is complete; pruning never takes the backup just
  written. `install.sh` writes the backup before it stages the new file, so
  a failed backup leaves nothing behind. The hooks themselves are unchanged,
  so neither Claude Code nor Codex asks for a new review.
- **v1.7.1**: third round of the marketplace review. The installer
  and the uninstaller took any hook whose command mentioned the helper for
  one of ours, so `uninstall.sh` could remove a hook of yours that wraps it
  and, when that was the only one, delete Codex's `hooks.json` without a
  backup. Now a hook is ours only when its command equals one this plugin
  writes (`hooks/<agent>-hooks.json`) or an older release wrote
  (`hooks/retired-commands.json`), for Claude Code and Codex alike, in one
  rule both scripts share (`lib/install-common.sh`). `uninstall.sh` backs a
  file up before it changes or removes it. The hooks themselves are
  unchanged, so neither Claude Code nor Codex asks for a new review.
- **v1.7.0**: Codex sessions get dots too, with the same colours, in
  the same pills. When `codex` is installed, `install.sh` asks and then
  appends nine hooks to `~/.codex/hooks.json` (`$CODEX_HOME` when set); your
  own hooks there keep their places, and `uninstall.sh` removes exactly
  ours. Codex runs a hook only after you have confirmed it in its own
  review, at its next start or under `/hooks`; the installer writes no trust
  record and skips no review. The nine entries are frozen (`tests/codex.sh`
  checks their hashes), so an update asks for no new review. Known limits:
  no red dot (Codex reports no failed turn); a question Codex refuses
  outside plan mode shows yellow until the next event; a subagent that ends
  without reporting it keeps the dot white until your next prompt. Rules
  and event table: `docs/agents/codex.md`.
  Checked with Codex 0.175.0.
  For Codex the core's `write_state` takes one more optional argument, a jq
  expression for the list of who is at work, and writes `done` as `running`
  while that list names anyone; Claude Code's adapter does not use it, and
  its 16 recorded traces replay unchanged. A Codex tool event that changes
  nothing takes 11.7 ms; a Claude Code one 12.1 ms, against 11.9 ms before
  this change in the same run (medians of 8 rounds of 100 calls).
  For Claude Code nothing visible changes. The helper is split into an
  agent-neutral core (`bin/omarchy-agent-alert`: state file, lock, window,
  pruning, sound, log) and one adapter per agent; Claude Code's rules moved,
  unchanged, to `lib/agents/claude.sh`. A call names its agent as
  `omarchy-agent-alert --agent <agent> <state>`; without `--agent` it is
  Claude Code, and Claude Code's hooks stay as v1.6.2 wrote them, so a
  `settings.json` of either version works with a helper of either (a shared
  `settings.json`, a plugin folder rolled back). A record's key is now
  `claude:<session id>` and the record names its agent; records written by
  v1.6.2 are shown, pruned and cleared as before and move to the new key
  with their session's next write. An agent's name is accepted only from
  the helper's own list, and a session id only as 1 to 128 of
  `[A-Za-z0-9._-]`; anything else writes one log line and no record. The log keeps its
  64 KB limit on those paths too, and the helper finds its files when it is
  called through a symlink. The
  contract and how to add an adapter: `docs/design.md`, "Agents and
  adapters". The helper also starts fewer processes: none for the clock
  (bash's own `$EPOCHSECONDS`), none for a tool call's fingerprint where no
  rule reads it, one fork instead of two around each `jq`. A tool event that
  changes nothing took 14.1 ms with v1.6.2 and takes 11.7 ms now (medians
  of 8 rounds of 100 calls).
- **v1.6.2**: second round of the marketplace review. (1) The
  installer has no destructive step left. It used to delete the
  `.agent-alerts.*` files and reset the state file under the lock v1.6.1
  introduced, but a helper of v1.6.0 or older still running in a live
  session holds the old lock, so its staged write could be deleted under
  it. The reset also wiped the dots of every live session on each update,
  lock or no lock; a session waiting for input sends no further event, so
  its dot stayed away. The installer now deletes and overwrites nothing in
  the state directory and creates the state file only when it is missing;
  records of older versions are read as they are and pruned by the helper.
  (2) The uninstaller removes the state file, the staged files and the
  drop log under the helper's lock; when the lock is busy for 10 s it
  removes nothing there and prints the `rm -f` command. (3) A record whose
  `at` is not a plain decimal number counts as expired; v1.6.1 never pruned
  such a record when it had no `pid`. (4) Found in our own sweep for the
  same classes: the fast path handed the session's own `at` to bash
  arithmetic after a weaker check, so a hand-edited `"08"` ended the helper
  with an octal error; it now uses the same test as the pruning. The
  uninstaller's `rm -rf` of `build/` is built from the plugin id; an empty
  or missing id in `manifest.json` now stops both scripts first. The drop
  log was cut to its newest half by a helper that had just failed to get
  the lock; a drop now only appends, and the next write that holds the lock
  cuts the log. The installer merged the hooks into `settings.json` as it
  was before the question; a change Claude Code or you made while the
  question waited was overwritten (it survived in the backup). It now
  merges into the file as it is after the answer. Pruning the settings
  backups to the newest two also removed `.bak` files under other names,
  such as a `settings.json.bak.mine` of your own; only
  `settings.json.bak.<number>` is pruned now. Known leftovers: a helper killed
  between staging and rename leaves a `.agent-alerts.<pid>` file until the
  uninstall; a helper that finishes after the uninstaller's cleanup creates
  the state file again. New tests cover every point.
- **v1.6.1**: hardening after the marketplace review; the dots behave
  as before. (1) The installer no longer touches the state when it cannot
  get the helper's lock: it used to warn and then delete staged files and
  reset the state file anyway. It now waits up to 10 s, and on a busy lock
  leaves everything as it is and says so. (2) The lock is no longer a file.
  Without `XDG_RUNTIME_DIR` it was `/tmp/omarchy-agent-alert.$UID.lock`, a
  predictable name in shared storage, opened without a check of owner or
  type; another local user could plant a FIFO, a link or a file there. The
  helper, the installer and the uninstaller now take a `flock` on the state
  directory itself (`~/.local/state/omarchy`): nothing is created, so there
  is nothing to plant, check or delete. (3) A record's `pid` and `at` from
  the state file are used as numbers only when they are plain digits; bash
  arithmetic on other text could run a command written into the file.
  New tests cover all three.
- **v1.6.0**: the plugin is now called ai_dots, because a plugin
  named "Workspace Dots" is already listed on the Omarchy plugin
  marketplace. The plugin id `dabu333.workspace-dots`, the repository and
  the file names stay, so an installed copy updates as before. The manifest
  carries the text for the marketplace listing, and the README starts with
  "Why ai_dots". `plugin/AgentAlertState.qml` reads the shell's colours as
  `Commons.Color`, because Qt 6.12 ships a `Color` type of its own. The
  dots behave as before.
- **v1.5.2**: housekeeping, nothing changes in the bar. The README
  is cut to what a user needs; the installer's details, the design notes and
  the test notes moved to `docs/`, the version history to this file.
  `install.sh` and `uninstall.sh` share their common functions in
  `lib/install-common.sh`. The manifest names the licence (MIT), and the
  legend picture is the plugin's `preview.png`. The shell scripts are
  checked with `shellcheck` in `tests/run-headless.sh`.
- **v1.5.1**: the pulse of a white or yellow dot now moves in 10
  steps a second instead of on every frame. It looks the same and costs
  less: measured on one machine with one pulsing dot, the bar process went
  from about 12 % to about 3 % of one CPU core, Hyprland from about 5 % to
  about 3 %. Way back to the smooth pulse: `git revert 576ee2f`, then
  `bin/omarchy-workspace-dots-sync --force`.
- **v1.5.0**: an Omarchy shell plugin that installs with two
  commands and without `sudo`. `omarchy plugin add` clones the repo (plugin
  id `dabu333.workspace-dots`, `manifest.json`); `install.sh` builds the
  widget and adds the hooks. Everything runs from the plugin folder: the
  helper, the widget builder and the sounds are no longer copied to
  `/usr/local`, so `omarchy plugin update` updates them too. `install.sh`
  asks before it changes `~/.claude/settings.json` (`--yes` skips the
  question); on "no" it leaves the file alone and prints the block to paste.
  `uninstall.sh` needs no `sudo` either. An older install is moved over by
  the same two commands. New: "Feedback welcome" and issue templates.
- **v1.4.0**: no more dots stuck on white. One record
  per claude process: `/clear` replaces the old session's record instead of
  leaving an orphan. A session with no hook event for 60 minutes shows green.
  The helper waits up to 5 s for the lock instead of 1 s and logs every write
  it drops to `~/.local/state/omarchy/agent-alert.log`. A write reuses the
  window of its own claude process instead of asking `hyprctl` again
  (23–28 ms instead of 33–38 ms). The herdr logic lives in `lib/herdr.sh`.
  The bar starts the helper with `Quickshell.execDetached`, and the patch to
  the stock widget is two one-line insertions.
- **v1.3.0**: works on Omarchy 4.5, where every monitor has its own
  block of ten workspaces. The plugin no longer keeps a copy of
  the stock widget: `omarchy-workspace-dots-sync` builds it from the
  installed one plus `plugin/workspaces-dots.patch`, after every `omarchy
  update` and at every login, and falls back to the stock widget with a
  notification when the patch no longer fits. All of the stock widget's
  features stay: per-monitor blocks, guest workspaces, layout glyph,
  wheel. The dot logic is `plugin/AgentAlerts.js` with node unit tests.
- **v1.2.0**: green, red and yellow play herdr's sounds (see
  [Sound](README.md#sound)),
  except for sessions in herdr, which plays its own. A permission prompt's
  yellow is written in 86 ms instead of 243 ms (median at load ~4): the
  helper starts 11 programs to write it instead of 46.
- **v1.1.1** — GitHub release "Version 1.1.1": yellow turns white as soon
  as a question is answered; white while background subagents or shells
  still run, green once the last has reported back; yellow until every open
  prompt is answered, a background agent's included; green stays green when
  Claude Code's prompt suggestion tries a tool; a terminal started from a
  herdr pane lights its own pill. Tests: `tests/replay.sh` replays 14 hook traces of real
  sessions and `tests/capture.sh` records more; `tests/herdr.sh` runs a
  real session in herdr; the bar tests run on any number of monitors and
  open their windows directly on workspaces off screen.
- **v1.1** — GitHub release "Version 1.1": per-session records with window
  addresses, the prompt state machine ([docs/install.md](docs/install.md)), ten hooks, per-session
  acknowledgement, symlink-safe installer, `tests/`.
- **v1.0** — GitHub release "Version 1", kept as a fallback. To go back:

  v1.0 predates the plugin manifest: first run `uninstall.sh` and
  `omarchy plugin remove dabu333.workspace-dots`, then:

```bash
git clone -b v1.0 https://github.com/Dabu333/omarchy-workspace-dots.git ~/.local/share/omarchy-workspace-dots && rm -f ~/.local/state/omarchy/agent-alerts.json && ~/.local/share/omarchy-workspace-dots/install.sh
```

  The state file must go: v1.0 keeps one record per workspace and shows
  nothing for v1.1's per-session records. To return, run v1.0's
  `uninstall.sh` from `~/.local/share/omarchy-workspace-dots`, then the two
  install commands in the [README](README.md#install).

## Verified on

- **v1.6.0**: Omarchy 4.6.1-1 / Hyprland 0.57.2 / Quickshell 0.3.2 / Claude
  Code 2.1.341, terminal `foot`, with two monitors: the five real-bar tests,
  `tests/run-headless.sh` (installer included) and
  `omarchy plugin validate .`.
- **v1.5.2**: the widget, the helper and the hooks differ from v1.5.1 only in
  comments; `tests/run-headless.sh` (installer included) on Omarchy 4.6.1-1 /
  Claude Code 2.1.341.
- **v1.5.1**: Omarchy 4.6.0-1 / Hyprland 0.57.2 / Quickshell 0.3.2 / Claude
  Code 2.1.337, terminal `foot`.
- **v1.5.0**: the same stack, and installed by the README alone on a fresh
  Omarchy 4.6.1 in a virtual machine.
- **v1.4.0**: Omarchy 4.5.0-3 / Hyprland 0.56.2 / Quickshell 0.3.2 / Claude
  Code 2.1.336, terminal `foot`, with two monitors (each bar shows its own
  block of workspaces, the second monitor's 11–20 as pills 1–10) and with
  the `herdr` multiplexer (herdr 0.9.5).
- **v1.3.0**: the same stack with Claude Code 2.1.319.
- **v1.2.0**: Omarchy 4.0.4 / Hyprland 0.56.2 / Quickshell 0.3.1 / Claude
  Code 2.1.288, with and without the `herdr` multiplexer (herdr 0.8.2); it
  does not work on Omarchy 4.5.
- **v1.1.1**: the same stack with Claude Code 2.1.284.
- **v1.1**: Omarchy 4.0.2 / Claude Code 2.1.258.
- **v1.0**: Omarchy 4.0.0.alpha / Claude Code 2.1.241.
