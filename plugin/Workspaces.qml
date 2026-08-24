import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import qs.Commons
import qs.Ui

// Workspace pills with an alert badge for Claude Code sessions.
//
// ~/.local/bin/omarchy-agent-alert (driven by Claude Code hooks) records
// per-session state into agent-alerts.json. A pill whose workspace hosts a
// session that is blocked ("input") or finished ("done") takes colour and
// grows a breathing dot until you focus that workspace.
BarWidget {
  id: root
  moduleName: "omarchy.workspaces"

  readonly property string alertsPath: {
    var state = Quickshell.env("XDG_STATE_HOME")
    if (!state || state === "") state = Quickshell.env("HOME") + "/.local/state"
    return state + "/omarchy/agent-alerts.json"
  }

  // Last successfully parsed { sessionId: {ws, state, at, pid} }.
  property var alertMap: ({})
  // { wsId: epochMillis } — a record only counts if it is newer than the
  // moment the workspace was last focused. Lets the widget clear instantly
  // without waiting for the (fire-and-forget) helper to rewrite the file.
  property var dismissedAt: ({})

  readonly property bool hasInputAlert: root.anyAlert("input")
  readonly property bool hasDoneAlert: root.anyAlert("done")

  function parse(content) {
    try {
      var parsed = JSON.parse(String(content || ""))
      if (parsed && typeof parsed === "object" && parsed.sessions && typeof parsed.sessions === "object")
        root.alertMap = parsed.sessions
    } catch (e) {
      console.warn("dabutz.workspaces", "Ignoring bad alert file", root.alertsPath, e)
    }
  }

  function recordCounts(rec, id) {
    if (!rec || rec.ws !== id) return false
    if (rec.state !== "input" && rec.state !== "done") return false
    var dismissed = root.dismissedAt[id]
    if (dismissed !== undefined && (rec.at || 0) * 1000 <= dismissed) return false
    return true
  }

  // "" / "done" / "input", aggregated by max severity across sessions.
  function alertFor(id) {
    var result = ""
    var map = root.alertMap
    for (var sid in map) {
      var rec = map[sid]
      if (!root.recordCounts(rec, id)) continue
      if (rec.state === "input") return "input"
      result = "done"
    }
    return result
  }

  function anyAlert(state) {
    var map = root.alertMap
    for (var sid in map) {
      var rec = map[sid]
      if (rec && rec.state === state && root.recordCounts(rec, rec.ws)) return true
    }
    return false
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

  FileView {
    id: alertsFile
    path: root.alertsPath
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: root.parse(text())
    onLoadFailed: root.alertMap = ({})
  }

  // Cheap self-heal in case a directory-watch event is missed.
  Timer {
    interval: 2000
    running: true
    repeat: true
    onTriggered: alertsFile.reload()
  }

  // Two shared pulse drivers so every alerting pill breathes in unison and
  // delegate rebuilds (workspaceIds() returns a fresh array) never restart
  // a per-pill animation out of phase.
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
    running: root.hasDoneAlert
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

        bar: root.bar
        text: focused ? "\uDB85\uDCFB" : (modelData === 10 ? "0" : String(modelData))
        active: alerting
        // Static: the label's own 160 ms colour Behavior fades it in.
        activeColor: alert === "input" ? (bar ? bar.urgent : Color.urgent) : Color.accent
        opacity: occupied || focused || alerting ? 1 : 0.5
        tooltipText: alert === "input" ? "Claude needs input"
                   : (alert === "done" ? "Claude finished" : "")
        horizontalMargin: 6
        verticalPadding: 6
        fixedWidth: root.vertical ? root.barSize : Style.space(20)
        fixedHeight: root.barSize
        onPressed: function() { root.focusWorkspace(modelData) }

        // Edge-triggered: focusing an alerting workspace dismisses it.
        onFocusedChanged: {
          if (focused && alerting) root.dismiss(modelData)
        }

        Rectangle {
          readonly property real pulse: pill.alert === "input" ? root.fastPulse : root.slowPulse
          visible: pill.alerting
          width: Style.space(4)
          height: width
          radius: width / 2
          antialiasing: true
          color: pill.activeColor
          anchors.horizontalCenter: parent.horizontalCenter
          anchors.bottom: parent.bottom
          anchors.bottomMargin: Style.space(2)
          transformOrigin: Item.Center
          opacity: pulse
          scale: 0.5 + pulse * 0.5   // 1.0 <-> 0.7
        }
      }
    }
  }
}
