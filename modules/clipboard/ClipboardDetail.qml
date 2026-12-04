import QtQuick
import qs.config

// The clipboard detail pane, after omacast's ui/DetailPane.qml: the preview
// (text, image or colour swatch) above the Information rows. The split
// divider beside it is drawn by the launcher.
Item {
  id: root

  // History.detail(entry): { category, text, image, color, info[] }
  property var detail: null

  readonly property var info: root.detail && Array.isArray(root.detail.info) ? root.detail.info : []
  readonly property string text: root.detail ? String(root.detail.text || "") : ""
  readonly property string image: root.detail ? String(root.detail.image || "") : ""
  readonly property string color: root.detail ? String(root.detail.color || "") : ""

  function px(value) { return Constants.scaledFont(value) }

  Item {
    anchors.left: parent.left
    anchors.right: parent.right
    anchors.top: parent.top
    anchors.bottom: info.top
    anchors.margins: root.px(14)
    clip: true

    Text {
      anchors.fill: parent
      visible: root.detail !== null && root.image === "" && root.color === ""
      text: root.text
      textFormat: Text.PlainText
      wrapMode: Text.WrapAnywhere
      // Clip rather than elide: Qt can render wrapped, elided text blank.
      color: Colors.foreground
      font.family: Constants.fontFamily
      font.pixelSize: Constants.fontBodySmall
    }

    ImagePreview {
      anchors.fill: parent
      visible: root.image !== ""
      imagePath: root.image
    }

    Column {
      anchors.centerIn: parent
      visible: root.color !== ""
      spacing: root.px(10)

      Rectangle {
        anchors.horizontalCenter: parent.horizontalCenter
        width: root.px(96)
        height: root.px(96)
        radius: 8
        color: root.color === "" ? "transparent" : root.color
        border.width: 1
        border.color: Qt.rgba(Colors.foreground.r, Colors.foreground.g, Colors.foreground.b, 0.2)
      }

      Text {
        anchors.horizontalCenter: parent.horizontalCenter
        visible: text !== ""
        text: root.text.trim()
        color: Colors.foreground
        font.family: Constants.fontFamily
        font.pixelSize: Constants.fontBody
        textFormat: Text.PlainText
      }
    }
  }

  Column {
    id: info

    anchors.left: parent.left
    anchors.right: parent.right
    anchors.bottom: parent.bottom
    anchors.leftMargin: root.px(14)
    anchors.rightMargin: root.px(14)
    anchors.bottomMargin: root.px(8)
    spacing: root.px(5)

    Rectangle {
      width: parent.width
      height: 1
      color: Qt.rgba(Colors.foreground.r, Colors.foreground.g, Colors.foreground.b, 0.12)
    }

    Text {
      text: "Information"
      color: Colors.foreground
      opacity: 0.7
      font.bold: true
      font.family: Constants.fontFamily
      font.pixelSize: Constants.fontBodySmall
      textFormat: Text.PlainText
    }

    Repeater {
      model: root.info

      Item {
        required property var modelData

        width: info.width
        height: label.implicitHeight

        Text {
          id: label

          anchors.left: parent.left
          text: String(modelData.label || "")
          color: Colors.foreground
          opacity: 0.55
          font.family: Constants.fontFamily
          font.pixelSize: Constants.fontBodySmall
          textFormat: Text.PlainText
        }

        Text {
          anchors.right: parent.right
          width: parent.width - label.implicitWidth - root.px(12)
          horizontalAlignment: Text.AlignRight
          text: String(modelData.value || "")
          color: Colors.foreground
          elide: Text.ElideLeft
          font.family: Constants.fontFamily
          font.pixelSize: Constants.fontBodySmall
          textFormat: Text.PlainText
        }
      }
    }
  }
}
