import QtQuick
import qs.config

// Inline action feedback with an optional undo affordance.
//
// The host owns the latest message, undo availability, and expiry. This leaf
// only renders what it is given and reports the two user intents:
//
//   LauncherActionFeedback {
//     visible: host.feedbackVisible
//     message: host.feedbackMessage
//     undoAvailable: host.undoAvailable
//     undoLabel: "Undo"
//     shortcut: host.undoShortcut       // "" means no hint at all
//     dismissible: host.feedbackDismissible
//     onUndoRequested: host.undoLastAction()
//     onDismissed: host.clearFeedback()
//   }
//
// The shortcut keycaps are rendered only when the host supplies `shortcut`;
// the host must already handle that shortcut. The leaf never invents or
// advertises a binding on its own. It also has no timer and clears no state:
// when the host decides the feedback has expired, it hides this item or clears
// undoAvailable.
Item {
  id: root

  // ─── Public API ────────────────────────────────────────────────────────────

  property string message: ""
  property bool undoAvailable: false
  property bool dismissible: false
  property string undoLabel: "Undo"
  property string shortcut: ""

  signal undoRequested()
  signal dismissed()

  readonly property string displayMessage: String(root.message || "")
    .replace(/[\r\n\u2028\u2029]+/g, " ").trim()

  readonly property var shortcutKeys: {
    var source = String(root.shortcut || "").replace(/\s+/g, " ").trim()
    if (source === "") return []
    var parts = source.split(/[\s+]+/)
    var keys = []
    for (var i = 0; i < parts.length && keys.length < 4; i++) {
      if (parts[i] !== "") keys.push(parts[i])
    }
    return keys
  }

  function requestUndo() {
    if (!root.undoAvailable) return
    root.undoRequested()
  }

  function dismiss() {
    root.dismissed()
  }

  // ─── Metrics ───────────────────────────────────────────────────────────────
  //
  // Width drives type and spacing. Height only tightens the internals, so a
  // host binding height to implicitHeight cannot create a loop.

  readonly property bool compact: root.width > 0 && root.width < Constants.scaledFont(300)
  readonly property bool tiny: root.width > 0 && root.width < Constants.scaledFont(210)
  readonly property bool short: root.height > 0 && root.height < root.preferredHeight - Constants.scaledFont(2)

  readonly property int horizontalPadding: root.tiny ? Constants.scaledFont(8)
    : root.compact ? Constants.scaledFont(10) : Constants.scaledFont(12)
  readonly property int verticalPadding: root.short ? Constants.scaledFont(3)
    : root.compact ? Constants.scaledFont(5) : Constants.scaledFont(6)
  readonly property int itemGap: root.compact ? Constants.scaledFont(6) : Constants.scaledFont(8)
  readonly property int buttonPadding: root.compact ? Constants.scaledFont(8) : Constants.scaledFont(10)
  readonly property int buttonHeight: Math.max(Constants.scaledFont(19),
    Math.min(root.short ? Constants.scaledFont(20) : Constants.scaledFont(26),
      root.height > 0 ? Math.max(Constants.scaledFont(19), root.height - root.verticalPadding * 2)
        : Constants.scaledFont(26)))
  readonly property int keycapHeight: Math.max(16, Math.ceil(Constants.fontBodySmall) + Constants.scaledFont(5))
  readonly property int keycapRadius: Math.max(3, Constants.scaledFont(4))
  readonly property int keycapPadding: Constants.scaledFont(7)
  readonly property int messageSize: root.compact ? Constants.fontBodySmall : Constants.fontBody
  readonly property int buttonSize: Constants.fontBodySmall

  readonly property bool showUndo: root.undoAvailable
  readonly property bool showShortcut: root.showUndo && !root.compact && root.shortcutKeys.length > 0
  readonly property bool showDismiss: root.dismissible

  readonly property int _preferredPadding: root.compact ? Constants.scaledFont(5) : Constants.scaledFont(6)
  readonly property int _preferredMessageHeight: Math.max(Constants.scaledFont(14),
    Math.ceil((root.compact ? Constants.fontBodySmall : Constants.fontBody) * 1.4))
  readonly property int preferredHeight: Math.max(Constants.scaledFont(34),
    root._preferredMessageHeight + root._preferredPadding * 2)

  implicitWidth: Constants.scaledFont(380)
  implicitHeight: root.preferredHeight
  clip: true

  Accessible.role: Accessible.AlertMessage
  Accessible.name: root.displayMessage
  Accessible.description: root.undoAvailable
    ? root.undoLabel + (root.shortcutKeys.length > 0 ? ", " + root.shortcutKeys.join(" ") : "")
    : ""

  // ─── Theme ─────────────────────────────────────────────────────────────────

  function mixColor(from, to, amount) {
    return Qt.rgba(from.r + (to.r - from.r) * amount,
                   from.g + (to.g - from.g) * amount,
                   from.b + (to.b - from.b) * amount,
                   from.a + (to.a - from.a) * amount)
  }

  readonly property color secondaryText: root.mixColor(Colors.darkForeground, Colors.foreground, 0.5)
  readonly property color surfaceColor: root.mixColor(Colors.background, Colors.foreground, 0.04)
  readonly property color outlineColor: root.mixColor(Colors.background, Colors.foreground, 0.28)
  readonly property color keycapColor: Qt.rgba(Colors.foreground.r, Colors.foreground.g, Colors.foreground.b, 0.09)
  readonly property color buttonColor: Qt.rgba(Colors.accent.r, Colors.accent.g, Colors.accent.b, 0.13)
  readonly property color buttonHoverColor: Qt.rgba(Colors.accent.r, Colors.accent.g, Colors.accent.b, 0.22)
  readonly property color buttonBorder: Qt.rgba(Colors.accent.r, Colors.accent.g, Colors.accent.b, 0.45)

  // ─── Surface ───────────────────────────────────────────────────────────────

  Rectangle {
    anchors.fill: parent
    radius: Math.max(5, Constants.scaledFont(7))
    color: root.surfaceColor
    border.width: 1
    border.color: root.outlineColor
  }

  // ─── Message ───────────────────────────────────────────────────────────────

  Text {
    id: messageText

    anchors.left: parent.left
    anchors.leftMargin: root.horizontalPadding
    anchors.right: actionsRow.left
    anchors.rightMargin: actionsRow.width > 0 ? root.itemGap : 0
    anchors.verticalCenter: parent.verticalCenter
    text: root.displayMessage
    color: Colors.foreground
    font.family: Constants.fontFamily
    font.pixelSize: root.messageSize
    textFormat: Text.PlainText
    renderType: Text.NativeRendering
    elide: Text.ElideRight
    Accessible.ignored: true
  }

  // ─── Actions ───────────────────────────────────────────────────────────────

  Row {
    id: actionsRow

    anchors.right: parent.right
    anchors.rightMargin: root.horizontalPadding
    anchors.verticalCenter: parent.verticalCenter
    width: implicitWidth
    height: Math.max(root.buttonHeight, root.keycapHeight)
    spacing: root.itemGap

    Rectangle {
      id: undoButton

      objectName: "undoButton"

      anchors.verticalCenter: parent.verticalCenter
      visible: root.showUndo
      width: Math.max(Constants.scaledFont(48),
        undoText.implicitWidth + root.buttonPadding * 2)
      height: root.buttonHeight
      radius: Math.max(4, Constants.scaledFont(5))
      color: undoMouse.containsMouse ? root.buttonHoverColor : root.buttonColor
      border.width: undoButton.activeFocus ? 2 : 1
      border.color: undoButton.activeFocus ? Colors.accent : root.buttonBorder
      activeFocusOnTab: true

      Accessible.role: Accessible.Button
      Accessible.name: root.undoLabel
      Accessible.description: root.shortcutKeys.length > 0
        ? root.shortcutKeys.join(" ") : ""
      Accessible.onPressAction: root.requestUndo()

      Keys.onPressed: function(event) {
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter
            || event.key === Qt.Key_Space) {
          event.accepted = true
          root.requestUndo()
        }
      }

      Text {
        id: undoText

        anchors.centerIn: parent
        text: root.undoLabel
        color: Colors.brightForeground
        font.family: Constants.fontFamily
        font.pixelSize: root.buttonSize
        textFormat: Text.PlainText
        renderType: Text.NativeRendering
        Accessible.ignored: true
      }

      MouseArea {
        id: undoMouse

        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.requestUndo()
      }
    }

    Row {
      id: shortcutRow

      anchors.verticalCenter: parent.verticalCenter
      visible: root.showShortcut
      height: root.keycapHeight
      spacing: Constants.scaledFont(4)

      Repeater {
        model: root.showShortcut ? root.shortcutKeys : []

        delegate: Rectangle {
          required property string modelData

          anchors.verticalCenter: parent.verticalCenter
          width: Math.max(root.keycapHeight, keyText.implicitWidth + root.keycapPadding)
          height: root.keycapHeight
          radius: root.keycapRadius
          color: root.keycapColor

          Text {
            id: keyText

            anchors.centerIn: parent
            text: parent.modelData
            color: Colors.foreground
            font.family: Constants.fontFamily
            font.pixelSize: Constants.fontBodySmall
            textFormat: Text.PlainText
            renderType: Text.NativeRendering
          }
        }
      }
    }

    Item {
      id: dismissButton

      objectName: "dismissButton"

      anchors.verticalCenter: parent.verticalCenter
      visible: root.showDismiss
      width: root.buttonHeight
      height: root.buttonHeight
      activeFocusOnTab: true

      Accessible.role: Accessible.Button
      Accessible.name: "Dismiss"
      Accessible.onPressAction: root.dismiss()

      Keys.onPressed: function(event) {
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter
            || event.key === Qt.Key_Space) {
          event.accepted = true
          root.dismiss()
        }
      }

      Rectangle {
        anchors.fill: parent
        radius: Math.max(4, Constants.scaledFont(5))
        color: "transparent"
        border.width: dismissButton.activeFocus ? 1 : 0
        border.color: root.buttonBorder
      }

      Text {
        anchors.centerIn: parent
        text: "\u00D7"
        color: dismissMouse.containsMouse ? Colors.brightForeground : root.secondaryText
        font.family: Constants.fontFamily
        font.pixelSize: Constants.fontSubtitle
        textFormat: Text.PlainText
        renderType: Text.NativeRendering
        Accessible.ignored: true
      }

      MouseArea {
        id: dismissMouse

        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.dismiss()
      }
    }
  }
}
