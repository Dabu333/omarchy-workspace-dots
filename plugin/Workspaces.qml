import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import qs.Commons
import qs.Ui

// Workspace pills with a status light for Claude Code sessions.
//
// /usr/local/bin/omarchy-agent-alert (driven by Claude Code hooks) records
// per-session state into agent-alerts.json, together with the address(es) of
// the terminal window the session runs in. The pill of the workspace that
// currently shows that window grows a dot in its top-left corner, so a moved
// window takes its dot along and a closed window loses it, with no hook
// event in between:
//
//   running  white  (bar foreground)   slow pulse  gone at the next state change
//   input    yellow (theme colors.toml) fast pulse  gone once Claude gets its answer
//   done     green  (theme colors.toml) static      gone once its workspace left the screen
//   error    red    (bar.urgent)        static      gone once its workspace left the screen
//
// Dots show on the focused workspace too. When several sessions share a
// workspace the pill shows the most pressing one: input > error > done > running.
// A finished session is acknowledged on its own: when the workspace showing
// it drops out of the set of visible workspaces (one per monitor; special
// workspaces do not count), exactly that record is hidden and the helper is
// asked to delete exactly that record. Other sessions on the same workspace,
// and a finished window moved onto a workspace you already left, keep their
// dot.
BarWidget {
  id: root
  moduleName: "omarchy.workspaces"

  readonly property string alertsPath: {
    var state = Quickshell.env("XDG_STATE_HOME")
    if (!state || state === "") state = Quickshell.env("HOME") + "/.local/state"
    return state + "/omarchy/agent-alerts.json"
  }

  // Last successfully parsed { sid: {state, at, pid, ws: [..], win: [..], tool} }.
  property var alertMap: ({})
  property string alertText: ""
  // { sid: at } — the done/error record of session sid written at `at` has
  // been acknowledged. Hides it instantly, without waiting for the
  // (fire-and-forget) helper to delete it, and hides nothing else: a newer
  // record of the same session has a different `at`, another session has a
  // different key. running/input are never acknowledged.
  property var acked: ({})

  readonly property var severity: ({ input: 4, error: 3, done: 2, running: 1 })

  // One derived value for everything the pills need. It reads alertMap,
  // acked, the toplevel list and each toplevel's address and
  // workspace, so it re-evaluates on a file change, a window open/close and
  // a window move (Quickshell updates HyprlandToplevel.workspace on
  // movewindowv2).
  readonly property var alerts: root.computeAlerts()
  readonly property bool hasInputAlert: root.alerts.input
  readonly property bool hasRunningAlert: root.alerts.running

  // Theme colours. Color exposes only foreground/background/accent/urgent/
  // muted, so yellow and green are read from the theme's colors.toml with the
  // same line regex Color.loadColors uses. Fallbacks are Tokyo Night.
  property color yellow: "#e0af68"
  property color green: "#9ece6a"

  function parseThemeColors(content) {
    var lines = String(content || "").split("\n")
    var y = "", g = ""
    for (var i = 0; i < lines.length; i++) {
      var m = lines[i].match(/^\s*([A-Za-z0-9_-]+)\s*=\s*["']?(#[0-9A-Fa-f]{6})/)
      if (!m) continue
      if (m[1] === "yellow") y = m[2]
      else if (m[1] === "green") g = m[2]
    }
    root.yellow = y.length > 0 ? y : "#e0af68"
    root.green = g.length > 0 ? g : "#9ece6a"
  }

  FileView {
    id: themeFile
    path: Color.currentThemePath + "/colors.toml"
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: root.parseThemeColors(text())
    onLoadFailed: root.parseThemeColors("")
  }

  // A theme switch replaces colors.toml (the file watch usually catches it)
  // and tells the shell over IPC, which reassigns Color.shellValues. Reload
  // on that too so the dots never lag behind the rest of the bar.
  Connections {
    target: Color
    function onShellValuesChanged() { themeFile.reload() }
  }

  function parse(content) {
    var text = String(content || "")
    if (text === root.alertText) return
    root.alertText = text
    try {
      var parsed = JSON.parse(text)
      if (parsed && typeof parsed === "object" && parsed.sessions && typeof parsed.sessions === "object") {
        root.alertMap = parsed.sessions
        root.pruneAcked()
      }
    } catch (e) {
      console.warn("dabutz.workspaces", "Ignoring bad alert file", root.alertsPath, e)
    }
  }

  // Where a record shows right now: the workspaces of the live toplevels
  // whose address is in rec.win. A record with addresses but no live window
  // (terminal closed, session killed) shows nowhere; only a record without
  // addresses falls back to the workspace stored at write time.
  function workspacesOf(rec, toplevels) {
    var wins = rec.win
    if (!wins || wins.length === 0) {
      if (Array.isArray(rec.ws)) return rec.ws
      return typeof rec.ws === "number" ? [rec.ws] : []
    }
    var ids = []
    for (var i = 0; i < toplevels.length; i++) {
      var t = toplevels[i]
      if (!t || wins.indexOf(t.address) === -1) continue
      var ws = t.workspace   // null for a moment while a window is created
      if (ws === null || ws === undefined) continue
      if (ids.indexOf(ws.id) === -1) ids.push(ws.id)
    }
    return ids
  }

  function isFinished(rec) {
    return rec.state === "done" || rec.state === "error"
  }

  // A done/error record is hidden iff it is the exact record that was
  // acknowledged (same session, same write time).
  function recordCounts(rec, sid) {
    if (root.isFinished(rec) && root.acked[sid] === rec.at) return false
    return true
  }

  // Forget acknowledgements of sessions the file no longer has.
  function pruneAcked() {
    var next = {}, changed = false
    for (var sid in root.acked) {
      if (root.alertMap[sid] !== undefined) next[sid] = root.acked[sid]
      else changed = true
    }
    if (changed) root.acked = next
  }

  // { byWs: {wsId: state}, input: bool, running: bool } — the highest-
  // severity state per workspace over all sessions shown there.
  function computeAlerts() {
    var byWs = {}, input = false, running = false
    var map = root.alertMap
    var toplevels = Hyprland.toplevels.values
    for (var key in map) {
      var rec = map[key]
      if (!rec || root.severity[rec.state] === undefined) continue
      if (!root.recordCounts(rec, key)) continue
      var wss = root.workspacesOf(rec, toplevels)
      for (var i = 0; i < wss.length; i++) {
        var id = wss[i]
        if (rec.state === "input") input = true
        else if (rec.state === "running") running = true
        var cur = byWs[id]
        if (cur === undefined || root.severity[rec.state] > root.severity[cur]) byWs[id] = rec.state
      }
    }
    return { byWs: byWs, input: input, running: running }
  }

  // "" or the highest-severity state among the sessions on workspace id.
  function alertFor(id) {
    var state = root.alerts.byWs[id]
    return state === undefined ? "" : state
  }

  // Acknowledge every finished session shown on workspace id right now.
  function dismiss(id) {
    var map = root.alertMap
    var toplevels = Hyprland.toplevels.values
    var next = null
    for (var sid in map) {
      var rec = map[sid]
      if (!rec || !root.isFinished(rec) || root.acked[sid] === rec.at) continue
      if (root.workspacesOf(rec, toplevels).indexOf(id) === -1) continue
      if (next === null) {
        next = {}
        for (var k in root.acked) next[k] = root.acked[k]
      }
      next[sid] = rec.at
      pendingClear.push({ sid: sid, at: rec.at })
    }
    if (next === null) return
    root.acked = next
    clearDebounce.restart()
  }

  property var pendingClear: []

  Timer {
    id: clearDebounce
    interval: 250
    onTriggered: {
      if (!root.bar) return
      var items = root.pendingClear
      root.pendingClear = []
      var seen = {}
      for (var i = 0; i < items.length; i++) {
        var key = items[i].sid + "@" + items[i].at
        if (seen[key]) continue
        seen[key] = true
        root.bar.run("omarchy-agent-alert clear --sid " + Util.shellQuote(String(items[i].sid))
                     + " --at " + Util.shellQuote(String(items[i].at)))
      }
    }
  }

  // Dismissal on leaving the screen, tracked here rather than per pill: the
  // Repeater rebuilds its delegates whenever Hyprland.workspaces.values
  // changes, which often coincides with a focus change, and a per-pill
  // handler can be lost in that rebuild.
  //
  // "On screen" is the set of active workspaces over all monitors, not the
  // focused workspace: focusing another monitor leaves the first one's
  // workspace visible, so nothing on it is acknowledged. A special workspace
  // (scratchpad) covers a monitor without replacing its workspace; while one
  // is shown the monitor keeps the last ordinary workspace it had, so
  // toggling it neither acknowledges nor swallows anything.
  property var lastVisible: []
  // { monitorName: wsId } — last ordinary workspace seen on each monitor.
  property var monitorWs: ({})

  function visibleIds() {
    var ids = [], mem = root.monitorWs
    var monitors = Hyprland.monitors.values
    for (var i = 0; i < monitors.length; i++) {
      var m = monitors[i]
      if (!m) continue
      var ws = m.activeWorkspace
      var id = (ws !== null && ws !== undefined && ws.id > 0) ? ws.id : mem[m.name]
      if (id === undefined) continue
      mem[m.name] = id
      if (ids.indexOf(id) === -1) ids.push(id)
    }
    return ids
  }

  function checkVisible() {
    var prev = root.lastVisible
    var cur = root.visibleIds()
    root.lastVisible = cur
    for (var i = 0; i < prev.length; i++) {
      var id = prev[i]
      if (cur.indexOf(id) !== -1) continue
      var a = root.alertFor(id)
      if (a === "done" || a === "error") root.dismiss(id)
    }
  }

  Component.onCompleted: root.lastVisible = root.visibleIds()

  // Quickshell updates HyprlandMonitor.activeWorkspace from these events
  // (and refreshes its monitor list on the last two); re-read the set once
  // that has settled.
  Connections {
    target: Hyprland
    function onRawEvent(event) {
      var n = event.name
      if (n === "workspacev2" || n === "focusedmonv2" || n === "focusedmon"
          || n === "moveworkspacev2" || n === "monitoradded" || n === "monitorremoved")
        Qt.callLater(root.checkVisible)
    }
  }

  FileView {
    id: alertsFile
    path: root.alertsPath
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: root.parse(text())
    onLoadFailed: { root.alertText = ""; root.alertMap = ({}) }
  }

  // Cheap self-heal in case a directory-watch event is missed.
  Timer {
    interval: 2000
    running: true
    repeat: true
    onTriggered: alertsFile.reload()
  }

  // Two shared pulse drivers so every pulsing pill breathes in unison and
  // delegate rebuilds (workspaceIds() returns a fresh array) never restart
  // a per-pill animation out of phase. done/error dots do not pulse.
  property real fastPulse: 1.0
  property real slowPulse: 1.0

  SequentialAnimation on fastPulse {
    running: root.hasInputAlert
    loops: Animation.Infinite
    alwaysRunToEnd: true
    NumberAnimation { from: 1.0; to: 0.4; duration: 350; easing.type: Easing.InOutSine }
    NumberAnimation { from: 0.4; to: 1.0; duration: 350; easing.type: Easing.InOutSine }
  }

  SequentialAnimation on slowPulse {
    running: root.hasRunningAlert
    loops: Animation.Infinite
    alwaysRunToEnd: true
    NumberAnimation { from: 1.0; to: 0.4; duration: 700; easing.type: Easing.InOutSine }
    NumberAnimation { from: 0.4; to: 1.0; duration: 700; easing.type: Easing.InOutSine }
  }

  function workspaceById(id) {
    var values = Hyprland.workspaces.values
    for (var i = 0; i < values.length; i++) {
      if (values[i].id === id) return values[i]
    }

    return null
  }

  function workspaceIds() {
    var ids = [1, 2, 3, 4, 5]
    var values = Hyprland.workspaces.values

    for (var i = 0; i < values.length; i++) {
      var id = values[i].id
      if (id > 0 && id <= 10 && ids.indexOf(id) === -1) ids.push(id)
    }

    ids.sort(function(left, right) { return left - right })
    return ids
  }

  function focusWorkspace(id) {
    if (!root.bar) return
    root.bar.run("hyprctl dispatch " + Util.shellQuote("hl.dsp.focus({ workspace = \"" + id + "\" })"))
  }

  readonly property real trailingGap: root.vertical ? 0 : Style.spaceReal(1.5)

  implicitWidth: grid.implicitWidth + trailingGap
  implicitHeight: grid.implicitHeight

  GridLayout {
    id: grid
    anchors.fill: parent
    anchors.rightMargin: root.trailingGap
    columns: root.vertical ? 1 : root.workspaceIds().length
    columnSpacing: root.vertical ? 0 : Style.space(1)
    rowSpacing: root.vertical ? Style.space(2) : 0

    Repeater {
      model: root.workspaceIds()

      WidgetButton {
        id: pill
        required property int modelData

        readonly property var workspace: root.workspaceById(modelData)
        readonly property bool occupied: workspace !== null && workspace.toplevels.values.length > 0
        readonly property bool focused: Hyprland.focusedWorkspace !== null && Hyprland.focusedWorkspace.id === modelData

        readonly property string alert: root.alertFor(modelData)
        readonly property bool alerting: alert !== ""
        readonly property color alertColor: alert === "input" ? root.yellow
                                          : alert === "error" ? (bar ? bar.urgent : Color.urgent)
                                          : alert === "done" ? root.green
                                          : (bar ? bar.foreground : Color.foreground)

        bar: root.bar
        text: focused ? "\uDB85\uDCFB" : (modelData === 10 ? "0" : String(modelData))
        // The label takes the state colour for input/done/error; merely
        // running leaves the workspace number alone.
        active: alerting && alert !== "running"
        // Static: the label's own 160 ms colour Behavior fades it in.
        activeColor: alertColor
        opacity: occupied || focused || alerting ? 1 : 0.5
        tooltipText: alert === "input" ? "Claude needs input"
                   : alert === "error" ? "Claude failed"
                   : alert === "done" ? "Claude finished"
                   : alert === "running" ? "Claude working" : ""
        horizontalMargin: 6
        verticalPadding: 6
        fixedWidth: root.vertical ? root.barSize : Style.space(20)
        fixedHeight: root.barSize
        onPressed: function() { root.focusWorkspace(modelData) }

        Rectangle {
          readonly property real pulse: pill.alert === "input" ? root.fastPulse
                                      : pill.alert === "running" ? root.slowPulse
                                      : 1.0
          visible: pill.alerting
          width: Style.space(4)
          height: width
          radius: width / 2
          antialiasing: true
          color: pill.alertColor
          anchors.left: parent.left
          anchors.top: parent.top
          anchors.leftMargin: Style.space(2)
          anchors.topMargin: Style.space(2)
          transformOrigin: Item.Center
          opacity: pulse
          scale: 0.5 + pulse * 0.5   // 1.0 <-> 0.7
        }
      }
    }
  }
}
