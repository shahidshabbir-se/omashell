import QtQuick
import qs.config

                                                                                   
                                                                              
                                                                              
                                                                              
                                                                               
                                                                            
                                                                              
                                                                              
                                                                               

Item {
  id: root

  property var currentRow: null
  property string identityText: "omashell"
  property string primaryActionLabel: ""
  property string shortPrimaryActionLabel: ""

                                                                        
                                                              
  property bool activationAvailable: true
  property string activationShortcut: "\u21B5"

                                                                           
                                                                         
  property bool actionsAvailable: false
  property string actionShortcut: ""

  signal actionRequested()

  // Quiet footer text uses the same lifted caption tone as the rest of the
  // launcher so it stays legible on both themes.
  function mixColor(from, to, amount) {
    return Qt.rgba(from.r + (to.r - from.r) * amount,
                   from.g + (to.g - from.g) * amount,
                   from.b + (to.b - from.b) * amount,
                   from.a + (to.a - from.a) * amount)
  }

  readonly property color secondaryText: root.mixColor(Colors.darkForeground, Colors.foreground, 0.5)

  readonly property bool compact: root.width > 0 && root.width < Constants.scaledFont(380)
  readonly property bool minimal: root.width > 0 && root.width < Constants.scaledFont(220)
  readonly property bool tiny: root.width > 0 && root.width < Constants.scaledFont(170)

  readonly property int horizontalPadding: root.compact ? Constants.scaledFont(8) : Constants.scaledFont(12)
  readonly property int verticalPadding: Math.max(8, Math.round(Constants.fontBody * 0.75))
  readonly property int groupGap: Math.max(8, Constants.scaledFont(10))
  readonly property int itemGap: Math.max(4, Constants.scaledFont(4))
  readonly property int labelGap: Math.max(6, Constants.scaledFont(8))
  readonly property int keycapPadding: Constants.scaledFont(10)
  readonly property int keycapHeight: Math.max(18, Math.ceil(Constants.fontBodySmall) + Constants.scaledFont(7))
  readonly property int keycapRadius: Math.max(4, Constants.scaledFont(5))
  readonly property int actionsHitSlop: Math.max(4, Constants.scaledFont(6))
  readonly property real keycapFillOpacity: 0.10

  readonly property bool hasPrimary: root.currentRow !== null && root.currentRow !== undefined && root.activationAvailable
  readonly property bool hasActions: root.actionsAvailable
  readonly property bool hasContent: root.hasPrimary || root.hasActions
  readonly property bool showPrimaryKeycap: root.hasPrimary && !root.compact
    && String(root.activationShortcut || "").trim() !== ""

  readonly property string primaryLabel: root.primaryActionLabel || root.actionLabel(root.currentRow, false)
  readonly property string primaryText: root.minimal
    ? root.shortPrimaryActionLabel || root.actionLabel(root.currentRow, true)
    : root.primaryLabel

  readonly property var actionKeys: {
    var source = String(root.actionShortcut || "").replace(/\s+/g, " ").trim()
    if (source === "") return []
    var parts = source.split(/[\s+]+/)
    var keys = []
    for (var i = 0; i < parts.length && keys.length < 4; i++) {
      if (parts[i] !== "") keys.push(parts[i])
    }
    return keys
  }
  readonly property bool showActionKeys: root.hasActions && !root.compact && root.actionKeys.length > 0

  clip: true
  implicitWidth: Constants.scaledFont(420)
  implicitHeight: Math.max(Constants.scaledFont(32),
    Math.ceil(Math.max(identityRow.implicitHeight, rightGroup.implicitHeight) + root.verticalPadding * 2))

  function actionLabel(row, short) {
    if (!row) return ""
    var type = String(row.type || "")
    if (short) return type === "Command" ? "Run" : "Open"
    if (type === "Application") return "Open Application"
    if (type === "Menu") return "Open Menu"
    if (type === "Command") return "Run"
    if (type === "Window") return "Switch"
    return "Open"
  }

  Rectangle {
    anchors.fill: parent
    color: Qt.rgba(Colors.foreground.r, Colors.foreground.g, Colors.foreground.b, 0.045)
  }

  Rectangle {
    anchors.left: parent.left
    anchors.right: parent.right
    anchors.top: parent.top
    height: 1
    color: Qt.rgba(Colors.foreground.r, Colors.foreground.g, Colors.foreground.b, 0.10)
  }

  Row {
    id: identityRow

    anchors.left: parent.left
    anchors.leftMargin: root.horizontalPadding
    anchors.verticalCenter: parent.verticalCenter
    spacing: Math.max(5, Constants.scaledFont(7))

    Item {
      id: identityMark

      anchors.verticalCenter: parent.verticalCenter
      width: Constants.scaledFont(14)
      height: width
      visible: !root.tiny
      Accessible.ignored: true

      Rectangle {
        anchors.fill: parent
        radius: Math.max(2, Constants.scaledFont(3))
        color: "transparent"
        border.width: 1
        border.color: Qt.rgba(Colors.accent.r, Colors.accent.g, Colors.accent.b, 0.65)
      }

      Rectangle {
        anchors.centerIn: parent
        width: Math.max(3, Math.round(parent.width * 0.28))
        height: width
        radius: 1
        color: Qt.rgba(Colors.accent.r, Colors.accent.g, Colors.accent.b, 0.85)
      }
    }

    Text {
      id: identityLabel

      anchors.verticalCenter: parent.verticalCenter
      width: root.width > 0
        ? Math.min(implicitWidth, Math.max(0, root.width - root.horizontalPadding * 2
            - identityMark.width - identityRow.spacing
            - (rightGroup.visible ? rightGroup.width + root.groupGap : 0)))
        : implicitWidth
      visible: !root.minimal && width > 0
      text: root.identityText
      color: root.secondaryText
      font.family: Constants.fontFamily
      font.pixelSize: Constants.fontBodySmall
      textFormat: Text.PlainText
      renderType: Text.NativeRendering
      elide: Text.ElideRight
    }
  }

  Row {
    id: rightGroup

    anchors.right: parent.right
    anchors.rightMargin: root.horizontalPadding
    anchors.verticalCenter: parent.verticalCenter
    spacing: root.groupGap
    visible: root.hasContent

    Row {
      id: primaryGroup

      anchors.verticalCenter: parent.verticalCenter
      spacing: root.labelGap
      visible: root.hasPrimary

      Text {
        id: primaryLabelText

        anchors.verticalCenter: parent.verticalCenter
        text: root.primaryText
        color: Colors.foreground
        font.family: Constants.fontFamily
        font.pixelSize: Constants.fontBodySmall
        textFormat: Text.PlainText
        renderType: Text.NativeRendering
        elide: Text.ElideRight
      }

      Rectangle {
        id: primaryKeycap

        anchors.verticalCenter: parent.verticalCenter
        visible: root.showPrimaryKeycap
        width: Math.max(root.keycapHeight, Math.ceil(primaryKeycapText.implicitWidth) + root.keycapPadding)
        height: root.keycapHeight
        radius: root.keycapRadius
        border.width: 0
        color: Qt.rgba(Colors.foreground.r, Colors.foreground.g, Colors.foreground.b, root.keycapFillOpacity)

        Text {
          id: primaryKeycapText

          anchors.centerIn: parent
          text: String(root.activationShortcut || "").trim()
          color: Colors.foreground
          font.family: Constants.fontFamily
          font.pixelSize: Constants.fontBodySmall
          textFormat: Text.PlainText
          renderType: Text.NativeRendering
        }
      }
    }

    Rectangle {
      id: divider

      anchors.verticalCenter: parent.verticalCenter
      width: 1
      height: Math.max(12, Constants.scaledFont(14))
      visible: root.hasPrimary && root.hasActions && !root.compact
      color: Qt.rgba(Colors.foreground.r, Colors.foreground.g, Colors.foreground.b, 0.20)
    }

    Item {
      id: actionsGroup

      anchors.verticalCenter: parent.verticalCenter
      width: actionsRow.width
      height: actionsRow.height
      visible: root.hasActions

      Accessible.role: Accessible.Button
      Accessible.name: "Actions"
      Accessible.description: root.actionKeys.length > 0
        ? "Actions menu, " + root.actionKeys.join(" ")
        : "Actions menu"
      Accessible.onPressAction: root.actionRequested()

      Row {
        id: actionsRow

        anchors.centerIn: parent
        spacing: root.labelGap

        Text {
          id: actionsLabel

          anchors.verticalCenter: parent.verticalCenter
          text: "Actions"
          color: actionsMouse.containsMouse ? Colors.brightForeground : Colors.foreground
          font.family: Constants.fontFamily
          font.pixelSize: Constants.fontBodySmall
          textFormat: Text.PlainText
          renderType: Text.NativeRendering
        }

        Row {
          id: actionKeysRow

          anchors.verticalCenter: parent.verticalCenter
          spacing: root.itemGap
          visible: root.showActionKeys

          Repeater {
            model: root.showActionKeys ? root.actionKeys : []

            delegate: Rectangle {
              id: keycap

              required property string modelData

              anchors.verticalCenter: parent.verticalCenter
              width: Math.max(root.keycapHeight, Math.ceil(keyText.implicitWidth) + root.keycapPadding)
              height: root.keycapHeight
              radius: root.keycapRadius
              border.width: 0
              color: Qt.rgba(Colors.foreground.r, Colors.foreground.g, Colors.foreground.b, root.keycapFillOpacity)

              Text {
                id: keyText

                anchors.centerIn: parent
                text: keycap.modelData
                color: Colors.foreground
                font.family: Constants.fontFamily
                font.pixelSize: Constants.fontBodySmall
                textFormat: Text.PlainText
                renderType: Text.NativeRendering
              }
            }
          }
        }
      }

      MouseArea {
        id: actionsMouse

        anchors.fill: parent
        anchors.leftMargin: -root.actionsHitSlop
        anchors.rightMargin: -root.actionsHitSlop
        anchors.topMargin: -Math.round(root.actionsHitSlop / 2)
        anchors.bottomMargin: -Math.round(root.actionsHitSlop / 2)
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.actionRequested()
      }
    }
  }
}
