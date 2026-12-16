# Tests

Everything under `tests/` is bash + jq, exits 0 when every assertion holds
and prints the first failing one otherwise. They test the checkout's helper;
`WSDOTS_HELPER=~/.config/omarchy/plugins/dabu333.workspace-dots/bin/omarchy-agent-alert` tests the installed one instead.
`tests/run-headless.sh` runs the eight suites that need no bar, window or agent session
(node, sync, install, helper, stress, replay, codex, calibration; ~150 s). Before them it runs
`shellcheck` over the shell scripts if that is installed, a check for developers
that the plugin itself never needs. None of the suites needs
`sudo`, and none touches your real state file unless it says "real bar".

| Script | What it checks | Needs | Time |
|---|---|---|---|
| `node --test tests/agent-alerts.test.js` | the dot logic in `plugin/AgentAlerts.js`: state per workspace id in any monitor's block and on guest workspaces, severity, closed and half-created windows, acknowledgement, visible workspaces with a scratchpad, the state file and theme parsers | `node` | 0.1 s |
| `tests/sync.sh` | `omarchy-workspace-dots-sync` against a scratch home: the patch fits the **installed** stock widget (red = upstream drift, before you notice it), a first build, no rebuild without a change, an upstream change elsewhere comes along, an upstream change at an anchor and a QML error after the restart both end on the stock widget with a notification | `patch`; fake `omarchy`/`notify-send`/`quickshell` | 1 s |
| `tests/install.sh` | `install.sh` / `uninstall.sh` against a scratch home with a symlinked `settings.json` and fake `sudo`/`omarchy`/`hyprctl`/`claude`: backups next to the link target only when something changes (newest 2 kept), the question before `settings.json` changes (n, Enter, y, `--yes`, no terminal), a foreign hook in a group of ours and a foreign hook that wraps the helper survive, the hook forms older releases wrote taken out, the widget built into the plugin's `build/`, no call of `sudo`, a refusal without the plugin folder and one when run from another folder, an old `<user>.workspaces` plugin swapped for this one, a live state file and a helper's staged file left byte for byte by the installer with no lock held, a missing state file created with mode 600, the uninstaller removing state only under the helper's lock (busy: nothing removed, the `rm -f` command printed; no state directory: skipped), a manifest without an id refused before anything is removed, a change to `settings.json` made while the question waits kept, the user's own `.bak` files left when backups are pruned, a backup that cannot be written (a `cp` that refuses the file) ending installer and uninstaller with an error while `settings.json` and Codex's `hooks.json` (holding only ours, holding more) stay byte-identical and the older backups stay; Codex's `hooks.json` with a fake `codex` (untouched without Codex; created with the nine entries and mode 600; ours appended last next to foreign hooks, which keep their places; entries of ours out of their place out, a wrapper of the helper kept; a second run byte-identical; n and y; a file that is no hooks file left byte-identical; the uninstaller removing exactly ours, and the file, after a backup, when nothing else is left, but not a file holding only a wrapper of the helper; `$CODEX_HOME`) | `jq`, `flock`, `patch`, `script` | 66 s |
| `tests/helper.sh` | the helper's state machine with crafted hook payloads (batch race, subagents, fingerprints, `idle_prompt`, background tasks, prompts of background agents, Claude Code's own agents, compact, acknowledgement, window resolution with several windows and with an inherited `$HERDR_SOCKET_PATH` against a fake herdr, prune, fast path, which state changes ring which sound, silence in herdr, a detached player that holds neither the hook nor the lock, at most 9 programs started for a permission prompt, a 724 KB Write payload in under 3 s, the state file's mode 600, a notification type matched as one exact word, one record per claude process and `/clear` with background work, a busy lock waited for 5 s and then logged, the log cut only under the lock, no lock file created, a command hidden in a record's `at` not run, a record whose `at` is not a plain number pruned, and written anew when it is the session's own, the record key `claude:<session id>` with and without `--agent`, an unknown agent and a bad session id dropped with one log line, a state file as v1.6.2 left it, and the adapters checked to define and nothing else) | any terminal; `python3` for the herdr case (skipped without) | 41 s ¹ |
| `tests/stress.sh` | three sessions × thirty events at once: never torn JSON, fast path counted, no temp files, no lock file; prints the timing baseline | any terminal | 1 s |
| `tests/replay.sh` | the helper replays 16 hook traces of real sessions (`tests/fixtures/`, Claude Code 2.1.284 and 2.1.336) and must hold five invariants after every event: no stale yellow, no false "finished", no lost yellow, no false white, one record per process | any terminal | 25 s |
| `tests/codex.sh` | the Codex adapter and its wiring: the nine entries of `hooks/codex-hooks.json` hash to their frozen values, computed as Codex 0.175.0 computes them (a changed entry would make every user review the hook again); three hook traces of real Codex sessions (`tests/fixtures/codex/`) replayed with the five invariants of `tests/replay.sh` checked after every event; crafted payloads for what no trace holds (batch siblings, two subagents ending in either order, a subagent that reports no end, calls outside the event table) | `sha256sum` | 2 s |
| `tests/calibration.sh` | the calibration of `tests/bar-dots.sh` from lists of green blobs of a real bar: the dot that comes and goes with the scratch window is measured; a pill that turns green by itself during the run (your own session finishing), one that is green all the time and one that loses its green are not taken for it; two pills measured at the same place are reported | nothing | 0.1 s |
| `tests/move.sh` | real bar: a dot follows a moved scratch window and vanishes with a closed one, read from screenshots of the focused monitor's bar (the window opens directly on a workspace off screen) | running bar, `grim`, `magick`, `foot`; two of the first five workspaces of the focused monitor's block that no monitor shows and whose pills show no dot; any number of monitors | 8 s |
| `tests/blocks.sh` | real bar: on every connected monitor's bar, a session on a workspace of that monitor's block lights the right pill green (e.g. ws 11 → pill "1" on the second monitor) and the dot goes with the window | as `tests/move.sh`, per monitor | 15 s |
| `tests/multi.sh` | real bar: most pressing state wins, three headless `claude -p` sessions in one window, per-session acknowledgement (moves your focus away and back for ~1 s; every monitor ends on the workspace it showed) | as above, one such workspace, plus `claude` and the installed helper | 19 s |
| `tests/herdr.sh` | real bar: an interactive Claude session in a `herdr` pane (a herdr session of its own, `wsdots-herdr`) lights the pill of every window attached to herdr's server, not only the window that started it; once that window has closed, the other one alone; `/exit` clears the dot (both windows open directly on workspaces off screen) | as `tests/move.sh`, plus `herdr`, `claude` and the installed helper | 31 s |
| `tests/hooks.sh` | a real interactive Claude session in a pseudo-terminal: batch with a slow approval, deny with a message, Esc, `/exit` | `claude`, `python3`, a terminal in the shell's ancestry | 45 s |
| `tests/capture.sh <scenario>` | records a new trace for `tests/replay.sh` from a real interactive Claude session in a pseudo-terminal (eight scenarios); asserts nothing about the helper; costs one short sonnet session | `claude`, `python3` | 20 s – 3 min |

