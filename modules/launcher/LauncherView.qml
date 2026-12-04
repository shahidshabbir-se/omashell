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

  // Optional split detail pane. When `detail` is non-null the surface shows the
  // rows on the left and `detailView` (a Component) beside them, the way
  // omacast hosts Clipboard History and Switch Theme in one window.
  property var detail: null
  property Component detailView: null

  // Optional filter chip in the header, such as clipboard types. The host owns
  // the list; the chip opens a dropdown, as in omacast.
  property var filters: []
  property int filterIndex: 0
  property bool filterOpen: false
  readonly property var activeFilter: root.filters.length > 0
    ? (root.filters[root.filterIndex] || root.filters[0]) : null
  readonly property bool filterIsDefault:
    !root.activeFilter || String(root.activeFilter.id) === "all"

  // Host-supplied copy for the surfaces that differ between the root search and
  // a host view such as clipboard history.
  property string placeholderText: "Search apps and commands\u2026"
  property string emptyTitle: ""
  property string emptyHint: ""
  property string footerIdentity: "omashell"
  // A host view (clipboard history) reaches the search header through a back
  // arrow instead of the shell mark, as omacast does for its pushed views.
  property bool backArrow: false

  // Identities that drive the cross-fades: the view itself, and the entry
  // behind the detail pane.
  property string primaryActionLabel: ""
  property string shortPrimaryActionLabel: ""

  // A host-owned confirmation prompt rendered above the footer:
  // { title, message, confirmLabel }. Enter accepts it, Escape cancels.
  property var confirmation: null
  readonly property bool confirmationDestructive:
    !root.confirmation || root.confirmation.destructive !== false

  // Alias editor state. The leaf reports save/cancel; the host owns the mode.
  property bool aliasOpen: false
  property string aliasTitle: ""
  property string aliasInitialValue: ""

  // Transient action feedback. The host supplies the message, undo state, and
  // shortcut it actually handles.
  property string feedbackMessage: ""
  property bool feedbackUndoAvailable: false
  property string feedbackShortcut: ""
  // Hosts whose footer already shows the message (clipboard history, like
  // omacast's footer toasts) hide the floating banner.
  property bool feedbackInFooter: false

  // Extra knobs the host may use; all have working defaults.
  property int selected: 0
  property var output: null

  signal queryEdited(string value)
  signal activated(int index, bool forceNew)
  signal actionTriggered(int index, string actionId, string rowId)
  signal aliasSaved(string value)
  signal aliasCanceled()
  signal feedbackUndoRequested()
  signal feedbackDismissed()
  signal dismissed()
  signal backRequested()
  signal filterSelected(string id)
  signal confirmationAccepted()
  signal confirmationDismissed()

  // Fallback screen for hosts that do not pin `output`. It is latched when the
  // launcher opens so a later Hyprland focus change cannot remap the layer
  // surface (and drop its keyboard focus) while the user is still typing.
  property var _fallbackScreen: null
  property bool _fallbackLatched: false

  // Actions menu state. Escape closes it before the launcher's back behavior.
  property bool actionsOpen: false

  // A row id to re-select after a preference edit reorders or rebuilds rows.
  property string _pendingSelectId: ""

  // Compare pointer positions in scene space, not in moving row delegates.
  property var _lastPointerPosition: null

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

  // Split layout: rows on the left, the host's detail view on the right.
  readonly property bool splitView: root.detail !== null && root.detailView !== null

  // Surface tokens. The launcher keeps its own proportions instead of reusing
  // bar-panel sizing.
  readonly property int cardWidth: 750
  readonly property int cardHeight: 475
  readonly property int cardMargin: 16
  readonly property int cardRadius: 10
  readonly property int headerHeight: 66
  readonly property int breadcrumbHeight: root.breadcrumb !== "" ? 28 : 0
  readonly property int footerHeight: 42
  readonly property int rowHeight: 42
  readonly property real outputScale: {
    const monitor = root.screen ? Hyprland.monitorFor(root.screen) : null
    return monitor && monitor.scale > 0 ? monitor.scale : 0
  }
  readonly property int sectionHeaderHeight: 30
  readonly property int sectionLabelInset: 12
  readonly property int listTopMargin: 4
  readonly property int listBottomMargin: 4
  // The actions panel is pinned to the card's right edge and sits just above
  // the footer, matching the reference launcher's actions panel. It must not
  // follow the selected row: the panel stays put while the list scrolls or the
  // highlight moves.
  readonly property int actionMenuWidth: 340
  readonly property int actionMenuSideInset: 10
  readonly property int actionMenuBottomGap: 6
  readonly property int actionMenuTopInset: 8
  readonly property string activationShortcut: "\u21B5"
  readonly property string actionShortcut: "Ctrl K"

  readonly property color separatorColor: Qt.rgba(
    Colors.foreground.r, Colors.foreground.g, Colors.foreground.b, 0.12)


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

  // The filter chip opens a dropdown of the host's filters, as in omacast.
  function toggleFilter() {
    if (root.filters.length === 0) return
    root.actionsOpen = false
    root.filterOpen = !root.filterOpen
    if (root.filterOpen) {
      Qt.callLater(function() {
        if (root.filterOpen) filterMenu.currentIndex = root.filterIndex
      })
    } else {
      Qt.callLater(root.focusInput)
    }
  }

  function closeFilter(restoreFocus) {
    if (!root.filterOpen) return
    root.filterOpen = false
    if (restoreFocus !== false) Qt.callLater(root.focusInput)
  }

  // omacast's Enter / Ctrl+Enter / Ctrl+Shift+Enter are the selected row's first
  // three actions, and Ctrl+1…9 picks the nth row.
  function performIndex(index) {
    var list = root.actionItems
    if (index < 0 || index >= list.length) return false
    return root.runAction(String(list[index].id))
  }

  function navigateTo(index) {
    if (root.rowList.length === 0) return
    root._lastPointerPosition = null
    root.selected = Math.max(0, Math.min(index, root.rowList.length - 1))
    // At either end, the same active row may still need to be brought back.
    Qt.callLater(root.revealSelected)
  }

  function jumpSection(direction) {
    let index = root.selected + direction
    if (direction < 0) {
      let section = root.selected
      while (section > 0 && !root.sectionVisibleAt(section)) --section
      index = section - 1
    }
    while (index > 0 && index < root.rowList.length && !root.sectionVisibleAt(index)) index += direction
    root.navigateTo(index >= root.rowList.length ? root.selected : index)
  }

  function moveSelection(delta) {
    root.navigateTo(root.selected + delta)
  }

  function activate(index, forceNew) {
    if (index < 0 || index >= root.rowList.length) return
    root.closeActions()
    root.selected = index
    root.activated(index, forceNew === true)
  }

  // Selection and scrolling follow omacast's ui/LauncherWindow.qml.
  function revealSelected() {
    if (!list || root.selected < 0 || root.selected >= list.count) return
    if (root.selected === 0) list.positionViewAtBeginning()
    else list.positionViewAtIndex(root.selected, ListView.Contain)
  }

  function hoverRow(index, item, x, y) {
    if (!root.opened || root.actionsOpen || root.filterOpen || root.aliasOpen || root.confirmation !== null) return
    const position = item.mapToItem(null, x, y)
    const last = root._lastPointerPosition
    // Synthetic hover from a recycled row has the same scene position as
    // before it scrolled. Accumulate tiny movements until the pointer moves.
    if (last && Math.hypot(position.x - last.x, position.y - last.y) < 2) return
    root._lastPointerPosition = position
    if (last) {
      root.selected = index
      Qt.callLater(root.revealSelected)
    }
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
    root.filterOpen = false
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
    // A host confirmation owns Enter and Escape while it is up.
    if (root.confirmation !== null) {
      if (event.key === Qt.Key_Escape) root.confirmationDismissed()
      else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) root.confirmationAccepted()
      return true
    }
    var ctrl = (event.modifiers & Qt.ControlModifier) !== 0
    var shift = (event.modifiers & Qt.ShiftModifier) !== 0
    var alt = (event.modifiers & Qt.AltModifier) !== 0

    // Ctrl+T is the undo shortcut shown by the feedback leaf.
    if (ctrl && !shift && !alt && event.key === Qt.Key_T && root.feedbackUndoAvailable) {
      root.feedbackUndoRequested()
      return true
    }
    if (root.actionsOpen) return root.handleActionKey(event)

    // Filter dropdown open: its own search input owns printable keys.
    if (root.filterOpen) return root.handleFilterKey(event)

    // Clipboard rows carry their own actions; performOffered only fires when the
    // selected row offers that action, so root-search rows are unaffected.
    if (root.filters.length > 0 && ctrl && !shift && !alt && event.key === Qt.Key_P) {
      root.toggleFilter()
      return true
    }
    if (ctrl && !shift && !alt && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)) {
      if (root.performOffered(["copy"])) return true
    }
    if (ctrl && shift && !alt && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)) {
      // Always consumed, as in omacast: a row with fewer than three actions
      // must not fall through and paste.
      root.performIndex(2)
      return true
    }
    if (ctrl && !shift && !alt && event.key >= Qt.Key_1 && event.key <= Qt.Key_9) {
      if (root.rowList.length > event.key - Qt.Key_1) {
        root.activate(event.key - Qt.Key_1, false)
        return true
      }
    }
    if (ctrl && !shift && !alt && (event.key === Qt.Key_Up || event.key === Qt.Key_Down)) {
      root.jumpSection(event.key === Qt.Key_Up ? -1 : 1)
      return true
    }
    if (ctrl && !shift && !alt && event.key === Qt.Key_O) {
      if (root.performOffered(["open-link"])) return true
    }
    if (ctrl && shift && !alt && event.key === Qt.Key_P) {
      if (root.performOffered(["pin", "unpin"])) return true
    }
    if (ctrl && shift && !alt && event.key === Qt.Key_D) {
      if (root.performOffered(["delete-all-entries"])) return true
    }
    if (ctrl && !shift && !alt && event.key === Qt.Key_D) {
      if (root.performOffered(["delete-entry"])) return true
    }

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
      root.moveSelection(event.key === Qt.Key_PageUp ? -8 : 8)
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

  function handleFilterKey(event) {
    var ctrl = (event.modifiers & Qt.ControlModifier) !== 0
    if (event.key === Qt.Key_Escape || (ctrl && event.key === Qt.Key_P)) {
      root.toggleFilter()
      return true
    }
    if (event.key === Qt.Key_Up || event.key === Qt.Key_Down) {
      filterMenu.moveSelection(event.key === Qt.Key_Up ? -1 : 1)
      return true
    }
    if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
      filterMenu.activateCurrent()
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

  // ─── Window ────────────────────────────────────────────────────────────────

  // Unmap immediately so keyboard focus returns to the app beneath.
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
    root._lastPointerPosition = null
    if (!root.opened) {
      root.closeActions(false)
      root.filterOpen = false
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
    root._lastPointerPosition = null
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

  MouseArea {
    anchors.fill: parent
    onClicked: root.dismissed()
  }

  Rectangle {
    id: card

    anchors.horizontalCenter: parent.horizontalCenter
    y: Math.max(root.cardMargin, Math.min(Math.round(root.height / 4), root.height - height - root.cardMargin))
    width: Math.max(1, Math.min(root.cardWidth, root.width - root.cardMargin * 2))
    height: Math.max(1, Math.min(root.cardHeight, root.height - root.cardMargin * 2))
    color: Colors.background
    border.width: 2
    border.color: Colors.foreground
    radius: root.cardRadius
    clip: true
    // Keys must be attached to an Item. The card is an ancestor of the input,
    // so unhandled keys bubble here from the focused TextInput; focus on the
    // card also keeps navigation usable if the input ever loses active focus.
    focus: root.opened
    Keys.onPressed: function(event) {
      event.accepted = root.handleKey(event)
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
        color: Colors.foreground
        opacity: 0.7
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
        color: Colors.foreground
        opacity: 0.55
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
        visible: !root.backArrow && card.width >= 360
      }

      Text {
        id: backArrowMark

        anchors.left: parent.left
        anchors.leftMargin: 22
        anchors.verticalCenter: parent.verticalCenter
        width: 20
        height: 20
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        visible: root.backArrow && card.width >= 360
        text: "\u2190"
        color: Colors.foreground
        opacity: 0.7
        font.family: Constants.fontFamily
        font.pixelSize: Constants.scaledFont(15)
        textFormat: Text.PlainText
        renderType: Text.NativeRendering
        Accessible.role: Accessible.Button
        Accessible.name: "Back"
        Accessible.onPressAction: root.backRequested()

        MouseArea {
          anchors.fill: parent
          anchors.margins: -6
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: root.backRequested()
        }
      }

      Text {
        id: placeholder

        anchors.left: root.backArrow ? backArrowMark.right
          : (headerMark.visible ? headerMark.right : parent.left)
        anchors.leftMargin: root.backArrow || headerMark.visible ? 14 : 22
        anchors.right: filterChip.visible ? filterChip.left : parent.right
        anchors.rightMargin: filterChip.visible ? 12 : 20
        anchors.verticalCenter: parent.verticalCenter
        text: root.placeholderText
        visible: input.text === ""
        opacity: 0.45
        color: Colors.foreground
        font.family: Constants.fontFamily
        font.pixelSize: Constants.fontHeading
        textFormat: Text.PlainText
        elide: Text.ElideRight
        renderType: Text.NativeRendering
      }

      TextInput {
        id: input

        anchors.left: root.backArrow ? backArrowMark.right
          : (headerMark.visible ? headerMark.right : parent.left)
        anchors.leftMargin: root.backArrow || headerMark.visible ? 14 : 22
        anchors.right: filterChip.visible ? filterChip.left : parent.right
        anchors.rightMargin: filterChip.visible ? 12 : 20
        anchors.verticalCenter: parent.verticalCenter
        focus: true
        clip: true
        readOnly: root.actionsOpen || root.aliasOpen || root.filterOpen
        maximumLength: 512
        color: Colors.foreground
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

      // Host view filter (clipboard types). The host owns the list; the chip
      // only shows the current entry and asks for the next one.
      Item {
        id: filterChip

        anchors.right: parent.right
        anchors.rightMargin: 16
        anchors.verticalCenter: parent.verticalCenter
        width: chipLabel.implicitWidth + 20
        height: 28
        visible: root.filters.length > 0 && card.width >= 360

        Accessible.role: Accessible.Button
        Accessible.name: "Filter: " + String((root.filters[root.filterIndex] || {}).title || "")
        Accessible.onPressAction: root.toggleFilter()

        Rectangle {
          anchors.fill: parent
          radius: 6
          color: Qt.rgba(Colors.foreground.r, Colors.foreground.g, Colors.foreground.b,
            root.filterOpen ? 0.12 : 0.06)
          border.width: 1
          border.color: root.separatorColor
        }

        Text {
          id: chipLabel
          anchors.centerIn: parent
          text: String((root.filters[root.filterIndex] || {}).title || "") + " \u25BE"
          color: Colors.foreground
          opacity: root.filterIsDefault ? 0.7 : 1
          font.family: Constants.fontFamily
          font.pixelSize: Constants.fontBodySmall
          textFormat: Text.PlainText
        }

        MouseArea {
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: root.toggleFilter()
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

      x: card.border.width + 8
      y: card.bodyTop
      width: Math.max(1, parent.width - x * 2)
      height: card.bodyHeight

      // Split layout: the list keeps the left column and the host's detail
      // view fills the rest, as in omacast's clipboard view.
      readonly property int splitWidth: root.splitView
        ? Math.max(1, Math.round(body.width * 0.4)) : body.width

      ListView {
        id: list
        objectName: "launcherResults"

        x: 0
        y: root.listTopMargin
        width: body.splitWidth
        height: Math.max(1, body.height - root.listTopMargin - root.listBottomMargin)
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
            color: Colors.foreground
            opacity: 0.5
            font.family: Constants.fontFamily
            font.pixelSize: Constants.fontCaption
            font.weight: Font.DemiBold
            leftPadding: root.sectionLabelInset
            bottomPadding: 6
            verticalAlignment: Text.AlignBottom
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
              id: resultRow

              width: rowFrame.width
              height: rowFrame.height
              entry: delegate.modelData
              selected: delegate.isSelected
              outputScale: root.outputScale
              // The split list is narrow; clipboard rows keep their relative
              // time visible there, as omacast does.
              keepTypeVisible: root.splitView
              // omacast marks favorites and pinned clipboard entries with a star.
              pinned: delegate.modelData.pinned === true || delegate.modelData.favorite === true
              titlePixelSize: Constants.fontTitle
              onPointerMoved: function(x, y) {
                root.hoverRow(delegate.index, resultRow, x, y)
              }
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

      Rectangle {
        id: splitDivider

        x: body.splitWidth
        width: 1
        height: body.height
        visible: root.splitView
        color: root.separatorColor
      }

      Loader {
        x: body.splitWidth + (root.splitView ? 1 : 0)
        y: 0
        width: Math.max(1, body.width - x)
        height: body.height
        visible: root.splitView
        sourceComponent: root.splitView ? root.detailView : null
        onLoaded: if (item) item.detail = Qt.binding(function() { return root.detail })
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
            width: 30
            height: 30
            source: Qt.resolvedUrl("../../assets/omashell-monogram.svg")
            sourceSize.width: 48
            sourceSize.height: 48
            fillMode: Image.PreserveAspectFit
            opacity: 0.55
          }

          Text {
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: root.emptyTitle !== ""
              ? root.emptyTitle
              : (input.text === ""
                ? "Search apps and commands"
                : "No matches for \u201C" + input.text + "\u201D")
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
            text: root.emptyHint !== ""
              ? root.emptyHint
              : (input.text === ""
                ? "Start typing a name, alias, or keyword."
                : "Try another name, alias, or keyword.")
            color: Colors.foreground
            opacity: 0.55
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
      identityText: root.footerIdentity
      primaryActionLabel: root.primaryActionLabel
      shortPrimaryActionLabel: root.shortPrimaryActionLabel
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
      visible: root.actionsOpen || root.aliasOpen || root.filterOpen
      onClicked: {
        if (root.aliasOpen) {
          root.aliasCanceled()
          return
        }
        if (root.filterOpen) {
          root.closeFilter()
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
      visible: root.feedbackMessage !== "" && !root.feedbackInFooter
      message: root.feedbackMessage
      undoAvailable: root.feedbackUndoAvailable
      dismissible: true
      shortcut: root.feedbackShortcut
      onUndoRequested: root.feedbackUndoRequested()
      onDismissed: root.feedbackDismissed()
    }

    // Host confirmation (clearing the whole clipboard history): a centered
    // dialog over the card, as in omacast. Enter confirms, Escape cancels.
    Rectangle {
      anchors.fill: parent
      visible: root.confirmation !== null
      z: 40
      color: Qt.rgba(0, 0, 0, 0.35)

      MouseArea {
        anchors.fill: parent
        onClicked: root.confirmationDismissed()
      }

      Rectangle {
        anchors.centerIn: parent
        width: Math.min(320, card.width - 40)
        height: confirmColumn.implicitHeight + 36
        radius: Constants.scaledFont(8)
        color: Colors.background
        border.width: 1
        border.color: Qt.rgba(Colors.foreground.r, Colors.foreground.g, Colors.foreground.b, 0.18)

        MouseArea { anchors.fill: parent }

        Column {
          id: confirmColumn

          anchors.left: parent.left
          anchors.right: parent.right
          anchors.top: parent.top
          anchors.margins: 18
          spacing: 10

          Text {
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: String(root.confirmation?.title ?? "")
            color: Colors.foreground
            wrapMode: Text.Wrap
            font.family: Constants.fontFamily
            font.pixelSize: Constants.fontTitle
            font.bold: true
            textFormat: Text.PlainText
          }

          Text {
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            visible: text !== ""
            text: String(root.confirmation?.message ?? "")
            color: Colors.foreground
            opacity: 0.7
            wrapMode: Text.Wrap
            font.family: Constants.fontFamily
            font.pixelSize: Constants.fontBodySmall
            textFormat: Text.PlainText
          }

          Item { width: 1; height: 4 }

          Row {
            anchors.horizontalCenter: parent.horizontalCenter
            spacing: 10

            Rectangle {
              width: (confirmColumn.width - 10) / 2
              height: 34
              radius: Constants.scaledFont(8)
              color: Qt.rgba(Colors.foreground.r, Colors.foreground.g, Colors.foreground.b, 0.08)

              Text {
                anchors.centerIn: parent
                text: "Cancel  Esc"
                color: Colors.foreground
                font.family: Constants.fontFamily
                font.pixelSize: Constants.fontBody
                textFormat: Text.PlainText
              }

              MouseArea {
                id: cancelConfirm
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.confirmationDismissed()
              }
            }

            Rectangle {
              width: (confirmColumn.width - 10) / 2
              height: 34
              radius: Constants.scaledFont(8)
              color: root.confirmationDestructive ? "#d9e06c75"
                : Qt.rgba(Colors.foreground.r, Colors.foreground.g, Colors.foreground.b, 0.08)

              Text {
                anchors.centerIn: parent
                text: String(root.confirmation?.confirmLabel ?? "OK") + "  \u21B5"
                color: root.confirmationDestructive ? "#ffffff" : Colors.foreground
                font.family: Constants.fontFamily
                font.pixelSize: Constants.fontBody
                textFormat: Text.PlainText
              }

              MouseArea {
                id: acceptConfirm
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.confirmationAccepted()
              }
            }
          }
        }
      }
    }

    LauncherActionMenu {
      id: filterMenu

      anchors.right: parent.right
      anchors.rightMargin: root.actionMenuSideInset + card.border.width
      anchors.top: parent.top
      anchors.topMargin: searchHeader.y + root.headerHeight + 5
      width: Math.max(1, Math.min(240, card.actionMenuMaxWidth))
      height: Math.max(1, Math.min(implicitHeight, card.actionMenuMaxHeight))
      opened: root.filterOpen
      placeholder: "Filter\u2026"
      actions: root.filters.map(function(filter, index) {
        return {
          id: String(filter.id),
          label: String(filter.title || ""),
          section: "filter",
          glyph: index === root.filterIndex ? "\u2713" : ""
        }
      })
      keyHandler: function(event) {
        return root.handleFilterKey(event)
      }
      onActionTriggered: function(id) {
        var index = -1
        for (var i = 0; i < root.filters.length; i++)
          if (String(root.filters[i].id) === id) { index = i; break }
        if (index < 0) return
        root.closeFilter()
        root.selected = 0
        list.positionViewAtBeginning()
        root.filterSelected(id)
      }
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
