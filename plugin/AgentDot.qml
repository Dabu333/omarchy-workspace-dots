import QtQuick
import qs.Commons

// A pill's Claude Code status: the light in its top-left corner, and the
// pill's own label colour and tooltip. Placed as a direct child of the
// stock widget's pill (a WidgetButton) by workspaces-dots.patch, which only
// hands it the AgentAlertState and that workspace's state. Invisible, and
// the pill left exactly as stock, for "".
Rectangle {
  id: dot
  // The AgentAlertState that knows colours and pulses, and this pill's state.
  property var alerts: null
  property string alert: ""

  readonly property real pulse: alerts ? alerts.pulseFor(alert) : 1.0
  readonly property bool shown: alerts !== null && alert !== ""

  // The label takes the state's colour while the session waits, finished or
  // failed; "running" keeps the stock label and only pulses the light. When
  // a Binding is off, the pill's own value comes back.
  Binding { target: dot.parent; property: "active"; value: true; when: dot.shown && dot.alert !== "running" }
  Binding { target: dot.parent; property: "activeColor"; value: dot.alerts ? dot.alerts.colorFor(dot.alert) : "transparent"; when: dot.shown }
  Binding { target: dot.parent; property: "tooltipText"; value: dot.alerts ? dot.alerts.tooltipFor(dot.alert) : ""; when: dot.shown }

  visible: shown
  width: Style.space(4)
  height: width
  radius: width / 2
  antialiasing: true
  color: alerts ? alerts.colorFor(alert) : "transparent"
  anchors.left: parent.left
  anchors.top: parent.top
  anchors.leftMargin: Style.space(2)
  anchors.topMargin: Style.space(2)
  transformOrigin: Item.Center
  opacity: pulse
  scale: 0.5 + pulse * 0.5   // 1.0 <-> 0.7
}