¹ Measured at load ~4; about 11 s of it is the sound cases' fixed waiting.

`tests/hooks.sh` has one timing assertion: the record is yellow 300 ms
after the PermissionRequest. The helper writes it in 86 ms (median of 30 at
load ~4), and the test passed at load 5. `tests/helper.sh` has one too: the
hook must return within 1 s while its sound plays (86 ms at load ~4). `tests/hooks.sh` and `tests/herdr.sh`
mark their scratch directory as trusted in `~/.claude.json` while they run
(an interactive session there would ask first) and remove that entry at the
end. `tests/bar-dots.sh` is the screenshot reader the bar tests share; it
reads the bar of the monitor it was calibrated on (`tests/bar-dots.sh
calibrate [monitor]`, default the focused one) and takes Hyprland's
workspace ids (`tests/bar-dots.sh 12` prints the dot state of pill "2" on the
second monitor). The calibration takes for a pill's dot the green blob that
is there only while the scratch window sits on that pill, so a session of
yours that finishes during the run does not disturb it; should two pills
still come out at the same place, it fails and writes nothing. Every window the bar
tests open, the calibration's scratch window included, opens directly on a
workspace that no monitor shows; one shows on your screen only while
`tests/multi.sh` has moved your focus to it. A failing
`tests/replay.sh` names the trace; `tests/fixtures/README.md` describes each
scenario and which commit made it pass.
