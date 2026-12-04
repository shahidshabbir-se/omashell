import QtQuick
import Quickshell
import qs.config

                                                                                   
                                                                              
                                                                              
                                                                               
                                                                                
                                                                              
                                                                              
                                                                               

Item {
  id: root

  property var entry: null
  property bool selected: false
  property real outputScale: 0
  property int titlePixelSize: Constants.fontSubtitle
  property bool keepTypeVisible: false
  property bool pinned: false
  // omacast keeps the right-hand type/time caption on the plain foreground at
  // 0.45 opacity, selected or not.
  property real typeOpacity: 0.45

  signal activated(bool forceNew)

  // Caption and metadata text. darkForeground alone loses too much contrast on
  // the card in both dark and light themes, so lift it halfway toward the body
  // foreground. Title colors stay untouched.
  function mixColor(from, to, amount) {
    return Qt.rgba(from.r + (to.r - from.r) * amount,
                   from.g + (to.g - from.g) * amount,
                   from.b + (to.b - from.b) * amount,
                   from.a + (to.a - from.a) * amount)
  }

  readonly property color secondaryText: root.mixColor(Colors.darkForeground, Colors.foreground, 0.5)
  // Hover stops short of selection: it lifts the quiet tier just enough to
  // match the title's existing hover brightening without reading as active.
  readonly property color hoverSecondaryText: root.mixColor(Colors.darkForeground, Colors.foreground, 0.7)
  readonly property bool highlighted: root.selected || rowMouse.containsMouse
  readonly property color secondaryStateText: root.selected
    ? Colors.foreground
    : (root.highlighted ? root.hoverSecondaryText : root.secondaryText)

  // Glyphs follow the menu foreground at rest and take the theme accent only
  // while the row is keyboard-selected, matching Omarchy's Menu.qml
  // (`selectedText` defaults to the accent). Hover deliberately leaves the hue
  // alone: it only lifts opacity below, so pointing at a row cannot read as
  // selection. App images are never tinted; only glyph text follows this rule.
  function glyphColorFor(isSelected) {
    return isSelected ? Colors.accent : Colors.foreground
  }

  readonly property color glyphColor: root.glyphColorFor(root.selected)

  readonly property string title: root.entry ? String(root.entry.title || "") : ""
  readonly property string subtitle: root.entry ? String(root.entry.subtitle || "") : ""
  readonly property string type: root.entry ? String(root.entry.type || "") : ""
  readonly property string glyph: root.entry ? String(root.entry.glyph || "") : ""
  readonly property string iconSource: root.localIcon(root.entry ? root.entry.icon : "")

  readonly property bool compact: root.width > 0 && root.width < Constants.scaledFont(300)
  readonly property bool minimal: root.width > 0 && root.width < Constants.scaledFont(220)

  readonly property int horizontalPadding: root.compact ? Constants.scaledFont(8) : Constants.scaledFont(12)
  readonly property int verticalPadding: Math.max(4, Math.round(Constants.fontBody * 0.42))
  readonly property int iconSlotSize: Math.min(30, Math.max(16, Constants.scaledFont(24)))
  // Quickshell’s icon provider calls QIcon::pixmap(), which applies Qt’s
  // device scale to the requested logical size. Scaling it here as well
  // picks a larger theme asset and makes Qt shrink it again. Direct icon
  // files have no QIcon provider and still need a physical decode size.
  readonly property int iconRequestSize: root.iconSource.startsWith("image://icon/")
    ? root.iconSlotSize
    : Math.max(1, Math.round(root.iconSlotSize
      * (root.outputScale > 0 ? root.outputScale : Screen.devicePixelRatio)))
  readonly property int contentGap: Math.max(6, Constants.scaledFont(8))
  readonly property int inlineGap: Math.max(4, Constants.scaledFont(6))
  readonly property int typeGap: Math.max(6, Constants.scaledFont(10))
  // Inline breadcrumb and type share the quieter secondary tier: one step
  // below the title so the leading name stays the reading anchor.
  readonly property int secondaryFont: Constants.fontBodySmall
  readonly property int selectionRadius: Math.max(4, Constants.scaledFont(7))
  readonly property int selectionInset: Math.max(1, Math.round(Constants.fontBody * 0.15))

  readonly property bool hasIcon: iconImage.status === Image.Ready
  readonly property bool hasGlyph: !root.hasIcon && root.glyph !== ""
  readonly property string accessibleText: {
    var parts = []
    if (root.title !== "") parts.push(root.title)
    if (root.subtitle !== "") parts.push(root.subtitle)
    if (root.type !== "") parts.push(root.type)
    return parts.join(", ")
  }

  implicitWidth: Constants.scaledFont(320)
  implicitHeight: Math.max(Constants.scaledFont(30),
    Math.ceil(Math.max(titleText.implicitHeight, root.iconSlotSize) + root.verticalPadding * 2))

                                                                                 
                                                      
                                                                               
  function localIcon(value) {
    var text = String(value || "").trim()
    if (text === "" || text.length > 1024) return ""
    if (/[\x00-\x1f\x7f]/.test(text)) return ""

                                                                   
    if (/^[A-Za-z][A-Za-z0-9+.-]*:/.test(text) && !/^file:\/\//i.test(text)) return ""

    if (/^file:\/\//i.test(text)) {
      if (!/^file:\/\/\//i.test(text) || /[?#]/.test(text)) return ""
      try {
        text = decodeURIComponent(text.slice(7))
      } catch (error) {
        return ""
      }
    }

    if (text.charAt(0) === "/") {
      var parts = text.slice(1).split("/")
      for (var i = 0; i < parts.length; i++) {
        if (parts[i] === "" || parts[i] === "." || parts[i] === "..") return ""
      }
      if (/^\/(proc|sys|dev)(\/|$)/.test(text)) return ""
      return "file://" + text.split("/").map(encodeURIComponent).join("/")
    }

                                                               
    if (!/^[A-Za-z0-9][A-Za-z0-9._+-]*$/.test(text) || text.indexOf("..") >= 0) return ""
    return Quickshell.iconPath(text, true) || ""
  }

  Accessible.role: Accessible.ListItem
  Accessible.name: root.accessibleText
  Accessible.selected: root.selected
  Accessible.onPressAction: root.activated(false)

  Rectangle {
    id: selection

    anchors.fill: parent
    anchors.leftMargin: root.selectionInset
    anchors.rightMargin: root.selectionInset
    anchors.topMargin: root.selectionInset
    anchors.bottomMargin: root.selectionInset
    radius: root.selectionRadius
    color: root.selected
      ? Colors.selection
      : (rowMouse.containsMouse ? Qt.rgba(Colors.foreground.r, Colors.foreground.g, Colors.foreground.b, 0.055) : "transparent")
  }

  Item {
    id: iconBox

    anchors.left: parent.left
    anchors.leftMargin: root.horizontalPadding
    anchors.verticalCenter: parent.verticalCenter
    width: root.iconSlotSize
    height: root.iconSlotSize
    Accessible.ignored: true

    Image {
      id: iconImage

      anchors.fill: parent
      visible: root.hasIcon
      source: root.iconSource
      sourceSize: Qt.size(root.iconRequestSize, root.iconRequestSize)
      fillMode: Image.PreserveAspectFit
      asynchronous: true
      smooth: true
    }

    Text {
      anchors.centerIn: parent
      visible: root.hasGlyph
      text: root.glyph
      color: root.glyphColor
      opacity: root.highlighted ? 1 : 0.85
      font.family: Constants.fontFamily
      font.pixelSize: Constants.scaledFont(17)
      textFormat: Text.PlainText
      renderType: Text.NativeRendering
    }
  }

  Item {
    id: textArea

    anchors.left: iconBox.right
    anchors.leftMargin: root.contentGap
    anchors.right: root.minimal || !typeLabel.visible ? parent.right : (pinLabel.visible ? pinLabel.left : typeLabel.left)
    anchors.rightMargin: root.minimal || !typeLabel.visible ? root.horizontalPadding
      : (pinLabel.visible ? root.inlineGap : root.typeGap)
    anchors.verticalCenter: parent.verticalCenter
    height: Math.max(titleText.implicitHeight, subtitleText.implicitHeight)
    clip: true

    readonly property real subtitleReserve: subtitleText.text !== ""
      ? Math.min(Math.ceil(subtitleText.implicitWidth), Math.floor(textArea.width * 0.45))
      : 0
    readonly property real titleRoom: Math.max(0, textArea.width - (subtitleText.text !== "" ? textArea.subtitleReserve + root.inlineGap : 0))

    Text {
      id: titleText

      anchors.left: parent.left
      anchors.verticalCenter: parent.verticalCenter
      width: Math.min(implicitWidth, textArea.titleRoom)
      text: root.title
      color: root.highlighted ? Colors.brightForeground : Colors.foreground
      font.family: Constants.fontFamily
      font.pixelSize: root.titlePixelSize
      textFormat: Text.PlainText
      renderType: Text.NativeRendering
      elide: Text.ElideRight
    }

    Text {
      id: subtitleText

      anchors.left: titleText.right
      anchors.leftMargin: titleText.width > 0 ? root.inlineGap : 0
      anchors.verticalCenter: parent.verticalCenter
      width: Math.min(subtitleText.implicitWidth, Math.max(0, textArea.width - titleText.width - (titleText.width > 0 ? root.inlineGap : 0)))
      visible: text !== "" && width > 0
      text: root.subtitle
      color: root.secondaryStateText
      font.family: Constants.fontFamily
      font.pixelSize: root.secondaryFont
      textFormat: Text.PlainText
      renderType: Text.NativeRendering
      elide: Text.ElideRight
    }
  }

  Text {
    id: pinLabel

    anchors.right: typeLabel.visible ? typeLabel.left : parent.right
    anchors.rightMargin: typeLabel.visible ? root.typeGap : root.horizontalPadding
    anchors.verticalCenter: parent.verticalCenter
    visible: root.pinned
    text: "\uf005"
    color: Colors.accent
    opacity: 0.8
    font.family: Constants.fontFamily
    font.pixelSize: Constants.fontBodySmall
    textFormat: Text.PlainText
    renderType: Text.NativeRendering
    Accessible.ignored: true
  }

  Text {
    id: typeLabel

    anchors.right: parent.right
    anchors.rightMargin: root.horizontalPadding
    anchors.verticalCenter: parent.verticalCenter
    width: Math.min(implicitWidth, Math.max(0, root.width * 0.28))
    visible: root.type !== "" && (!root.compact || (root.keepTypeVisible && !root.minimal)) && width > 0
    text: root.type
    color: Colors.foreground
    opacity: root.typeOpacity
    font.family: Constants.fontFamily
    font.pixelSize: root.secondaryFont
    textFormat: Text.PlainText
    renderType: Text.NativeRendering
    horizontalAlignment: Text.AlignRight
    elide: Text.ElideRight
  }

  MouseArea {
    id: rowMouse

    anchors.fill: parent
    hoverEnabled: true
    cursorShape: Qt.PointingHandCursor
    onClicked: function(event) {
      root.activated((event.modifiers & Qt.ShiftModifier) !== 0)
    }
  }
}
