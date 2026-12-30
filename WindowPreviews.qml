import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Live pictures of one app's windows, in a row (or a column, beside a vertical
// dock). A click on one brings that window forward; the cross, or a middle
// click, closes it.
BorderSurface {
  id: previews

  // The dock's item for the app: { key, windows: [{ address, minimized, toplevel }] }.
  property var item: null
  property var dock: null
  property bool vertical: false
  property color textColor: Commons.Color.popups.text
  // The room there is along the dock, which the cards share.
  property real room: 0

  readonly property bool hovered: hover.hovered
  readonly property var windows: item ? onScreenOrder(item.windows) : []
  readonly property int count: windows.length

  readonly property int cardGap: Style.spacing.sm
  readonly property int cardPadding: Style.spacing.md
  readonly property int titleHeight: Style.spacing.popupRowHeight
  // A card shrinks to share the room, down to a size that still says
  // something; past that, the row scrolls.
  readonly property int fullWidth: Style.space(220)
  readonly property int leastWidth: Style.space(130)
  readonly property real innerRoom: Math.max(0, room - contentLeftInset - contentRightInset)
  readonly property int cardWidth: vertical ? fullWidth
    : Math.max(leastWidth, Math.min(fullWidth, Math.floor((innerRoom + cardGap) / Math.max(1, count)) - cardGap))
  readonly property int cardHeight: titleHeight + pictureHeight + cardPadding
  readonly property int pictureHeight: Math.round((cardWidth - cardPadding * 2) * 10 / 16)
  readonly property int cardLength: vertical ? cardHeight : cardWidth
  readonly property real rowLength: Math.min(count * (cardLength + cardGap) - cardGap, innerRoom)

  signal picked(var window)
  signal closeRequested(var window)
  signal recenterRequested(var window)
  signal cardEntered(string address)
  signal cardLeft(string address)

  // As they are on the screen, from left to right, the upper one first where
  // two share a column. Windows on workspaces that are not showing follow, by
  // workspace, and minimized ones, which have no place, come last.
  function onScreenOrder(list) {
    var placed = list.map(function(window, index) {
      var handle = window.handle
      var workspace = handle ? handle.workspace : null
      var monitor = handle ? handle.monitor : null
      var showing = !!workspace && !!monitor && !!monitor.activeWorkspace && monitor.activeWorkspace.id === workspace.id
      var at = handle && handle.lastIpcObject ? handle.lastIpcObject.at : null
      return {
        window: window,
        rank: [
          window.minimized ? 2 : showing ? 0 : 1,
          // The scratchpad's id is below zero; it goes after the numbered ones.
          showing || !workspace ? 0 : workspace.id > 0 ? workspace.id : 1e9,
          at ? at[0] : 0,
          at ? at[1] : 0,
          index
        ]
      }
    })
    placed.sort(function(a, b) {
      for (var i = 0; i < a.rank.length; i++)
        if (a.rank[i] !== b.rank[i]) return a.rank[i] - b.rank[i]
      return 0
    })
    return placed.map(function(entry) { return entry.window })
  }

  // Cards are kept by address, so one window opening or closing does not
  // restart the pictures of the others. The rest is read afresh from here.
  function windowAt(address) {
    for (var i = 0; i < windows.length; i++)
      if (windows[i].address === address) return windows[i]
    return null
  }

  width: contentLeftInset + contentRightInset + (vertical ? cardWidth : Math.max(0, rowLength))
  height: contentTopInset + contentBottomInset + (vertical ? Math.max(0, rowLength) : cardHeight)
  padding: Style.spacing.sm

  HoverHandler { id: hover }

  ListView {
    id: list

    x: previews.contentLeftInset
    y: previews.contentTopInset
    width: previews.width - previews.contentLeftInset - previews.contentRightInset
    height: previews.height - previews.contentTopInset - previews.contentBottomInset
    orientation: previews.vertical ? ListView.Vertical : ListView.Horizontal
    spacing: previews.cardGap
    clip: true
    interactive: false
    // Nothing out of sight is captured.
    cacheBuffer: 0

    model: ScriptModel {
      objectProp: "address"
      values: previews.visible ? previews.windows.map(function(window) { return { address: window.address } }) : []
    }

    delegate: Card {}

    // The wheel scrolls the row, whichever way it runs.
    WheelHandler {
      acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
      onWheel: function(event) {
        var delta = event.angleDelta.y || event.angleDelta.x
        if (previews.vertical) {
          list.contentY = Util.clamp(list.contentY - delta, 0, Math.max(0, list.contentHeight - list.height))
        } else {
          list.contentX = Util.clamp(list.contentX - delta, 0, Math.max(0, list.contentWidth - list.width))
        }
      }
    }
  }

  component Card: Rectangle {
    id: card

    required property var modelData
    readonly property var window: previews.windowAt(modelData.address)
    readonly property var toplevel: window ? window.toplevel : null
    readonly property bool active: !!toplevel && toplevel.activated
    readonly property bool hot: cardHover.hovered
    // The layout places a tiled window, and there is no centering it, unless it
    // is tiled by itself among floating ones.
    readonly property bool stuck: !!window && !window.minimized && !!previews.dock && previews.dock.tiledAmongFloating(window)
    readonly property bool movable: stuck || (!!window && !window.minimized && !!previews.dock && previews.dock.floats(window))
    readonly property bool misplaced: movable && (stuck || previews.dock.misplaced(window))
    onHotChanged: {
      if (hot) {
        previews.cardEntered(modelData.address)
      } else {
        previews.cardLeft(modelData.address)
      }
    }
    Component.onDestruction: if (hot) previews.cardLeft(modelData.address)

    width: previews.cardWidth
    height: previews.cardHeight
    radius: Style.cornerRadius
    color: hot ? Style.hoverFill : active ? Style.selectedFill : "transparent"

    HoverHandler { id: cardHover }

    MouseArea {
      id: cardMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      acceptedButtons: Qt.LeftButton | Qt.MiddleButton
      onClicked: function(event) {
        if (!card.window) return
        if (event.button === Qt.MiddleButton) previews.closeRequested(card.window)
        else previews.picked(card.window)
      }
    }

    // Brings the window to the middle of the screen. It stands out where the
    // window is partly off the screen, larger than it, or tiled among floating
    // ones.
    Rectangle {
      id: centerButton
      visible: card.movable && (card.hot || card.misplaced)
      anchors.left: parent.left
      anchors.leftMargin: Style.spacing.xs
      y: closeButton.y
      width: closeButton.width
      height: width
      radius: Style.cornerRadius
      color: card.misplaced ? previews.textColor : centerMouse.containsMouse ? Style.hoverFill : "transparent"

      Text {
        anchors.centerIn: parent
        textFormat: Text.PlainText
        text: "\uf047"
        color: card.misplaced ? Commons.Color.background : previews.textColor
        font.family: Style.font.family
        font.pixelSize: Style.font.bodySmall
      }

      MouseArea {
        id: centerMouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: if (card.window) previews.recenterRequested(card.window)
      }
    }

    Text {
      // Moves over for the arrows while they are there.
      anchors.left: parent.left
      anchors.right: closeButton.left
      anchors.leftMargin: centerButton.visible ? centerButton.x + centerButton.width + Style.spacing.sm : previews.cardPadding
      Behavior on anchors.leftMargin { NumberAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic } }
      height: previews.titleHeight
      verticalAlignment: Text.AlignVCenter
      textFormat: Text.PlainText
      text: card.toplevel ? (card.toplevel.title || card.toplevel.appId) : ""
      elide: Text.ElideRight
      color: previews.textColor
      font.family: Style.font.family
      font.pixelSize: Style.font.bodySmall
    }

    Rectangle {
      id: closeButton
      anchors.right: parent.right
      anchors.rightMargin: Style.spacing.xs
      y: Math.round((previews.titleHeight - height) / 2)
      width: previews.titleHeight - Style.spacing.md
      height: width
      radius: Style.cornerRadius
      color: closeMouse.containsMouse ? Style.hoverFill : "transparent"
      opacity: card.hot ? 1 : 0

      Text {
        anchors.centerIn: parent
        textFormat: Text.PlainText
        text: "✕"
        color: previews.textColor
        font.family: Style.font.family
        font.pixelSize: Style.font.bodySmall
      }

      MouseArea {
        id: closeMouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: if (card.window) previews.closeRequested(card.window)
      }
    }

    Item {
      id: picture
      x: previews.cardPadding
      y: previews.titleHeight
      width: card.width - previews.cardPadding * 2
      height: previews.pictureHeight

      // Until the first frame comes, and for a window that gives none, the
      // card shows where the picture goes.
      Rectangle {
        anchors.fill: parent
        visible: !view.hasContent
        radius: Style.cornerRadius
        color: Style.normalFill

        Text {
          anchors.centerIn: parent
          visible: !!card.window && !!previews.dock && previews.dock.outOfSight(card.window)
          textFormat: Text.PlainText
          text: "Off screen"
          color: previews.textColor
          font.family: Style.font.family
          font.pixelSize: Style.font.bodySmall
        }
      }

      ScreencopyView {
        id: view
        anchors.centerIn: parent
        captureSource: card.toplevel
        live: true
        paintCursor: false
        // Drawn larger and brought down with mipmaps: straight to this size, the
        // text in a window turns to grain.
        constraintSize: Qt.size(picture.width / scale, picture.height / scale)
        scale: 0.25
        layer.enabled: true
        layer.smooth: true
        layer.mipmap: true
        // A minimized window is dimmed, to tell it from those on show.
        opacity: card.window && card.window.minimized ? 0.55 : 1
      }
    }
  }
}
