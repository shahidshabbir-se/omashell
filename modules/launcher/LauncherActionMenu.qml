import QtQuick
import qs.config

// Compact contextual action menu for the launcher.
//
// The host supplies already-supported actions only:
//
//   LauncherActionMenu {
//     opened: root.actionsOpen
//     actions: [
//       { id: "open", label: "Open Application", glyph: "\uf35d", shortcut: "↵", section: "open" },
//       { id: "favorite-add", label: "Add to Favorites", glyph: "\uf005", shortcut: "Ctrl Shift F", section: "favorites" }
//     ]
//     keyHandler: function(event) { return root.handleActionKey(event) }
//     onActionTriggered: function(id) { root.runAction(id) }
//   }
//
// Every rendered row maps to an action the host has actually implemented, so
// the menu never advertises inert entries or unavailable shortcuts. The bottom
// search strip only filters the action labels; it never touches the launcher's
// main query. LauncherView owns the action-key contract and passes it in as
// `keyHandler`, so Up/Down/Return/Escape/Ctrl+K are intercepted once while
// printable keys, paste, and IME composition continue to reach the text input.
Item {
  id: root

  property bool opened: false
  property var actions: []
  property string filter: ""
  property int currentIndex: 0
  property string placeholder: "Search for actions…"

  // LauncherView supplies its action-key handler. The input calls it once for
  // every key and lets TextInput handle the key when the host declines it.
  property var keyHandler: null

  signal actionTriggered(string actionId)

  readonly property bool compact: root.width > 0 && root.width < Constants.scaledFont(280)
  // Upstream ActionPanel metrics: a 34px row, a 9px group gap, and a compact
  // 6px panel inset. The panel keeps its current card-right anchor and search
  // strip so the menu never moves with the highlighted row.
  readonly property int rowHeight: Math.max(30, Constants.scaledFont(34))
  readonly property int groupGap: root.compact
    ? Math.max(4, Constants.scaledFont(6))
    : Math.max(6, Constants.scaledFont(9))
  readonly property int menuPadding: root.compact
    ? Math.max(3, Constants.scaledFont(4))
    : Math.max(4, Constants.scaledFont(6))
  readonly property int horizontalInset: root.compact
    ? Math.max(8, Constants.scaledFont(10))
    : Math.max(12, Constants.scaledFont(14))
  readonly property int searchHeight: root.compact
    ? Math.max(30, Constants.scaledFont(32))
    : Math.max(34, Constants.scaledFont(38))
  readonly property int cornerRadius: Math.max(6, Constants.scaledFont(10))
  readonly property int labelSize: Constants.fontSubtitle
  readonly property int keycapHeight: Math.max(16, Math.ceil(Constants.fontBodySmall) + Constants.scaledFont(6))
  readonly property int keycapRadius: Math.max(2, Constants.scaledFont(3))

  // Lift quiet menu text and the popup outline off the card in both themes.
  function mixColor(from, to, amount) {
    return Qt.rgba(from.r + (to.r - from.r) * amount,
                   from.g + (to.g - from.g) * amount,
                   from.b + (to.b - from.b) * amount,
                   from.a + (to.a - from.a) * amount)
  }

  readonly property color secondaryText: root.mixColor(Colors.darkForeground, Colors.foreground, 0.5)
  // The menu is card chrome, not a second, brighter card: it stays close to
  // the launcher surface and is separated by its outline and soft shadow.
  readonly property color surfaceColor: root.mixColor(Colors.background, Colors.foreground, 0.02)
  readonly property color outlineColor: root.mixColor(Colors.background, Colors.foreground, 0.32)
  readonly property color dividerColor: Qt.rgba(
    Colors.foreground.r, Colors.foreground.g, Colors.foreground.b, 0.1)

  readonly property var actionList: (root.actions && root.actions.length !== undefined) ? root.actions : []
  readonly property string activeFilter: root.filter.trim().toLowerCase()
  readonly property var visibleActions: {
    var source = root.actionList
    if (root.activeFilter === "") return source
    var out = []
    for (var i = 0; i < source.length; i++) {
      var action = source[i]
      if (!action) continue
      var label = String(action.label || "").toLowerCase()
      if (label.indexOf(root.activeFilter) >= 0) out.push(action)
    }
    return out
  }
  readonly property int visibleCount: root.visibleActions.length
  readonly property int sectionBreakCount: {
    var count = 0
    for (var i = 1; i < root.visibleActions.length; i++) {
      if (root.sectionKey(root.visibleActions[i - 1]) !== root.sectionKey(root.visibleActions[i]))
        count++
    }
    return count
  }
  readonly property int contentHeight: root.visibleCount === 0
    ? root.rowHeight + root.groupGap
    : root.visibleCount * root.rowHeight + root.sectionBreakCount * root.groupGap
  readonly property string emptyText: root.activeFilter === ""
    ? "No actions available"
    : "No matching actions"

  implicitWidth: Constants.scaledFont(320)
  implicitHeight: root.menuPadding * 2 + root.contentHeight + 1 + root.searchHeight

  visible: root.opened || opacity > 0
  opacity: root.opened ? 1 : 0
  z: 20

  Accessible.role: Accessible.PopupMenu
  Accessible.name: "Actions"

  Behavior on opacity {
    NumberAnimation {
      duration: 90
      easing.type: Easing.OutQuad
    }
  }

  function sectionKey(action) {
    if (!action) return ""
    var section = action.section
    return section === undefined || section === null ? "" : String(section)
  }

  function focusSearch() {
    if (!root.opened) return
    searchInput.forceActiveFocus()
  }

  onOpenedChanged: {
    // Reset only on open so the fade-out keeps the filtered height; reopening
    // always starts from the complete action list.
    if (!root.opened) return
    root.filter = ""
    root.currentIndex = 0
    if (searchInput && searchInput.text !== "") searchInput.text = ""
    Qt.callLater(root.focusSearch)
  }

  onFilterChanged: {
    if (searchInput && searchInput.text !== root.filter) searchInput.text = root.filter
    root.currentIndex = 0
    actionList.positionViewAtBeginning()
  }

  onActionsChanged: root.clampSelection()

  function clampSelection() {
    if (root.visibleCount === 0) {
      root.currentIndex = 0
      return
    }
    if (root.currentIndex < 0) root.currentIndex = 0
    else if (root.currentIndex >= root.visibleCount) root.currentIndex = root.visibleCount - 1
  }

  function moveSelection(delta) {
    if (root.visibleCount === 0) return
    root.currentIndex = (root.currentIndex + delta + root.visibleCount) % root.visibleCount
    actionList.positionViewAtIndex(root.currentIndex, ListView.Contain)
  }

  function activateCurrent() {
    if (root.currentIndex < 0 || root.currentIndex >= root.visibleCount) return
    root.activateAt(root.currentIndex)
  }

  function activateAt(index) {
    if (index < 0 || index >= root.visibleCount) return
    var action = root.visibleActions[index]
    if (!action || action.id === undefined) return
    root.currentIndex = index
    root.actionTriggered(String(action.id))
  }

  function shortcutKeys(value) {
    var source = String(value || "").replace(/\s+/g, " ").trim()
    if (source === "") return []
    var parts = source.split(/[\s+]+/)
    var keys = []
    for (var i = 0; i < parts.length && keys.length < 4; i++) {
      if (parts[i] !== "") keys.push(parts[i])
    }
    return keys
  }

  // Soft shadow keeps the menu legible over a highlighted row without a
  // second window or a compositor-specific effect.
  Rectangle {
    x: surface.x
    y: surface.y + 4
    width: surface.width
    height: surface.height
    radius: surface.radius
    color: Qt.rgba(0, 0, 0, 0.24)
    visible: root.opened
  }

  Rectangle {
    id: surface

    width: parent.width
    height: parent.height
    radius: root.cornerRadius
    color: root.surfaceColor
    border.width: 1
    border.color: root.outlineColor
    clip: true

    ListView {
      id: actionList

      anchors.left: parent.left
      anchors.right: parent.right
      anchors.top: parent.top
      anchors.bottom: separator.top
      anchors.margins: root.menuPadding
      clip: true
      boundsBehavior: Flickable.StopAtBounds
      model: root.visibleActions
      spacing: 0

      delegate: Item {
        id: actionRow

        required property int index
        required property var modelData

        readonly property bool current: actionRow.index === root.currentIndex
        readonly property bool newSection: actionRow.index > 0
          && root.sectionKey(root.visibleActions[actionRow.index - 1]) !== root.sectionKey(actionRow.modelData)
        readonly property string glyphText: String(actionRow.modelData.glyph || "")
        readonly property var keys: root.shortcutKeys(actionRow.modelData.shortcut)

        width: ListView.view.width
        height: root.rowHeight + (actionRow.newSection ? root.groupGap : 0)
        Accessible.role: Accessible.MenuItem
        Accessible.name: String(actionRow.modelData.label || "")
        Accessible.selected: actionRow.current
        Accessible.onPressAction: root.activateAt(actionRow.index)

        // A quiet rule marks the change from opening actions to preference
        // actions. It sits in the group gap, so row highlights stay rounded
        // and never look like a second card.
        Rectangle {
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.top: parent.top
          anchors.topMargin: Math.round(root.groupGap * 0.45)
          height: 1
          visible: actionRow.newSection
          color: root.dividerColor
        }

        // The delegate may include a separator gap above this surface. Align
        // the content and hit area to the visible row, not to the delegate.
        Rectangle {
          id: rowSurface

          anchors.left: parent.left
          anchors.right: parent.right
          anchors.bottom: parent.bottom
          height: root.rowHeight
          radius: Math.max(4, root.cornerRadius - 3)
          color: actionRow.current
            ? Colors.selection
            : (actionMouse.containsMouse
              ? Qt.rgba(Colors.foreground.r, Colors.foreground.g, Colors.foreground.b, 0.055)
              : "transparent")
        }

        Text {
          id: actionGlyph

          anchors.left: parent.left
          anchors.leftMargin: root.horizontalInset
          anchors.verticalCenter: rowSurface.verticalCenter
          // Reserve the upstream icon slot even when an action has no glyph,
          // so labels stay aligned (Open New Window is intentionally blank).
          width: Math.max(12, Constants.scaledFont(16))
          text: actionRow.glyphText
          // Upstream ActionPanel.qml keeps the action icon on the panel
          // foreground at 0.75 opacity for the selected and idle rows alike.
          color: Colors.foreground
          opacity: 0.75
          font.family: Constants.fontFamily
          font.pixelSize: root.labelSize
          textFormat: Text.PlainText
          renderType: Text.NativeRendering
          horizontalAlignment: Text.AlignHCenter
        }

        Row {
          id: shortcutRow

          anchors.right: parent.right
          anchors.rightMargin: root.horizontalInset
          anchors.verticalCenter: rowSurface.verticalCenter
          spacing: Math.max(4, Constants.scaledFont(5))

          Repeater {
            model: actionRow.keys

            delegate: Rectangle {
              required property string modelData

              anchors.verticalCenter: parent.verticalCenter
              width: Math.max(root.keycapHeight, shortcutText.implicitWidth + Constants.scaledFont(8))
              height: root.keycapHeight
              radius: root.keycapRadius
              color: Qt.rgba(Colors.foreground.r, Colors.foreground.g, Colors.foreground.b, 0.10)
              border.width: 0

              Text {
                id: shortcutText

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

        Text {
          id: actionLabel

          anchors.left: actionGlyph.right
          anchors.leftMargin: Math.max(6, Constants.scaledFont(8))
          anchors.right: shortcutRow.left
          anchors.rightMargin: shortcutRow.width > 0 ? Math.max(8, Constants.scaledFont(10)) : 0
          anchors.verticalCenter: rowSurface.verticalCenter
          text: String(actionRow.modelData.label || "")
          color: actionRow.current ? Colors.brightForeground : Colors.foreground
          font.family: Constants.fontFamily
          font.pixelSize: root.labelSize
          textFormat: Text.PlainText
          renderType: Text.NativeRendering
          elide: Text.ElideRight
        }

        MouseArea {
          id: actionMouse

          anchors.fill: rowSurface
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onEntered: root.currentIndex = actionRow.index
          onClicked: root.activateAt(actionRow.index)
        }
      }
    }

    Text {
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.top: parent.top
      anchors.bottom: separator.top
      anchors.margins: root.menuPadding
      visible: root.visibleCount === 0
      text: root.emptyText
      color: root.secondaryText
      font.family: Constants.fontFamily
      font.pixelSize: Constants.fontBodySmall
      textFormat: Text.PlainText
      renderType: Text.NativeRendering
      horizontalAlignment: Text.AlignHCenter
      verticalAlignment: Text.AlignVCenter
      elide: Text.ElideRight
      Accessible.role: Accessible.StaticText
      Accessible.name: root.emptyText
    }

    Rectangle {
      id: separator

      anchors.left: parent.left
      anchors.right: parent.right
      anchors.bottom: searchRow.top
      height: 1
      color: root.dividerColor
    }

    Item {
      id: searchRow

      anchors.left: parent.left
      anchors.right: parent.right
      anchors.bottom: parent.bottom
      height: root.searchHeight

      Text {
        anchors.left: parent.left
        anchors.leftMargin: root.horizontalInset
        anchors.right: parent.right
        anchors.rightMargin: root.horizontalInset
        anchors.verticalCenter: parent.verticalCenter
        visible: searchInput.text === ""
        text: root.placeholder
        color: root.secondaryText
        font.family: Constants.fontFamily
        font.pixelSize: root.labelSize
        textFormat: Text.PlainText
        renderType: Text.NativeRendering
        elide: Text.ElideRight
      }

      TextInput {
        id: searchInput

        anchors.left: parent.left
        anchors.leftMargin: root.horizontalInset
        anchors.right: parent.right
        anchors.rightMargin: root.horizontalInset
        anchors.verticalCenter: parent.verticalCenter
        height: parent.height
        clip: true
        selectByMouse: true
        maximumLength: 128
        color: Colors.brightForeground
        selectionColor: Colors.accent
        selectedTextColor: Colors.background
        font.family: Constants.fontFamily
        font.pixelSize: root.labelSize
        verticalAlignment: TextInput.AlignVCenter
        Accessible.role: Accessible.EditableText
        Accessible.name: "Search for actions"
        Accessible.description: root.placeholder

        onTextChanged: root.filter = text

        // Run the host's action-key contract before TextInput sees the key, so
        // arrow/Enter/Escape/Ctrl+K are intercepted once. A declined key is
        // left for TextInput, which keeps typing, paste, selection, and IME
        // composition working normally.
        Keys.priority: Keys.BeforeItem
        Keys.onPressed: function(event) {
          var handled = root.keyHandler ? root.keyHandler(event) === true : false
          event.accepted = handled
        }
      }
    }
  }
}
