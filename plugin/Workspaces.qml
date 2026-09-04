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
//   done     green  (theme colors.toml) static      gone when you leave the workspace
//   error    red    (bar.urgent)        static      gone when you leave the workspace
//
// Dots show on the focused workspace too. When several sessions share a
// workspace the pill shows the most pressing one: input > error > done > running.
BarWidget {
  id: root
  moduleName: "omarchy.workspaces"

  readonly property string alertsPath: {
    var state = Quickshell.env("XDG_STATE_HOME")
    if (!state || state === "") state = Quickshell.env("HOME") + "/.local/state"
    return state + "/omarchy/agent-alerts.json"
  }

  // Last successfully parsed { sid: {state, at, pid, ws: [..], win: [..]} }.
  property var alertMap: ({})
  property string alertText: ""
  // { wsId: epochMillis } — a done/error record only counts if it is newer
  // than the moment the workspace was last left. Lets the widget clear
  // instantly without waiting for the (fire-and-forget) helper to rewrite
  // the file. running/input are never dismissed this way.
  property var dismissedAt: ({})

  readonly property var severity: ({ input: 4, error: 3, done: 2, running: 1 })

  // One derived value for everything the pills need. It reads alertMap,
  // dismissedAt, the toplevel list and each toplevel's address and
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
      if (parsed && typeof parsed === "object" && parsed.sessions && typeof parsed.sessions === "object")
        root.alertMap = parsed.sessions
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

  function recordCounts(rec, id) {
    if (rec.state === "done" || rec.state === "error") {
      var dismissed = root.dismissedAt[id]
      if (dismissed !== undefined && (rec.at || 0) * 1000 <= dismissed) return false
    }
    return true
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
      var wss = root.workspacesOf(rec, toplevels)
      for (var i = 0; i < wss.length; i++) {
        var id = wss[i]
        if (!root.recordCounts(rec, id)) continue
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

  function dismiss(id) {
    var next = {}
    for (var k in root.dismissedAt) next[k] = root.dismissedAt[k]
    next[id] = Date.now()
    root.dismissedAt = next
    pendingClear.push(id)
    clearDebounce.restart()
  }

  property var pendingClear: []

  Timer {
    id: clearDebounce
    interval: 250
    onTriggered: {
      if (!root.bar) return
      var ids = root.pendingClear
      root.pendingClear = []
      var seen = {}
      for (var i = 0; i < ids.length; i++) {
        if (seen[ids[i]]) continue
        seen[ids[i]] = true
        root.bar.run("omarchy-agent-alert clear --ws " + Util.shellQuote(String(ids[i])))
      }
    }
  }

  // Focus-leave dismissal, tracked here rather than per pill: the Repeater
  // rebuilds its delegates whenever Hyprland.workspaces.values changes, which
  // often coincides with a focus change, and a per-pill onFocusedChanged can
  // be lost in that rebuild. done/error on the workspace you just left are
  // acknowledged; running/input are left alone.
  property int lastFocusedId: -1

  function focusedId() {
    return Hyprland.focusedWorkspace !== null ? Hyprland.focusedWorkspace.id : -1
  }

  Component.onCompleted: root.lastFocusedId = root.focusedId()

  Connections {
    target: Hyprland
    function onFocusedWorkspaceChanged() {
      var prev = root.lastFocusedId
      var cur = root.focusedId()
      root.lastFocusedId = cur
      if (prev < 0 || prev === cur) return
      var a = root.alertFor(prev)
      if (a === "done" || a === "error") root.dismiss(prev)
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
