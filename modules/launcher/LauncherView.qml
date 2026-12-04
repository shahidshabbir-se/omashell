import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import qs.config

// Centered launcher surface. The host owns the catalog, ranking, and
// execution; this view renders flattened rows, tracks the selection, and
// reports input:
//
//   LauncherView {
//     opened: host.opened
//     rows: host.rows
//     actionSupport: true
//     errorMessage: host.lastError
//     onQueryEdited: function(value) { host.setQuery(value) }
//     onActivated: function(index, forceNew) { host.run(index, forceNew) }
//     onActionTriggered: function(index, id) { host.runAction(index, id) }
//     onBackRequested: host.back()
//     onDismissed: host.close()
//   }
//
// Every rows entry is presentation-ready:
//   { id, title, subtitle, section, icon, glyph, type, favorite }
//   id        opaque candidate id, never rendered
//   title     primary line
//   subtitle  compact inline breadcrumb, optional
//   section   group title; consecutive rows with the same section share one
//             quiet label
//   icon      local image path/URL, trusted image-provider URL, or icon-theme
//             name; `glyph` is the fallback when no image is available
//   type      display type such as Application, Command, or Menu
//   favorite  whether the host currently stores this id as a favorite
//
// `actionSupport` must be true only when the host handles actionTriggered.
// The view never advertises a menu it cannot dispatch: rows carry their
// supported action list in `row.actions`, and the menu, shortcuts, and dispatch
// all read that same list. Unoffered or stale ids are rejected before the host
// is asked to run them.
//
// `dismissed()` fires for an outside click, `backRequested()` for Escape, and
// `activated(index, forceNew)` for Enter, Shift+Enter, or a row click with the
// Shift modifier held. Escape closes the action menu first and leaves the
// query untouched. The alias editor and feedback are host-owned state rendered
// inline by their leaves; neither changes the root query.
PanelWindow {
  id: root

  // ─── Public API ────────────────────────────────────────────────────────────

  property bool opened: false
  property var rows: []
  property string breadcrumb: ""
  property string errorMessage: ""
  property bool actionSupport: false

  // Alias editor state. The leaf reports save/cancel; the host owns the mode.
  property bool aliasOpen: false
  property string aliasTitle: ""
  property string aliasInitialValue: ""

  // Transient action feedback. The host supplies the message, undo state, and
  // shortcut it actually handles.
  property string feedbackMessage: ""
  property bool feedbackUndoAvailable: false
  property string feedbackShortcut: ""

  // Extra knobs the host may use; all have working defaults.
  property int selected: 0
  property var output: null
  property bool reduceMotion: false

  signal queryEdited(string value)
  signal activated(int index, bool forceNew)
  signal actionTriggered(int index, string actionId, string rowId)
  signal aliasSaved(string value)
  signal aliasCanceled()
  signal feedbackUndoRequested()
  signal feedbackDismissed()
  signal dismissed()
  signal backRequested()

  // Fallback screen for hosts that do not pin `output`. It is latched when the
  // launcher opens so a later Hyprland focus change cannot remap the layer
  // surface (and drop its keyboard focus) while the user is still typing.
  property var _fallbackScreen: null
  property bool _fallbackLatched: false

  // Actions menu state. Escape closes it before the launcher's back behavior.
  property bool actionsOpen: false

  // A row id to re-select after a preference edit reorders or rebuilds rows.
  property string _pendingSelectId: ""

  // A host that clears `rows` to null still gets an empty list instead of a
  // TypeError in every binding below.
  readonly property var rowList: (root.rows && root.rows.length !== undefined) ? root.rows : []

  readonly property var currentRow: root.rowList.length > 0 ? root.rowList[root.selected] || null : null
  readonly property var actionItems: {
    if (!root.actionSupport || !root.currentRow) return []
    var list = root.currentRow.actions
    return Array.isArray(list) ? list : []
  }
  readonly property bool actionsAvailable: root.actionItems.length > 0

  // Surface tokens. The launcher keeps its own proportions instead of reusing
  // bar-panel sizing.
  readonly property int cardWidth: 700
  readonly property int cardHeight: 440
  readonly property int cardMargin: 16
  readonly property int cardRadius: 10
  readonly property int headerHeight: 60
  readonly property int breadcrumbHeight: root.breadcrumb !== "" ? 28 : 0
  readonly property int footerHeight: 42
  readonly property int rowHeight: 38
  readonly property real outputScale: {
    const monitor = root.screen ? Hyprland.monitorFor(root.screen) : null
    return monitor && monitor.scale > 0 ? monitor.scale : 0
  }
  readonly property int sectionHeaderHeight: 26
  readonly property int sectionLabelInset: 20
  readonly property int listTopMargin: 4
  readonly property int listBottomMargin: 4
  // The actions panel is pinned to the card's right edge and sits just above
  // the footer, matching the reference launcher's actions panel. It must not
  // follow the selected row: the panel stays put while the list scrolls or the
  // highlight moves.
  readonly property int actionMenuWidth: 320
  readonly property int actionMenuSideInset: 10
  readonly property int actionMenuBottomGap: 6
  readonly property int actionMenuTopInset: 8
  readonly property string activationShortcut: "\u21B5"
  readonly property string actionShortcut: "Ctrl K"

  readonly property color separatorColor: Qt.rgba(
    Colors.foreground.r, Colors.foreground.g, Colors.foreground.b, 0.12)

  // Quiet text and the card edge are derived from the active theme instead of
  // translucent foreground washes: the caption tone lifts halfway toward the
  // body foreground, and the 1px outline blends the card color toward that
  // foreground so it stays perceptible in dark and light themes without an
  // accent border.
  function mixColor(from, to, amount) {
    return Qt.rgba(from.r + (to.r - from.r) * amount,
                   from.g + (to.g - from.g) * amount,
                   from.b + (to.b - from.b) * amount,
                   from.a + (to.a - from.a) * amount)
  }

  readonly property color secondaryText: root.mixColor(Colors.darkForeground, Colors.foreground, 0.5)
  readonly property color cardBorderColor: root.mixColor(Colors.background, Colors.foreground, 0.42)

  // ─── Public methods ────────────────────────────────────────────────────────

  function resetInput() {
    input.text = ""
    root._pendingSelectId = ""
    root.closeActions()
    root.selected = 0
    list.positionViewAtBeginning()
    if (root.opened) root.focusInput()
  }

  function focusInput() {
    if (root.actionsOpen || root.aliasOpen) return
    input.forceActiveFocus()
  }

  function moveSelection(delta) {
    if (root.rowList.length === 0) return
    root.selected = (root.selected + delta + root.rowList.length) % root.rowList.length
  }

  function activate(index, forceNew) {
    if (index < 0 || index >= root.rowList.length) return
    root.closeActions()
    root.selected = index
    root.activated(index, forceNew === true)
  }

  function revealSelected() {
    if (list && root.rowList.length > 0) list.positionViewAtIndex(root.selected, ListView.Contain)
  }

  function rowIndexOf(id) {
    var key = String(id === undefined || id === null ? "" : id)
    if (key === "") return -1
    for (var i = 0; i < root.rowList.length; i++) {
      if (String((root.rowList[i] || {}).id || "") === key) return i
    }
    return -1
  }

  function selectRow(id) {
    var key = String(id === undefined || id === null ? "" : id)
    var index = root.rowIndexOf(key)
    if (index < 0) {
      root._pendingSelectId = key
      return false
    }
    root._pendingSelectId = ""
    root.selected = index
    root.revealSelected()
    return true
  }

  function actionsForRow(row) {
    if (!row || !Array.isArray(row.actions)) return []
    return row.actions
  }

  function actionOffered(actionId) {
    var key = String(actionId === undefined || actionId === null ? "" : actionId)
    for (var i = 0; i < root.actionItems.length; i++) {
      if (String(root.actionItems[i].id) === key) return true
    }
    return false
  }

  function openActions(index) {
    if (!root.actionSupport) return false
    if (index < 0 || index >= root.rowList.length) return false
    if (root.actionsForRow(root.rowList[index]).length === 0) return false
    root.selected = index
    root.actionsOpen = true
    return true
  }

  function closeActions(restoreFocus) {
    if (!root.actionsOpen) return
    root.actionsOpen = false
    if (restoreFocus !== false && root.opened) Qt.callLater(root.focusInput)
  }

  function toggleActions() {
    if (root.actionsOpen) {
      root.closeActions()
      return true
    }
    return root.openActions(root.selected)
  }

  // Capture the selected row id before the model can rebuild, then hand the
  // id (not the index) to the host. Used by both the menu and shortcuts.
  function dispatchAction(actionId) {
    var row = root.currentRow
    var index = root.selected
    var id = String(actionId || "")
    if (!row || id === "" || !root.actionOffered(id)) return false
    var rowId = String(row.id || "")
    root.actionTriggered(index, id, rowId)
    return true
  }

  function runAction(actionId) {
    if (!root.actionsOpen) return false
    if (!root.actionOffered(actionId)) return false
    var emitted = root.dispatchAction(actionId)
    if (emitted) root.closeActions()
    return emitted
  }

  // Shortcuts are only handled when the selected row actually offers that
  // action, so every advertised shortcut has one dispatch path.
  function performOffered(actionIds) {
    for (var i = 0; i < actionIds.length; i++) {
      if (!root.actionOffered(actionIds[i])) continue
      root.dispatchAction(actionIds[i])
      return true
    }
    return false
  }

  // ─── Keyboard ──────────────────────────────────────────────────────────────

  // Shared by the input and the card, which keeps a stray key press usable if
  // the input ever loses active focus. Returning true means it was handled.
  function handleKey(event) {
    if (!root.opened) return false
    // The alias TextInput owns its keys (typing, Enter, Escape).
    if (root.aliasOpen) return false
    var ctrl = (event.modifiers & Qt.ControlModifier) !== 0
    var shift = (event.modifiers & Qt.ShiftModifier) !== 0
    var alt = (event.modifiers & Qt.AltModifier) !== 0

    // Ctrl+T is the undo shortcut shown by the feedback leaf.
    if (ctrl && !shift && !alt && event.key === Qt.Key_T && root.feedbackUndoAvailable) {
      root.feedbackUndoRequested()
      return true
    }
    if (root.actionsOpen) return root.handleActionKey(event)

    if (event.key === Qt.Key_Escape) {
      root.backRequested()
      return true
    }
    if (event.key === Qt.Key_K && ctrl && !alt) {
      return root.toggleActions()
    }
    if (ctrl && shift && !alt && event.key === Qt.Key_C) {
      if (root.performOffered(["copy-id"])) return true
    }
    if (ctrl && shift && !alt && event.key === Qt.Key_F) {
      if (root.performOffered(["favorite-add", "favorite-remove"])) return true
    }
    if (ctrl && alt && !shift && event.key === Qt.Key_Up) {
      if (root.performOffered(["favorite-up"])) return true
    }
    if (ctrl && alt && !shift && event.key === Qt.Key_Down) {
      if (root.performOffered(["favorite-down"])) return true
    }
    if (alt && shift && !ctrl && event.key === Qt.Key_D) {
      if (root.performOffered(["disable"])) return true
    }
    if (event.key === Qt.Key_Up) {
      root.moveSelection(-1)
      return true
    }
    if (event.key === Qt.Key_Down) {
      root.moveSelection(1)
      return true
    }
    if (event.key === Qt.Key_PageUp || event.key === Qt.Key_PageDown) {
      root.moveSelection(event.key === Qt.Key_PageUp ? -6 : 6)
      return true
    }
    if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
      // Shift+Enter only asks for a new window when the row offers that action;
      // commands fall back to their normal open action.
      root.activate(root.selected, shift && root.actionOffered("open-new"))
      return true
    }
    return false
  }

  function handleActionKey(event) {
    var ctrl = (event.modifiers & Qt.ControlModifier) !== 0
    var shift = (event.modifiers & Qt.ShiftModifier) !== 0
    var alt = (event.modifiers & Qt.AltModifier) !== 0
    if (ctrl && !shift && !alt && event.key === Qt.Key_T && root.feedbackUndoAvailable) {
      root.feedbackUndoRequested()
      return true
    }
    if (event.key === Qt.Key_Escape) {
      // Close only the menu; the query is intentionally preserved.
      root.closeActions()
      return true
    }
    if (event.key === Qt.Key_K && ctrl && !alt) {
      root.closeActions()
      return true
    }
    if (event.key === Qt.Key_Up) {
      actionMenu.moveSelection(-1)
      return true
    }
    if (event.key === Qt.Key_Down) {
      actionMenu.moveSelection(1)
      return true
    }
    if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
      actionMenu.activateCurrent()
      return true
    }
    if (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab) {
      root.closeActions()
      return true
    }
    // Printable keys belong to the action search input. Declining them lets
    // the focused TextInput handle typing, paste, selection, and IME normally;
    // the main query stays read-only while the menu is open.
    return false
  }

  // ─── Data helpers ──────────────────────────────────────────────────────────

  function isApplicationRow(row) {
    if (!row) return false
    var type = String(row.type || "")
    return type === "Application" || type === "application" || type === "app"
  }

  function activationLabel(row) {
    if (!row) return ""
    var type = String(row.type || "")
    if (root.isApplicationRow(row)) return "Open Application"
    if (type === "Menu") return "Open Menu"
    if (type === "Command" || type === "command") return "Run Command"
    return "Open"
  }

  function sectionVisibleAt(index) {
    if (index < 0 || index >= root.rowList.length) return false
    var section = String((root.rowList[index] || {}).section || "")
    if (section === "") return false
    if (index === 0) return true
    return String((root.rowList[index - 1] || {}).section || "") !== section
  }

  function duration(ms) {
    return root.reduceMotion ? 0 : ms
  }

  // ─── Window ────────────────────────────────────────────────────────────────

  // Closing unmaps immediately: a fade-out would depend on the compositor
  // continuing to draw a surface that has just lost keyboard focus to the app
  // or overlay being launched, and a stalled fade left a half-transparent
  // launcher painted over the new window. Opening still fades in, which is
  // safe because the surface is visible and focused.
  visible: root.opened
  screen: root.output ? root.output : root._fallbackScreen
  anchors.top: true
  anchors.right: true
  anchors.bottom: true
  anchors.left: true
  color: "transparent"
  exclusionMode: ExclusionMode.Ignore

  WlrLayershell.layer: WlrLayer.Overlay
  WlrLayershell.namespace: "omashell-launcher"
  WlrLayershell.keyboardFocus: root.opened ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

  onOpenedChanged: {
    if (!root.opened) {
      root.closeActions(false)
      return
    }
    root.latchScreen()
    Qt.callLater(function() {
      if (root.opened) root.focusInput()
    })
  }

  // A hidden editor or menu must hand active focus back to the query input.
  // Without this, the next Ctrl+K can be delivered nowhere after a save.
  onAliasOpenChanged: {
    if (root.aliasOpen || !root.opened) return
    Qt.callLater(root.focusInput)
  }

  Component.onCompleted: {
    if (root.opened) root.latchScreen()
  }

  onRowsChanged: {
    if (root._pendingSelectId !== "") {
      var pendingIndex = root.rowIndexOf(root._pendingSelectId)
      if (pendingIndex >= 0) {
        root._pendingSelectId = ""
        root.selected = pendingIndex
        Qt.callLater(root.revealSelected)
        return
      }
    }
    if (root.rowList.length === 0) {
      root.selected = 0
      root.closeActions(false)
    } else if (root.selected >= root.rowList.length) {
      root.selected = root.rowList.length - 1
    } else if (root.selected < 0) {
      root.selected = 0
    }
    Qt.callLater(root.revealSelected)
  }

  onSelectedChanged: Qt.callLater(root.revealSelected)

  function focusedScreen() {
    var monitor = Hyprland.focusedMonitor
    if (monitor) {
      for (var i = 0; i < Quickshell.screens.length; i++)
        if (Quickshell.screens[i].name === monitor.name) return Quickshell.screens[i]
    }
    return Quickshell.screens.length > 0 ? Quickshell.screens[0] : null
  }

  // Without a host-provided `output`, remember the screen the query was opened
  // on. A fallback to Quickshell.screens[0] before Hyprland is ready (or before
  // the first screen appears) stays provisional so a real focused monitor can
  // still take over once it is known.
  function latchScreen() {
    var screen = root.focusedScreen()
    if (!screen) return
    root._fallbackScreen = screen
    root._fallbackLatched = !!Hyprland.focusedMonitor
  }

  Connections {
    target: Quickshell
    function onScreensChanged() {
      if (!root.opened) return
      if (root._fallbackLatched && root._fallbackScreen
          && Quickshell.screens.indexOf(root._fallbackScreen) !== -1) return
      root.latchScreen()
    }
  }

  Connections {
    target: Hyprland
    function onFocusedMonitorChanged() {
      // Only finish resolving the provisional fallback; an already latched
      // screen must not follow focus changes while the query is open.
      if (!root.opened || root.output || root._fallbackLatched) return
      root.latchScreen()
    }
  }

  Rectangle {
    id: scrim

    anchors.fill: parent
    visible: opacity > 0
    color: "#000000"
    opacity: root.opened ? 0.48 : 0

    // Fade in only. On close the value snaps to 0 in the same frame the
    // window unmaps, so no half-faded frame can be left on screen.
    Behavior on opacity {
      enabled: root.opened
      NumberAnimation {
        duration: root.duration(120)
        easing.type: Easing.OutQuad
      }
    }

    MouseArea {
      anchors.fill: parent
      onClicked: root.dismissed()
    }
  }

  Rectangle {
    id: card

    anchors.centerIn: parent
    width: Math.max(1, Math.min(root.cardWidth, root.width - root.cardMargin * 2))
    height: Math.max(1, Math.min(root.cardHeight, root.height - root.cardMargin * 2))
    color: Colors.background
    border.width: 1
    border.color: root.cardBorderColor
    radius: root.cardRadius
    clip: true
    opacity: root.opened ? 1 : 0
    scale: root.opened ? 1 : 0.985
    // Keys must be attached to an Item. The card is an ancestor of the input,
    // so unhandled keys bubble here from the focused TextInput; focus on the
    // card also keeps navigation usable if the input ever loses active focus.
    focus: root.opened
    Keys.onPressed: function(event) {
      event.accepted = root.handleKey(event)
    }

    Behavior on opacity {
      enabled: root.opened
      NumberAnimation {
        duration: root.duration(120)
        easing.type: Easing.OutQuad
      }
    }

    Behavior on scale {
      enabled: root.opened
      NumberAnimation {
        duration: root.duration(140)
        easing.type: Easing.OutQuad
      }
    }

    MouseArea {
      anchors.fill: parent
      acceptedButtons: Qt.AllButtons
      onClicked: root.focusInput()
    }

    // Optional explicit route breadcrumb. The controller leaves this empty for
    // searches; actual command ancestry is rendered inline on each row.
    Item {
      id: routeBar

      width: parent.width
      height: root.breadcrumbHeight
      visible: root.breadcrumb !== ""

      Text {
        id: backGlyph

        anchors.left: parent.left
        anchors.leftMargin: 22
        anchors.verticalCenter: parent.verticalCenter
        text: "\u2039"
        color: backMouse.containsMouse ? Colors.brightForeground : root.secondaryText
        font.family: Constants.fontFamily
        font.pixelSize: Constants.fontHeading
        textFormat: Text.PlainText
        renderType: Text.NativeRendering

        MouseArea {
          id: backMouse
          anchors.fill: parent
          anchors.margins: -6
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: root.backRequested()
        }
      }

      Text {
        anchors.left: backGlyph.right
        anchors.leftMargin: 10
        anchors.right: parent.right
        anchors.rightMargin: 22
        anchors.verticalCenter: parent.verticalCenter
        text: root.breadcrumb
        color: root.secondaryText
        font.family: Constants.fontFamily
        font.pixelSize: Constants.fontBodySmall
        textFormat: Text.PlainText
        elide: Text.ElideMiddle
      }
    }

    // Roomier search header: a quiet mark, then the query.
    Item {
      id: searchHeader

      y: routeBar.height
      width: parent.width
      height: root.headerHeight

      Image {
        id: headerMark

        anchors.left: parent.left
        anchors.leftMargin: 22
        anchors.verticalCenter: parent.verticalCenter
        width: 20
        height: 20
        source: Qt.resolvedUrl("../../assets/omashell-monogram.svg")
        sourceSize.width: 40
        sourceSize.height: 40
        fillMode: Image.PreserveAspectFit
        smooth: true
        opacity: 0.95
        visible: card.width >= 360
      }

      Text {
        id: placeholder

        anchors.left: headerMark.visible ? headerMark.right : parent.left
        anchors.leftMargin: headerMark.visible ? 14 : 22
        anchors.right: clearButton.visible ? clearButton.left : parent.right
        anchors.rightMargin: clearButton.visible ? 8 : 22
        anchors.verticalCenter: parent.verticalCenter
        text: "Search apps and commands\u2026"
        visible: input.text === ""
        color: root.secondaryText
        font.family: Constants.fontFamily
        font.pixelSize: Constants.fontHeading
        textFormat: Text.PlainText
        elide: Text.ElideRight
        renderType: Text.NativeRendering
      }

      TextInput {
        id: input

        anchors.left: headerMark.visible ? headerMark.right : parent.left
        anchors.leftMargin: headerMark.visible ? 14 : 22
        anchors.right: clearButton.visible ? clearButton.left : parent.right
        anchors.rightMargin: clearButton.visible ? 8 : 22
        anchors.verticalCenter: parent.verticalCenter
        focus: true
        clip: true
        readOnly: root.actionsOpen || root.aliasOpen
        maximumLength: 512
        color: Colors.brightForeground
        selectionColor: Colors.accent
        selectedTextColor: Colors.background
        font.family: Constants.fontFamily
        font.pixelSize: Constants.fontHeading
        verticalAlignment: TextInput.AlignVCenter
        onTextChanged: {
          root.closeActions(false)
          root._pendingSelectId = ""
          root.selected = 0
          list.positionViewAtBeginning()
          root.queryEdited(text)
        }

        // Handle launcher keys before TextInput's text-editing shortcuts so
        // the advertised Ctrl+K Actions shortcut always wins.
        Keys.priority: Keys.BeforeItem
        Keys.onPressed: function(event) {
          event.accepted = root.handleKey(event)
        }
      }

      Item {
        id: clearButton

        anchors.right: parent.right
        anchors.rightMargin: 18
        anchors.verticalCenter: parent.verticalCenter
        width: 22
        height: 22
        visible: input.text !== "" && card.width >= 360

        Text {
          anchors.centerIn: parent
          text: "\u2715"
          color: clearMouse.containsMouse ? Colors.brightForeground : root.secondaryText
          font.family: Constants.fontFamily
          font.pixelSize: Constants.fontBodySmall
          textFormat: Text.PlainText
          renderType: Text.NativeRendering
        }

        MouseArea {
          id: clearMouse
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: {
            root.resetInput()
            root.focusInput()
          }
        }
      }
    }

    Rectangle {
      id: headerSeparator

      y: routeBar.height + root.headerHeight
      width: parent.width
      height: 1
      color: root.separatorColor
    }

    readonly property int bodyTop: routeBar.height + root.headerHeight + 1
    readonly property int bodyHeight: Math.max(1, card.height - card.bodyTop - root.footerHeight)
    // Usable box for the pinned actions panel: never wider than the card's
    // content, and never taller than the body between its top inset and the
    // gap above the footer.
    readonly property int actionMenuMaxWidth: Math.max(1,
      card.width - (root.actionMenuSideInset + card.border.width) * 2)
    readonly property int actionMenuMaxHeight: Math.max(1,
      footer.y - card.bodyTop - root.actionMenuTopInset - root.actionMenuBottomGap)

    // Ranked results, grouped by quiet section labels.
    Item {
      id: body

      y: card.bodyTop
      width: parent.width
      height: card.bodyHeight

      ListView {
        id: list

        anchors.fill: parent
        anchors.topMargin: root.listTopMargin
        anchors.bottomMargin: root.listBottomMargin
        visible: root.rowList.length > 0
        clip: true
        // Reuse delegates while scrolling a long application list instead of
        // constructing a new row (and decoding a new icon) per position.
        reuseItems: true
        cacheBuffer: Math.round(root.rowHeight * 6)
        topMargin: 0
        spacing: 0
        boundsBehavior: Flickable.StopAtBounds
        model: root.rowList

        delegate: Item {
          id: delegate

          required property int index
          required property var modelData

          readonly property bool sectionVisible: root.sectionVisibleAt(delegate.index)
          readonly property bool isSelected: delegate.index === root.selected

          width: ListView.view.width
          height: (delegate.sectionVisible ? root.sectionHeaderHeight : 0) + root.rowHeight

          Text {
            id: sectionLabel

            width: parent.width
            height: delegate.sectionVisible ? root.sectionHeaderHeight : 0
            visible: delegate.sectionVisible
            text: String(delegate.modelData.section || "")
            color: root.secondaryText
            font.family: Constants.fontFamily
            font.pixelSize: Constants.fontBodySmall
            font.weight: Font.DemiBold
            leftPadding: root.sectionLabelInset
            verticalAlignment: Text.AlignVCenter
            textFormat: Text.PlainText
            elide: Text.ElideRight
            renderType: Text.NativeRendering
          }

          Item {
            id: rowFrame

            y: delegate.sectionVisible ? root.sectionHeaderHeight : 0
            width: parent.width
            height: root.rowHeight

            LauncherResultRow {
              x: 8
              y: 0
              width: Math.max(1, rowFrame.width - 16)
              height: rowFrame.height
              entry: delegate.modelData
              selected: delegate.isSelected
              outputScale: root.outputScale
              onActivated: function(forceNew) {
                root.activate(delegate.index, forceNew)
              }
            }

            // Contextual actions work for any row, not only the highlighted
            // one. Selecting on right-press keeps the menu's target obvious.
            TapHandler {
              acceptedButtons: Qt.RightButton
              gesturePolicy: TapHandler.ReleaseWithinBounds
              onSingleTapped: function(eventPoint) {
                if (!root.actionSupport) return
                root.openActions(delegate.index)
              }
            }
          }
        }
      }

      // Empty query or no matches. The body keeps the card's fixed proportions
      // so typing never resizes the surface.
      Item {
        anchors.fill: parent
        visible: root.rowList.length === 0

        Column {
          anchors.centerIn: parent
          width: Math.min(parent.width - 48, Constants.scaledFont(420))
          spacing: 7

          Image {
            anchors.horizontalCenter: parent.horizontalCenter
            width: 24
            height: 24
            source: Qt.resolvedUrl("../../assets/omashell-monogram.svg")
            sourceSize.width: 48
            sourceSize.height: 48
            fillMode: Image.PreserveAspectFit
            opacity: 0.55
          }

          Text {
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: input.text === ""
              ? "Search apps and commands"
              : "No matches for \u201C" + input.text + "\u201D"
            color: Colors.foreground
            font.family: Constants.fontFamily
            font.pixelSize: Constants.fontTitle
            textFormat: Text.PlainText
            elide: Text.ElideRight
            renderType: Text.NativeRendering
          }

          Text {
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: input.text === ""
              ? "Start typing a name, alias, or keyword."
              : "Try another name, alias, or keyword."
            color: root.secondaryText
            font.family: Constants.fontFamily
            font.pixelSize: Constants.fontBodySmall
            textFormat: Text.PlainText
            elide: Text.ElideRight
            renderType: Text.NativeRendering
          }
        }
      }
    }

    LauncherFooter {
      id: footer

      anchors.left: parent.left
      anchors.right: parent.right
      anchors.bottom: parent.bottom
      height: root.footerHeight
      currentRow: root.currentRow
      activationAvailable: root.currentRow !== null
      activationShortcut: root.activationShortcut
      actionsAvailable: root.actionsAvailable
      actionShortcut: root.actionShortcut
      onActionRequested: root.openActions(root.selected)
    }

    // Launch failures are rare and local; show them without moving the list.
    Rectangle {
      id: errorBanner

      anchors.left: parent.left
      anchors.right: parent.right
      anchors.bottom: footer.top
      anchors.margins: 10
      height: 30
      z: 6
      visible: root.errorMessage !== ""
      radius: 6
      color: Qt.rgba(Colors.red.r, Colors.red.g, Colors.red.b, 0.13)
      border.width: 1
      border.color: Qt.rgba(Colors.red.r, Colors.red.g, Colors.red.b, 0.28)

      Text {
        anchors.left: parent.left
        anchors.leftMargin: 10
        anchors.right: parent.right
        anchors.rightMargin: 10
        anchors.verticalCenter: parent.verticalCenter
        text: root.errorMessage
        color: Colors.red
        font.family: Constants.fontFamily
        font.pixelSize: Constants.fontCaption
        textFormat: Text.PlainText
        elide: Text.ElideRight
        renderType: Text.NativeRendering
      }
    }

    // Clicking away from an open menu closes only the menu.
    MouseArea {
      id: menuDismiss

      anchors.fill: parent
      z: 10
      visible: root.actionsOpen || root.aliasOpen
      onClicked: {
        if (root.aliasOpen) {
          root.aliasCanceled()
          return
        }
        root.closeActions()
        root.focusInput()
      }
    }

    LauncherAliasEditor {
      id: aliasEditor

      anchors.right: parent.right
      anchors.rightMargin: root.actionMenuSideInset + card.border.width
      anchors.bottom: footer.top
      anchors.bottomMargin: root.actionMenuBottomGap
      width: Math.max(1, Math.min(360, card.actionMenuMaxWidth))
      height: Math.max(1, Math.min(implicitHeight, card.actionMenuMaxHeight))
      z: 22
      visible: root.aliasOpen
      opened: root.aliasOpen
      title: root.aliasTitle
      initialValue: root.aliasInitialValue
      onSaved: function(value) { root.aliasSaved(value) }
      onCanceled: root.aliasCanceled()
    }

    LauncherActionFeedback {
      id: actionFeedback

      anchors.left: parent.left
      anchors.right: parent.right
      anchors.bottom: footer.top
      anchors.leftMargin: 10
      anchors.rightMargin: 10
      anchors.bottomMargin: 8
      height: implicitHeight
      z: 30
      visible: root.feedbackMessage !== ""
      message: root.feedbackMessage
      undoAvailable: root.feedbackUndoAvailable
      dismissible: true
      shortcut: root.feedbackShortcut
      onUndoRequested: root.feedbackUndoRequested()
      onDismissed: root.feedbackDismissed()
    }

    LauncherActionMenu {
      id: actionMenu

      // Stable card-relative anchoring: right edge inside the card border with
      // a 10px inset, bottom edge a 6px gap above the footer. Selection,
      // scrolling, row count, and how the menu was opened never move it.
      anchors.right: parent.right
      anchors.rightMargin: root.actionMenuSideInset + card.border.width
      anchors.bottom: footer.top
      anchors.bottomMargin: root.actionMenuBottomGap

      width: Math.max(1, Math.min(root.actionMenuWidth, card.actionMenuMaxWidth))
      height: Math.max(1, Math.min(implicitHeight, card.actionMenuMaxHeight))
      opened: root.actionsOpen
      actions: root.actionItems
      keyHandler: function(event) {
        return root.handleActionKey(event)
      }
      onActionTriggered: function(actionId) {
        root.runAction(actionId)
      }
    }
  }
}
