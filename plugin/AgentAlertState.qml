import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import qs.Commons as Commons
import "AgentAlerts.js" as AgentAlerts

// The Claude Code state of every workspace, for the workspace widget's pills.
//
// bin/omarchy-agent-alert in the plugin folder (driven by Claude Code hooks) records
// per-session state in agent-alerts.json, with the address of the terminal
// window each session runs in. This item watches that file, maps each window
// to the workspace showing it right now (a moved window takes its dot along,
// a closed one loses it), and answers per workspace id:
//
//   stateFor(id)      "" | "running" | "input" | "done" | "error"
//   colorFor(state)   white (bar foreground) | yellow | green | red (bar urgent)
//   pulseFor(state)   1.0, or the shared slow (running) / fast (input) pulse,
//                     stepped at 10 Hz
//   tooltipFor(state) "Claude working" | "Claude needs input" | ...
//
// It also acknowledges finished sessions: when a workspace leaves the screen
// (no monitor shows it any more), the done/error records shown on it are
// hidden at once and the helper is asked to delete exactly those records.
//
// It knows nothing about pills, labels or monitor blocks: the stock widget
// owns those, and workspaces-dots.patch only asks this item per workspace id.
// The logic itself is in AgentAlerts.js, tested under node.
Item {
  id: root
  visible: false

  // The helper, in the plugin folder that `omarchy plugin add` made (the id
  // is manifest.json's).
  readonly property string helper: Quickshell.env("HOME")
    + "/.config/omarchy/plugins/dabu333.workspace-dots/bin/omarchy-agent-alert"

  // The bar the widget sits on, for its colours (Color's when there is none).
  property var bar: null

  function stateFor(id) { return AgentAlerts.stateOn(root.summary, id) }

  function colorFor(state) {
    if (state === "input") return root.yellow
    if (state === "error") return root.bar ? root.bar.urgent : Commons.Color.urgent
    if (state === "done") return root.green
    return root.bar ? root.bar.foreground : Commons.Color.foreground
  }

  function pulseFor(state) {
    if (state === "input") return root.fastPulse
    if (state === "running") return root.slowPulse
    return 1.0
  }

  function tooltipFor(state) {
    if (state === "input") return "Claude needs input"
    if (state === "error") return "Claude failed"
    if (state === "done") return "Claude finished"
    if (state === "running") return "Claude working"
    return ""
  }

  // --- state file -----------------------------------------------------------

  readonly property string alertsPath:
    (Quickshell.env("XDG_STATE_HOME") || Quickshell.env("HOME") + "/.local/state") + "/omarchy/agent-alerts.json"

  property var sessions: ({})
  property string sessionsText: ""
  // { sid: at }: acknowledged done/error records, hidden before the
  // (fire-and-forget) helper call deletes them.
  property var acked: ({})

  function readSessions(text) {
    if (text === root.sessionsText) return
    root.sessionsText = text
    var parsed = AgentAlerts.parseSessions(text)
    if (parsed === null) {
      console.warn("omarchy-workspace-dots", "Ignoring bad alert file", root.alertsPath)
      return
    }
    root.sessions = parsed
    root.acked = AgentAlerts.pruneAcked(root.acked, parsed)
  }

  FileView {
    id: alertsFile
    path: root.alertsPath
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: root.readSessions(String(text()))
    onLoadFailed: { root.sessionsText = ""; root.sessions = ({}) }
  }

  // Cheap self-heal in case a directory-watch event is missed.
  Timer {
    interval: 2000
    running: true
    repeat: true
    onTriggered: alertsFile.reload()
  }

  // Every window as { address, workspaceId }. Read inside the summary
  // binding, so a window that opens, closes or moves re-evaluates it
  // (Quickshell updates HyprlandToplevel.workspace on movewindowv2).
  function toplevels() {
    var values = Hyprland.toplevels.values, out = []
    for (var i = 0; i < values.length; i++) {
      var t = values[i]
      if (!t) continue
      out.push({ address: t.address, workspaceId: t.workspace ? t.workspace.id : null })
    }
    return out
  }

  // Epoch seconds, a minute at a time: the running ceiling (AgentAlerts.js)
  // needs a clock in the summary binding.
  property int now: Math.floor(Date.now() / 1000)
  Timer {
    interval: 60000
    running: true
    repeat: true
    onTriggered: root.now = Math.floor(Date.now() / 1000)
  }

  readonly property var summary: AgentAlerts.summarize(root.sessions, root.toplevels(), root.acked, root.now)

  // --- theme colours --------------------------------------------------------

  // Color exposes only foreground/background/accent/urgent/muted, so yellow
  // and green come from the theme's colors.toml.
  property color yellow: AgentAlerts.FALLBACK_YELLOW
  property color green: AgentAlerts.FALLBACK_GREEN

  function readTheme(text) {
    var colors = AgentAlerts.parseThemeColors(text)
    root.yellow = colors.yellow
    root.green = colors.green
  }

  FileView {
    id: themeFile
    path: Commons.Color.currentThemePath + "/colors.toml"
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: root.readTheme(String(text()))
    onLoadFailed: root.readTheme("")
  }

  // A theme switch also reaches the shell over IPC; reload then too, so the
  // dots never lag behind the rest of the bar.
  Connections {
    target: Commons.Color
    function onShellValuesChanged() { themeFile.reload() }
  }

  // --- pulses ---------------------------------------------------------------

  // Two shared values, so every pulsing dot breathes in unison and a pill
  // rebuilt by the widget's Repeater never restarts out of phase. One timer
  // samples both sine curves ten times a second: the eye sees the same
  // breathing as with a per-frame animation, and the bar is redrawn 10 times
  // a second instead of on every frame. The phase comes from the clock.
  //   slow (running): 1.0 -> 0.4 -> 1.0 in 1400 ms
  //   fast (input):   1.0 -> 0.4 -> 1.0 in 700 ms
  property real fastPulse: 1.0
  property real slowPulse: 1.0

  Timer {
    interval: 100
    repeat: true
    running: root.summary.input || root.summary.running
    onTriggered: {
      var t = Date.now()
      root.slowPulse = 0.7 + 0.3 * Math.cos(2 * Math.PI * (t % 1400) / 1400)
      root.fastPulse = 0.7 + 0.3 * Math.cos(2 * Math.PI * (t % 700) / 700)
    }
    onRunningChanged: if (!running) { root.fastPulse = 1.0; root.slowPulse = 1.0 }
  }

  // --- acknowledging on leaving the screen ----------------------------------

  // What each monitor shows. A binding, so it follows every activeWorkspace
  // change, including the corrections the stock widget asks Hyprland for.
  readonly property var monitors: {
    var values = Hyprland.monitors.values, out = []
    for (var i = 0; i < values.length; i++) {
      var m = values[i]
      if (!m) continue
      out.push({ name: m.name, activeWorkspaceId: m.activeWorkspace ? m.activeWorkspace.id : null })
    }
    return out
  }
  onMonitorsChanged: Qt.callLater(root.checkVisible)

  property var lastVisible: []
  property var monitorMemory: ({})

  function checkVisible() {
    var visible = AgentAlerts.visibleWorkspaces(root.monitors, root.monitorMemory)
    root.monitorMemory = visible.memory
    var left = AgentAlerts.leftScreen(root.lastVisible, visible.ids)
    root.lastVisible = visible.ids
    for (var i = 0; i < left.length; i++)
      root.acknowledge(AgentAlerts.finishedOn(left[i], root.sessions, root.toplevels(), root.acked, root.now))
  }

  Component.onCompleted: {
    var visible = AgentAlerts.visibleWorkspaces(root.monitors, {})
    root.monitorMemory = visible.memory
    root.lastVisible = visible.ids
  }

  property var pendingClear: []

  function acknowledge(records) {
    if (records.length === 0) return
    var next = {}
    for (var sid in root.acked) next[sid] = root.acked[sid]
    for (var i = 0; i < records.length; i++) {
      next[records[i].sid] = records[i].at
      root.pendingClear.push(records[i])
    }
    root.acked = next
    clearDebounce.restart()
  }

  Timer {
    id: clearDebounce
    interval: 250
    // Quickshell starts the helper itself, detached, with argv and no shell
    // in between: nothing to quote, and nothing needed from the bar object.
    onTriggered: {
      var items = root.pendingClear, seen = {}
      root.pendingClear = []
      for (var i = 0; i < items.length; i++) {
        var key = items[i].sid + "@" + items[i].at
        if (seen[key]) continue
        seen[key] = true
        Quickshell.execDetached([root.helper, "clear",
                                 "--sid", String(items[i].sid), "--at", String(items[i].at)])
      }
    }
  }
}
