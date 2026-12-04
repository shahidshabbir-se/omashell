import QtQuick
import qs.config

// Inline alias editor for the launcher's "Set Alias" mode.
//
// The host owns the mode, the catalog, and the launcher query. This leaf is
// presentation plus a single editable value:
//
//   LauncherAliasEditor {
//     opened: host.aliasMode
//     title: host.aliasTargetTitle        // the item's title, not a prefix
//     initialValue: host.aliasInitialValue
//     onSaved: function(value) { host.saveAlias(value) }
//     onCanceled: host.restoreQuery()
//   }
//
// `initialValue` is sampled every time `opened` turns true; the field is then
// focused with its contents selected so typing replaces the old alias.
// focusInput() is available for hosts that re-focus the editor themselves.
//
// Enter saves the trimmed value. An empty (or whitespace-only) value is the
// explicit "clear this alias" outcome, so the host should remove the alias in
// that case. Escape emits canceled() and leaves the host's query untouched;
// the host restores its original query in the canceled() handler. The leaf
// never mutates host state and never handles keys outside its TextInput.
Item {
  id: root

  // ─── Public API ────────────────────────────────────────────────────────────

  property bool opened: false
  property string title: ""
  property string initialValue: ""

  // Optional knobs with working defaults.
  property string placeholder: "Type an alias"
  property int maximumLength: 128

  readonly property string value: input.text
  readonly property string subject: String(root.title || "").replace(/[\r\n\t]+/g, " ").trim()
  readonly property string heading: root.subject === "" ? "Alias" : "Alias for " + root.subject
  readonly property string submitLabel: root.normalizedValue() === "" ? "Clear" : "Save"

  signal saved(string value)
  signal canceled()

  function focusInput() {
    if (!root.opened) return
    input.forceActiveFocus()
  }

  // Enter and the host's own Save control both land here. Trimming keeps the
  // stored alias free of accidental leading/trailing spaces; line breaks are
  // flattened because aliases are a single line.
  function normalizedValue() {
    return String(input.text || "").replace(/[\r\n\u2028\u2029]+/g, " ").trim()
  }

  function submit() {
    if (!root.opened) return
    root.saved(root.normalizedValue())
  }

  function cancel() {
    if (!root.opened) return
    root.canceled()
  }

  // ─── Focus lifecycle ───────────────────────────────────────────────────────

  // An opening may be built from several property assignments, so seed the
  // field after those bindings settle. The serial makes a quick close/reopen
  // or a double open still result in exactly one reset.
  property int _openSerial: 0

  function _scheduleBegin() {
    root._openSerial++
    var serial = root._openSerial
    Qt.callLater(function() {
      if (!root.opened || serial !== root._openSerial) return
      input.text = String(root.initialValue || "")
      input.cursorPosition = input.text.length
      input.forceActiveFocus()
      input.selectAll()
    })
  }

  onOpenedChanged: {
    if (!root.opened) {
      root._openSerial++
      input.focus = false
      return
    }
    root._scheduleBegin()
  }

  Component.onCompleted: if (root.opened) root._scheduleBegin()

  // ─── Metrics ───────────────────────────────────────────────────────────────
  //
  // Width sizes the type and paddings. Height only tightens the internals, so
  // a host that binds height to implicitHeight cannot create a loop.

  readonly property bool compact: root.width > 0 && root.width < Constants.scaledFont(300)
  readonly property bool tiny: root.width > 0 && root.width < Constants.scaledFont(210)
  readonly property bool short: root.height > 0 && root.height < root.preferredHeight - Constants.scaledFont(4)

  readonly property int horizontalPadding: root.tiny ? Constants.scaledFont(9)
    : root.compact ? Constants.scaledFont(11) : Constants.scaledFont(14)
  readonly property int verticalPadding: root.short ? Constants.scaledFont(6)
    : root.compact ? Constants.scaledFont(9) : Constants.scaledFont(12)
  readonly property int rowGap: root.short ? Constants.scaledFont(4)
    : root.compact ? Constants.scaledFont(6) : Constants.scaledFont(8)
  readonly property int headingHeight: root.short ? Constants.scaledFont(14)
    : root.compact ? Constants.scaledFont(14) : Constants.scaledFont(16)
  readonly property int fieldHeight: root.short ? Constants.scaledFont(24)
    : root.compact ? Constants.scaledFont(28) : Constants.scaledFont(32)
  readonly property int hintHeight: (root.short || root.tiny) ? 0 : Constants.scaledFont(18)
  readonly property int hintGap: Constants.scaledFont(6)
  readonly property int keycapHeight: Math.max(16, Math.ceil(Constants.fontBodySmall) + Constants.scaledFont(5))
  readonly property int keycapRadius: Math.max(3, Constants.scaledFont(4))
  readonly property int keycapPadding: Constants.scaledFont(7)
  readonly property int headingSize: root.compact ? Constants.fontBodySmall : Constants.fontBody
  readonly property int valueSize: root.compact ? Constants.fontBody : Constants.fontSubtitle

  readonly property int _preferredPadding: root.compact ? Constants.scaledFont(9) : Constants.scaledFont(12)
  readonly property int _preferredHeadingHeight: root.compact ? Constants.scaledFont(14) : Constants.scaledFont(16)
  readonly property int _preferredGap: root.compact ? Constants.scaledFont(6) : Constants.scaledFont(8)
  readonly property int _preferredFieldHeight: root.compact ? Constants.scaledFont(28) : Constants.scaledFont(32)
  readonly property int _preferredHintHeight: root.tiny ? 0 : Constants.scaledFont(18)
  readonly property int preferredHeight: root._preferredPadding * 2 + root._preferredHeadingHeight
    + root._preferredGap + root._preferredFieldHeight
    + (root._preferredHintHeight > 0 ? root._preferredGap + root._preferredHintHeight : 0)

  implicitWidth: Constants.scaledFont(360)
  implicitHeight: root.preferredHeight
  clip: true

  Accessible.role: Accessible.Dialog
  Accessible.name: root.heading
  Accessible.description: "Alias value. Press Enter to save, Escape to cancel."

  // ─── Theme ─────────────────────────────────────────────────────────────────

  function mixColor(from, to, amount) {
    return Qt.rgba(from.r + (to.r - from.r) * amount,
                   from.g + (to.g - from.g) * amount,
                   from.b + (to.b - from.b) * amount,
                   from.a + (to.a - from.a) * amount)
  }

  readonly property color secondaryText: root.mixColor(Colors.darkForeground, Colors.foreground, 0.5)
  readonly property color surfaceColor: root.mixColor(Colors.background, Colors.foreground, 0.03)
  readonly property color outlineColor: root.mixColor(Colors.background, Colors.foreground, 0.30)
  readonly property color focusBorder: Qt.rgba(Colors.accent.r, Colors.accent.g, Colors.accent.b, 0.72)
  readonly property color fieldColor: root.mixColor(Colors.background, Colors.foreground, 0.06)
  readonly property color fieldFocusColor: Qt.rgba(Colors.accent.r, Colors.accent.g, Colors.accent.b, 0.10)
  readonly property color fieldBorder: root.mixColor(Colors.background, Colors.foreground, 0.22)
  readonly property color keycapColor: Qt.rgba(Colors.foreground.r, Colors.foreground.g, Colors.foreground.b, 0.09)

  // ─── Surface ───────────────────────────────────────────────────────────────

  Rectangle {
    id: surface

    anchors.fill: parent
    radius: Math.max(6, Constants.scaledFont(9))
    color: root.surfaceColor
    border.width: 1
    border.color: input.activeFocus ? root.focusBorder : root.outlineColor
  }

  // ─── Heading ───────────────────────────────────────────────────────────────

  Row {
    id: headingRow

    anchors.left: parent.left
    anchors.right: parent.right
    anchors.top: parent.top
    anchors.leftMargin: root.horizontalPadding
    anchors.rightMargin: root.horizontalPadding
    anchors.topMargin: root.verticalPadding
    height: root.headingHeight
    spacing: Constants.scaledFont(5)
    clip: true

    Text {
      id: headingPrefix

      anchors.verticalCenter: parent.verticalCenter
      visible: root.subject !== ""
      text: "Alias for"
      color: root.secondaryText
      font.family: Constants.fontFamily
      font.pixelSize: root.headingSize
      textFormat: Text.PlainText
      renderType: Text.NativeRendering
    }

    Text {
      id: headingSubject

      anchors.verticalCenter: parent.verticalCenter
      width: Math.max(0, headingRow.width - (headingPrefix.visible
        ? headingPrefix.implicitWidth + headingRow.spacing : 0))
      text: root.subject === "" ? "Alias" : root.subject
      color: Colors.brightForeground
      font.family: Constants.fontFamily
      font.pixelSize: root.headingSize
      font.weight: Font.Medium
      textFormat: Text.PlainText
      renderType: Text.NativeRendering
      elide: Text.ElideRight
    }
  }

  // ─── Editable value ────────────────────────────────────────────────────────

  Rectangle {
    id: field

    anchors.left: parent.left
    anchors.right: parent.right
    anchors.top: headingRow.bottom
    anchors.leftMargin: root.horizontalPadding
    anchors.rightMargin: root.horizontalPadding
    anchors.topMargin: root.rowGap
    height: root.fieldHeight
    radius: Math.max(4, Constants.scaledFont(6))
    color: input.activeFocus ? root.fieldFocusColor : root.fieldColor
    border.width: 1
    border.color: input.activeFocus
      ? Qt.rgba(Colors.accent.r, Colors.accent.g, Colors.accent.b, 0.55)
      : root.fieldBorder

    Text {
      anchors.left: input.left
      anchors.right: input.right
      anchors.verticalCenter: parent.verticalCenter
      visible: input.text === ""
      text: root.placeholder
      color: root.secondaryText
      font.family: Constants.fontFamily
      font.pixelSize: root.valueSize
      textFormat: Text.PlainText
      renderType: Text.NativeRendering
      elide: Text.ElideRight
      Accessible.ignored: true
    }

    TextInput {
      id: input

      objectName: "aliasInput"

      anchors.fill: parent
      anchors.leftMargin: Constants.scaledFont(10)
      anchors.rightMargin: Constants.scaledFont(10)
      clip: true
      selectByMouse: true
      activeFocusOnTab: true
      maximumLength: root.maximumLength
      color: Colors.brightForeground
      selectionColor: Colors.accent
      selectedTextColor: Colors.background
      font.family: Constants.fontFamily
      font.pixelSize: root.valueSize
      verticalAlignment: TextInput.AlignVCenter
      Accessible.role: Accessible.EditableText
      Accessible.name: root.heading
      Accessible.description: "Alias value. Press Enter to save, Escape to cancel. An empty value clears the alias."

      // The only keyboard contract in this leaf: Escape cancels, Enter saves.
      // Everything else (typing, paste, selection, IME composition) is left to
      // TextInput, and composition keys are never intercepted.
      Keys.priority: Keys.BeforeItem
      Keys.onPressed: function(event) {
        if (input.inputMethodComposing) return
        if (event.key === Qt.Key_Escape) {
          event.accepted = true
          root.cancel()
          return
        }
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
          event.accepted = true
          root.submit()
        }
      }
    }
  }

  // ─── Hints ─────────────────────────────────────────────────────────────────

  Row {
    id: saveHint

    anchors.left: parent.left
    anchors.bottom: parent.bottom
    anchors.leftMargin: root.horizontalPadding
    anchors.bottomMargin: root.verticalPadding
    height: root.hintHeight
    visible: root.hintHeight > 0
    spacing: root.hintGap

    Rectangle {
      anchors.verticalCenter: parent.verticalCenter
      width: Math.max(root.keycapHeight, saveKeyText.implicitWidth + root.keycapPadding)
      height: root.keycapHeight
      radius: root.keycapRadius
      color: root.keycapColor

      Text {
        id: saveKeyText

        anchors.centerIn: parent
        text: "\u21B5"
        color: Colors.foreground
        font.family: Constants.fontFamily
        font.pixelSize: Constants.fontBodySmall
        textFormat: Text.PlainText
        renderType: Text.NativeRendering
      }
    }

    Text {
      anchors.verticalCenter: parent.verticalCenter
      text: root.submitLabel
      color: Colors.foreground
      font.family: Constants.fontFamily
      font.pixelSize: Constants.fontBodySmall
      textFormat: Text.PlainText
      renderType: Text.NativeRendering
    }
  }

  Row {
    id: cancelHint

    anchors.right: parent.right
    anchors.bottom: parent.bottom
    anchors.rightMargin: root.horizontalPadding
    anchors.bottomMargin: root.verticalPadding
    height: root.hintHeight
    visible: root.hintHeight > 0
    spacing: root.hintGap

    Rectangle {
      anchors.verticalCenter: parent.verticalCenter
      width: Math.max(root.keycapHeight, cancelKeyText.implicitWidth + root.keycapPadding)
      height: root.keycapHeight
      radius: root.keycapRadius
      color: root.keycapColor

      Text {
        id: cancelKeyText

        anchors.centerIn: parent
        text: "Esc"
        color: Colors.foreground
        font.family: Constants.fontFamily
        font.pixelSize: Constants.fontBodySmall
        textFormat: Text.PlainText
        renderType: Text.NativeRendering
      }
    }

    Text {
      anchors.verticalCenter: parent.verticalCenter
      text: "Cancel"
      color: root.secondaryText
      font.family: Constants.fontFamily
      font.pixelSize: Constants.fontBodySmall
      textFormat: Text.PlainText
      renderType: Text.NativeRendering
    }
  }
}
