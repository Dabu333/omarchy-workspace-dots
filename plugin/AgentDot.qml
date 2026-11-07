import QtQuick
import qs.Commons

// The status light in a pill's top-left corner. Invisible for "".
Rectangle {
  // The AgentAlertState that knows colours and pulses, and this pill's state.
  property var alerts: null
  property string alert: ""

  readonly property real pulse: alerts ? alerts.pulseFor(alert) : 1.0

  visible: alerts !== null && alert !== ""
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
