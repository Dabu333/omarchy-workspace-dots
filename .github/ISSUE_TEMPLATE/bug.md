---
name: Bug
about: A dot or a sound did something you did not expect
title: ''
labels: bug
---

**What the dot did**
<!-- e.g. "stayed white after Claude had finished" -->

**What you expected**

**How to see it again**
<!-- the steps, as far as you know them -->

**Versions**
- Omarchy (`omarchy version`):
- Claude Code (`claude --version`):
- Codex (`codex --version`), if the dot belongs to a Codex session:
- ai_dots (`jq -r .version ~/.config/omarchy/plugins/dabu333.workspace-dots/manifest.json`):
- Terminal (foot, alacritty, kitty, ghostty, …):
- Multiplexer, if any (tmux, herdr, …):
- Monitors:

**State at that moment** (optional, helps a lot)
<!-- output of: cat ~/.local/state/omarchy/agent-alerts.json
     It holds workspace numbers, session ids and process ids. Remove what you do not want to share. -->
