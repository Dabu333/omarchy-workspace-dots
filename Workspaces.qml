import QtQuick
import Quickshell
import Quickshell.Io
import qs.Ui

// Workspace Dots: the bar's entry point. It draws nothing itself. It loads
// the widget that omarchy-workspace-dots-sync builds into build/ (Omarchy's
// stock workspace widget plus plugin/workspaces-dots.patch), and Omarchy's
// stock widget unchanged while build/ is empty, so the bar always has
// workspaces. build/ is git-ignored: `omarchy plugin update` stays a clean
// fast-forward.
BarWidget {
  id: root

  readonly property url built: Qt.resolvedUrl("build/Workspaces.qml")
  readonly property url stock: "file://" + (Quickshell.env("OMARCHY_PATH") || "/usr/share/omarchy")
    + "/shell/plugins/bar/widgets/Workspaces.qml"

  // Read once, synchronously, only to learn whether the build exists.
  FileView {
    id: probe
    path: String(root.built).replace(/^file:\/\//, "")
    blockLoading: true
    printErrors: false
  }

  implicitWidth: widget.item ? widget.item.implicitWidth : 0
  implicitHeight: widget.item ? widget.item.implicitHeight : 0

  // The bar calls this on every copy of the widget (BarWidget.broadcast).
  function refresh() { if (widget.item && typeof widget.item.refresh === "function") widget.item.refresh() }

  Loader {
    id: widget
    anchors.fill: parent
    source: probe.loaded ? root.built : root.stock
  }

  // What the bar injects into this item goes on to the loaded widget.
  Binding { target: widget.item; property: "bar"; value: root.bar; when: widget.item !== null }
  Binding { target: widget.item; property: "moduleName"; value: root.moduleName; when: widget.item !== null }
  Binding { target: widget.item; property: "settings"; value: root.settings; when: widget.item !== null }
  Binding { target: widget.item; property: "fixedEdge"; value: root.fixedEdge; when: widget.item !== null }
  Binding { target: widget.item; property: "inTraySection"; value: root.inTraySection; when: widget.item !== null }
  Binding { target: widget.item; property: "underFullscreen"; value: root.underFullscreen; when: widget.item !== null }
}
