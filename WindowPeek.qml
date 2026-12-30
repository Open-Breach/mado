import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons

// The window whose preview the pointer is on, shown in full where it is, above
// the others. It is a live picture laid over the screen: the windows
// themselves are not raised, focused or moved, so there is nothing to put back
// when the pointer leaves.
PanelWindow {
  id: peek

  property var dock: null

  readonly property var target: dock ? dock.peekWindow : null
  readonly property var handle: target ? target.handle : null
  readonly property var monitor: handle ? handle.monitor : null
  readonly property var geometry: handle && handle.lastIpcObject ? handle.lastIpcObject : ({})
  // Lists from Hyprland are not JavaScript arrays, so Array.isArray says no.
  readonly property bool placed: !!monitor && !!geometry.at && !!geometry.size && geometry.size[0] > 0 && geometry.size[1] > 0

  // On the screen the window is on.
  screen: {
    var screens = Quickshell.screens
    for (var i = 0; i < screens.length; i++)
      if (monitor && screens[i].name === monitor.name) return screens[i]
    return screens.length > 0 ? screens[0] : null
  }

  // Hyprland draws no picture of a window that is off the screen.
  visible: !!target && !dock.outOfSight(target)
  color: "transparent"
  // The outline of a dock being moved has this name too, and Omarchy keeps
  // Hyprland from animating it.
  WlrLayershell.namespace: "omarchy-dock-preview"
  // Under the dock, which goes to the layer above while its previews are open.
  WlrLayershell.layer: WlrLayer.Top
  WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
  exclusionMode: ExclusionMode.Ignore
  // The pointer goes through it.
  mask: Region {}

  anchors {
    top: true
    bottom: true
    left: true
    right: true
  }

  // What is behind steps back a little.
  Rectangle {
    anchors.fill: parent
    color: Util.alpha(Commons.Color.background, 0.35)
  }

  // Where the window is on its screen; one whose place is not known goes in
  // the middle.
  Item {
    id: place
    x: peek.placed ? peek.geometry.at[0] - peek.monitor.x : Math.round((peek.width - width) / 2)
    y: peek.placed ? peek.geometry.at[1] - peek.monitor.y : Math.round((peek.height - height) / 2)
    width: peek.placed ? peek.geometry.size[0] : Math.round(peek.width * 0.6)
    height: peek.placed ? peek.geometry.size[1] : Math.round(peek.height * 0.6)

    ScreencopyView {
      id: view
      anchors.centerIn: parent
      captureSource: peek.target ? peek.target.toplevel : null
      live: true
      paintCursor: false
      constraintSize: Qt.size(place.width, place.height)
    }

    Rectangle {
      readonly property int edge: Math.max(2, Style.normalBorderWidth)
      anchors.fill: view.hasContent ? view : place
      anchors.margins: -edge
      color: "transparent"
      radius: Style.cornerRadius
      border.color: Commons.Color.accent
      border.width: edge
    }
  }
}
