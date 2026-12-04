import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import qs.common
import qs.config
import qs.modules.launcher
import "vendor/ClipboardHistory.js" as History

Scope {
  id: root

  property bool captureEnabled: false
  property string duration: "P1W"
  property var disabledApplications: []
  property bool opened: false
  property var output: null
  property var pasteTarget: null
  property var pendingPasteTarget: null
  property bool confirmingClear: false
  property bool confirmSelected: false
  property bool actionsOpen: false
  property bool filterOpen: false
  property int filterIndex: 0
  property string selectedId: ""
  property double now: Date.now()

  readonly property var filters: History.FILTERS
  // omacast leaves clipboard action icons empty; the picker shares the
  // launcher's menu, so give each action the same icon language.
  readonly property var actionGlyphs: ({
    paste: "\uf0ea", copy: "\uf0c5", "open-link": "\uf08e",
    pin: "\uf08d", unpin: "\uf08d",
    "delete-entry": "\uf2ed", "delete-all-entries": "\uf1f8"
  })
  readonly property int rowHeight: Math.max(34, Constants.scaledFont(42))
  readonly property int sectionHeight: Math.max(22, Constants.scaledFont(30))
  readonly property var rows: {
    if (!root.opened) return []
    const entries = new Map(store.entries.map(entry => [entry.id, entry]))
    const groups = History.sections(store.entries, search.text, root.filters[root.filterIndex].id, root.now)
    const results = []
    for (const group of groups) {
      for (let i = 0; i < group.rows.length; i++) {
        const row = group.rows[i].candidate
        const entry = entries.get(row.id.slice("clipboard:".length))
        if (entry) results.push({ entry: entry, header: i === 0 ? group.title : "",
          title: row.title, time: row.typeLabel, glyph: row.glyph })
      }
    }
    return results
  }
  readonly property int ownEntries: store.entries.length
  readonly property int selectedIndex: root.rows.findIndex(row => row.entry.id === root.selectedId)
  readonly property var current: root.rows[Math.max(0, root.selectedIndex)]?.entry ?? null
  readonly property var detail: root.current ? History.detail(root.current) : null
  readonly property string imagePath: root.opened && root.current?.type === "image" ? root.current.path || "" : ""
  readonly property color divider: Qt.rgba(Colors.foreground.r, Colors.foreground.g, Colors.foreground.b, 0.18)
  readonly property var actions: {
    if (!root.current || !store.ready) return []
    const source = root.pasteTarget ? root.pasteTarget.appId : ""
    const app = source ? DesktopEntries.heuristicLookup(source) : null
    return History.actionsFor(root.current, app?.name || source).filter(action => {
      if (action.id === "open-link") return root.openTarget(root.current) !== ""
      if (action.id === "delete-all-entries") return store.entries.some(entry => typeof entry.pinned !== "number")
      return true
    }).map(action => ({ id: action.id, label: action.title, shortcut: action.shortcut,
      section: action.section, glyph: root.actionGlyphs[action.id] || action.icon }))
  }

  ClipboardStore {
    id: store
    enabled: root.captureEnabled
    duration: root.duration
    disabledApplications: root.disabledApplications
    onCopied: function(paste) {
      const target = root.opened && paste ? root.pasteTarget : null
      root.close()
      if (target) {
        root.pendingPasteTarget = target
        pasteTimer.restart()
      }
    }
  }

  function toggle() {
    if (root.opened) { root.close(); return }
    const monitor = Hyprland.focusedMonitor
    root.output = Quickshell.screens.find(screen => monitor && screen.name === monitor.name)
      || Quickshell.screens[0] || null
    if (!root.output) return
    root.pasteTarget = ToplevelManager.activeToplevel
    root.now = Date.now()
    root.opened = true
    Qt.callLater(root.focusSearch)
  }

  function close() {
    root.opened = false
    root.actionsOpen = false
    root.filterOpen = false
    root.confirmingClear = false
    root.pasteTarget = null
    root.filterIndex = 0
    search.clear()
    root.selectedId = ""
  }

  function focusSearch() { if (root.opened && !root.actionsOpen && !root.filterOpen) search.forceActiveFocus() }

  function select(index) {
    if (!root.rows.length) return
    const safe = Math.min(root.rows.length - 1, Math.max(0, index))
    root.selectedId = root.rows[safe].entry.id
    list.positionViewAtIndex(safe, ListView.Contain)
  }

  function resetSelection() {
    root.selectedId = root.rows.length ? root.rows[0].entry.id : ""
    list.positionViewAtBeginning()
  }

  function selectFilter(index) {
    root.filterOpen = false
    root.filterIndex = (index + root.filters.length) % root.filters.length
    root.resetSelection()
    Qt.callLater(root.focusSearch)
  }

  function toggleFilter() {
    if (!store.ready) return
    root.actionsOpen = false
    root.filterOpen = !root.filterOpen
    if (root.filterOpen) Qt.callLater(function() { if (root.filterOpen) filterMenu.currentIndex = root.filterIndex })
    else Qt.callLater(root.focusSearch)
  }

  function toggleActions() {
    if (!root.actions.length) return
    root.filterOpen = false
    root.actionsOpen = !root.actionsOpen
    if (!root.actionsOpen) Qt.callLater(root.focusSearch)
  }

  function closeActions() {
    root.actionsOpen = false
    Qt.callLater(root.focusSearch)
  }

  function openTarget(entry) {
    if (!entry || entry.type !== "text") return ""
    const paths = History.filePaths(entry.text)
    if (paths.length) return paths[0]
    const text = entry.text.trim()
    return /^(https?:\/\/|mailto:)\S+$/i.test(text) ? text : ""
  }

  function perform(action) {
    if (!store.ready || !root.actions.some(item => item.id === action)) return
    root.closeActions()
    if (action === "delete-all-entries") {
      root.confirmSelected = false
      root.confirmingClear = true
    } else if (action === "copy" || action === "paste") {
      store.copy(root.current, action === "paste")
    } else if (action === "pin" || action === "unpin") {
      store.pin(root.current.id, action === "pin")
    } else if (action === "delete-entry") {
      store.remove(root.current.id)
    } else if (action === "open-link") {
      const target = root.openTarget(root.current)
      if (target) {
        root.close()
        Quickshell.execDetached(["xdg-open", target])
      }
    }
  }

  function handleActionKey(event) {
    if (event.key === Qt.Key_Escape || (event.key === Qt.Key_K && event.modifiers === Qt.ControlModifier)) {
      root.closeActions()
      return true
    }
    if (event.key === Qt.Key_Up || event.key === Qt.Key_Down) {
      actionMenu.moveSelection(event.key === Qt.Key_Up ? -1 : 1)
      return true
    }
    if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
      actionMenu.activateCurrent()
      return true
    }
    return false
  }

  function handleFilterKey(event) {
    if (event.key === Qt.Key_Escape || (event.key === Qt.Key_P && event.modifiers === Qt.ControlModifier)) {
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

  function handleKey(event) {
    const key = event.key
    const ctrl = (event.modifiers & Qt.ControlModifier) !== 0
    const shift = (event.modifiers & Qt.ShiftModifier) !== 0
    const enter = key === Qt.Key_Return || key === Qt.Key_Enter
    if (root.confirmingClear) {
      if (key === Qt.Key_Escape) root.confirmingClear = false
      else if (key === Qt.Key_Left || key === Qt.Key_Right) root.confirmSelected = key === Qt.Key_Right
      else if (enter) {
        root.confirmingClear = false
        if (root.confirmSelected) store.clearUnpinned()
      }
      return true
    }
    switch (key) {
    case Qt.Key_Escape:
      if (search.text) search.clear()
      else if (root.filterIndex) root.selectFilter(0)
      else root.close()
      return true
    case Qt.Key_Tab:
    case Qt.Key_Backtab: root.selectFilter(root.filterIndex + (shift || key === Qt.Key_Backtab ? -1 : 1)); return true
    case Qt.Key_Up: root.select(Math.max(0, root.selectedIndex) - 1); return true
    case Qt.Key_Down: root.select(Math.max(0, root.selectedIndex) + 1); return true
    case Qt.Key_PageUp: root.select(Math.max(0, root.selectedIndex) - 6); return true
    case Qt.Key_PageDown: root.select(Math.max(0, root.selectedIndex) + 6); return true
    case Qt.Key_Delete: root.perform(shift ? "delete-all-entries" : "delete-entry"); return true
    }
    if (enter && !(event.modifiers & Qt.AltModifier)) root.perform(ctrl || shift ? "copy" : "paste")
    else if (ctrl && key === Qt.Key_K) root.toggleActions()
    else if (ctrl && key === Qt.Key_D) root.perform(shift ? "delete-all-entries" : "delete-entry")
    else if (ctrl && key === Qt.Key_P && shift) root.perform(typeof root.current?.pinned === "number" ? "unpin" : "pin")
    else if (ctrl && key === Qt.Key_P) root.toggleFilter()
    else if (ctrl && key === Qt.Key_O) root.perform("open-link")
    else return false
    return true
  }

  function swatch(value) {
    if (!value || value.length !== 9) return value || "transparent"
    return "#" + value.slice(7) + value.slice(1, 7) // CSS #RRGGBBAA → Qt #AARRGGBB
  }

  onRowsChanged: {
    if (root.selectedId && root.selectedIndex < 0) root.resetSelection()
    if (!root.rows.length && root.actionsOpen) root.closeActions()
  }

  Timer { interval: 60000; repeat: true; running: root.opened; onTriggered: root.now = Date.now() }
  Timer {
    id: pasteTimer
    interval: 150
    onTriggered: {
      const target = root.pendingPasteTarget
      root.pendingPasteTarget = null
      // Do not send data to a different app if focus changed while closing.
      if (!target || ToplevelManager.activeToplevel !== target || root.opened) return
      const terminal = /alacritty|kitty|^foot(?:client)?$|wezterm|ghostty|konsole|gnome[-.]terminal|ptyxis|herdr/i.test(target.appId)
      Quickshell.execDetached(terminal
        ? ["wtype", "-M", "ctrl", "-M", "shift", "-k", "v", "-m", "shift", "-m", "ctrl"]
        : ["wtype", "-M", "shift", "-k", "Insert", "-m", "shift"])
    }
  }

  Connections {
    target: Quickshell
    function onScreensChanged() { if (root.opened && !Quickshell.screens.includes(root.output)) root.close() }
  }

  PanelWindow {
    visible: root.opened
    screen: root.output
    anchors { top: true; bottom: true; left: true; right: true }
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "omashell-clipboard"
    WlrLayershell.keyboardFocus: root.opened ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    Rectangle { anchors.fill: parent; color: "#7a000000" }
    MouseArea { anchors.fill: parent; onClicked: root.close() }

    Rectangle {
      id: card
      anchors.horizontalCenter: parent.horizontalCenter
      y: Math.max(16, Math.min(parent.width < 500 ? Constants.barHeight + 16 : Math.round(parent.height / 4),
        parent.height - height - 16))
      width: Math.max(1, Math.min(750, parent.width - 32))
      height: Math.max(1, Math.min(475, parent.height - (parent.width < 500 ? Constants.barHeight : 0) - 32))
      color: Colors.background
      border.color: Qt.tint(Colors.background,
        Qt.rgba(Colors.foreground.r, Colors.foreground.g, Colors.foreground.b, 0.42))
      border.width: 1
      radius: 10
      clip: true
      MouseArea { anchors.fill: parent; onClicked: root.focusSearch() }

      ColumnLayout {
        anchors.fill: parent
        anchors.margins: 1
        spacing: 0

        Item {
          id: header
          Layout.fillWidth: true
          Layout.preferredHeight: 66

          Text {
            id: back
            anchors.left: parent.left
            anchors.leftMargin: 18
            anchors.verticalCenter: parent.verticalCenter
            width: 28
            height: 28
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            text: "\uf060"
            color: Colors.foreground
            font.family: Constants.fontFamily
            font.pixelSize: Constants.fontTitle
            Accessible.role: Accessible.Button
            Accessible.name: "Close Clipboard History"
            Accessible.onPressAction: root.close()
            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.close() }
          }

          Text {
            anchors.fill: search
            verticalAlignment: Text.AlignVCenter
            text: "Type to filter entries…"
            visible: !search.text
            color: Colors.foreground
            opacity: 0.58
            font: search.font
            elide: Text.ElideRight
          }
          TextInput {
            id: search
            anchors.left: back.right
            anchors.leftMargin: 12
            anchors.right: filterButton.left
            anchors.rightMargin: 12
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            focus: true
            clip: true
            verticalAlignment: TextInput.AlignVCenter
            font.family: Constants.fontFamily
            font.pixelSize: Constants.fontHeading
            color: Colors.brightForeground
            selectionColor: Colors.accent
            selectedTextColor: Colors.background
            maximumLength: 512
            Accessible.role: Accessible.EditableText
            Accessible.name: "Search clipboard history"
            onTextChanged: root.resetSelection()
            Keys.priority: Keys.BeforeItem
            Keys.onPressed: function(event) { event.accepted = !inputMethodComposing && root.handleKey(event) }
          }

          Rectangle {
            id: filterButton
            anchors.right: parent.right
            anchors.rightMargin: 16
            anchors.verticalCenter: parent.verticalCenter
            width: filterLabel.implicitWidth + 20
            height: 28
            radius: 6
            color: Qt.rgba(Colors.foreground.r, Colors.foreground.g, Colors.foreground.b, root.filterOpen ? 0.12 : 0.06)
            border.color: root.divider
            visible: store.ready && !root.confirmingClear
            Accessible.role: Accessible.Button
            Accessible.name: "Filter: " + root.filters[root.filterIndex].title
            Accessible.onPressAction: root.toggleFilter()
            Text {
              id: filterLabel
              anchors.centerIn: parent
              text: root.filters[root.filterIndex].title + "  ▾"
              color: Colors.foreground
              font.family: Constants.fontFamily
              font.pixelSize: Constants.fontBodySmall
              textFormat: Text.PlainText
            }
            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.toggleFilter() }
          }
        }

        Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: root.divider }

        RowLayout {
          Layout.fillWidth: true
          Layout.fillHeight: true
          Layout.leftMargin: 8
          Layout.rightMargin: 8
          spacing: 0
          visible: root.rows.length > 0 && !root.confirmingClear

          ListView {
            id: list
            Layout.fillWidth: !details.visible
            Layout.fillHeight: true
            Layout.preferredWidth: Math.round((card.width - 18) * 0.4)
            Layout.topMargin: 4
            Layout.bottomMargin: 4
            clip: true
            reuseItems: true
            cacheBuffer: Math.round(root.rowHeight * 6)
            boundsBehavior: Flickable.StopAtBounds
            model: root.rows
            currentIndex: root.selectedIndex
            delegate: Item {
              id: row
              required property int index
              required property var modelData
              width: ListView.view.width
              height: root.rowHeight + (sectionLabel.visible ? root.sectionHeight : 0)
              Text {
                id: sectionLabel
                anchors.left: parent.left
                anchors.leftMargin: 10
                height: root.sectionHeight
                visible: row.modelData.header !== ""
                text: row.modelData.header
                textFormat: Text.PlainText
                verticalAlignment: Text.AlignVCenter
                color: Colors.foreground
                opacity: 0.8
                font.family: Constants.fontFamily
                font.pixelSize: Constants.fontBodySmall
              }
              LauncherResultRow {
                anchors.bottom: parent.bottom
                width: parent.width
                height: root.rowHeight
                titlePixelSize: Constants.fontTitle
                keepTypeVisible: true
                pinned: typeof row.modelData.entry.pinned === "number"
                selected: root.current?.id === row.modelData.entry.id
                entry: ({ title: row.modelData.title, glyph: row.modelData.glyph, type: row.modelData.time })
                onActivated: function(forceCopy) {
                  root.select(row.index)
                  root.perform(forceCopy ? "copy" : "paste")
                }
                HoverHandler {
                  onPointChanged: if (hovered && !root.actionsOpen && !root.filterOpen) root.selectedId = row.modelData.entry.id
                }
                TapHandler {
                  acceptedButtons: Qt.RightButton
                  onTapped: {
                    root.select(row.index)
                    if (root.actions.length) root.actionsOpen = true
                  }
                }
              }
            }
          }

          Rectangle {
            Layout.fillHeight: true
            Layout.preferredWidth: 1
            visible: details.visible
            color: root.divider
          }

          ColumnLayout {
            id: details
            Layout.fillHeight: true
            Layout.fillWidth: true
            Layout.topMargin: 14
            Layout.leftMargin: 14
            Layout.rightMargin: 14
            Layout.bottomMargin: 8
            visible: card.width >= 500
            spacing: 5

            Item {
              id: previewPane
              Layout.fillWidth: true
              Layout.fillHeight: true
              clip: true

              // Two images: the next one decodes hidden while the current one
              // stays up, so arrowing through clips never flashes an empty pane.
              readonly property string wanted: root.imagePath
                ? "file://" + root.imagePath.split("/").map(encodeURIComponent).join("/") : ""
              property int front: 0
              onWantedChanged: {
                const back = images.itemAt(1 - previewPane.front)
                if (!back) return
                back.source = previewPane.wanted
                if (back.status !== Image.Loading) previewPane.front = 1 - previewPane.front
              }

              Repeater {
                id: images
                model: 2

                Image {
                  required property int index
                  anchors.fill: parent
                  visible: index === previewPane.front && previewPane.wanted !== ""
                  fillMode: Image.PreserveAspectFit
                  asynchronous: true
                  cache: true
                  sourceSize.width: Math.max(1, Math.round(width * Screen.devicePixelRatio))
                  sourceSize.height: Math.max(1, Math.round(height * Screen.devicePixelRatio))
                  Component.onCompleted: if (index === 0) source = previewPane.wanted
                  onStatusChanged: if (index !== previewPane.front && source === previewPane.wanted
                    && status !== Image.Loading) previewPane.front = index
                }
              }
              Text {
                anchors.fill: parent
                visible: !previewPane.wanted && !root.detail?.color
                text: root.detail?.text ?? ""
                textFormat: Text.PlainText
                wrapMode: Text.WrapAnywhere
                elide: Text.ElideRight
                color: Colors.foreground
                font.family: Constants.fontFamily
                font.pixelSize: Constants.fontBodySmall
              }
              Column {
                anchors.centerIn: parent
                visible: !!root.detail?.color
                spacing: 6
                Rectangle { width: 76; height: 76; radius: 6; color: root.swatch(root.detail?.color) }
                Text { text: root.detail?.color ?? ""; color: Colors.foreground; font.family: Constants.fontFamily }
              }
            }

            Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: root.divider }
            Text {
              text: "Information"
              color: Colors.foreground
              opacity: 0.8
              font.bold: true
              font.family: Constants.fontFamily
              font.pixelSize: Constants.fontBodySmall
            }
            Repeater {
              model: root.detail?.info ?? []
              delegate: RowLayout {
                required property var modelData
                Layout.fillWidth: true
                Text {
                  text: modelData.label
                  textFormat: Text.PlainText
                  color: Colors.foreground
                  opacity: 0.75
                  font.family: Constants.fontFamily
                  font.pixelSize: Constants.fontCaption
                }
                Text {
                  Layout.fillWidth: true
                  horizontalAlignment: Text.AlignRight
                  text: modelData.value
                  textFormat: Text.PlainText
                  elide: Text.ElideRight
                  color: Colors.foreground
                  font.family: Constants.fontFamily
                  font.pixelSize: Constants.fontCaption
                }
              }
            }
          }
        }

        Item {
          Layout.fillWidth: true
          Layout.fillHeight: true
          visible: root.rows.length === 0 || root.confirmingClear
          ColumnLayout {
            anchors.centerIn: parent
            width: parent.width
            spacing: 12
            Column {
              Layout.alignment: Qt.AlignHCenter
              spacing: 5
              Rectangle {
                anchors.horizontalCenter: parent.horizontalCenter
                width: 26
                height: 26
                radius: 6
                color: "transparent"
                border.width: 1
                border.color: Qt.rgba(Colors.accent.r, Colors.accent.g, Colors.accent.b, 0.65)
                Rectangle {
                  anchors.centerIn: parent
                  width: 8
                  height: 8
                  radius: 1
                  color: Qt.rgba(Colors.accent.r, Colors.accent.g, Colors.accent.b, 0.85)
                }
              }
              Text {
                text: root.confirmingClear ? "Delete All Entries"
                  : store.error || (!store.ready ? "Loading…"
                    : store.entries.length ? "No results" : "No Clipboard Entries")
                color: Colors.foreground
                font.family: Constants.fontFamily
                font.pixelSize: Constants.fontTitle
              }
              Text {
                text: root.confirmingClear
                  ? "This removes every unpinned entry from Clipboard History. Pinned entries are kept."
                  : !store.ready || store.error || store.entries.length ? ""
                  : root.captureEnabled ? "Copy something and it shows up here."
                  : "Recording is off: clipboard.enabled is false in shell.json."
                color: Colors.foreground
                opacity: 0.55
                font.family: Constants.fontFamily
                font.pixelSize: Constants.fontBodySmall
              }
            }
            Row {
              Layout.alignment: Qt.AlignHCenter
              spacing: 8
              visible: root.confirmingClear
              Button { text: "Cancel"; selected: !root.confirmSelected; onActivated: root.confirmingClear = false }
              Button {
                text: "Delete All"
                selected: root.confirmSelected
                onActivated: { root.confirmingClear = false; store.clearUnpinned() }
              }
            }
          }
        }

        LauncherFooter {
          id: footer
          Layout.fillWidth: true
          Layout.preferredHeight: 42
          identityText: store.error || "Clipboard History"
          currentRow: root.rows[Math.max(0, root.selectedIndex)] ?? null
          activationAvailable: root.actions.length > 0 && !root.confirmingClear
          primaryActionLabel: root.actions[0]?.label ?? ""
          shortPrimaryActionLabel: "Paste"
          actionsAvailable: root.actions.length > 0 && !root.confirmingClear
          actionShortcut: "Ctrl K"
          onActionRequested: root.toggleActions()
        }
      }

      MouseArea {
        anchors.fill: parent
        visible: root.actionsOpen || root.filterOpen
        onClicked: root.filterOpen ? root.toggleFilter() : root.closeActions()
      }
      LauncherActionMenu {
        id: actionMenu
        anchors.right: parent.right
        anchors.rightMargin: 13
        anchors.bottom: parent.bottom
        anchors.bottomMargin: footer.height + 6
        width: Math.min(implicitWidth, card.width - 26)
        height: Math.max(1, Math.min(implicitHeight, card.height - header.height - footer.height - 12))
        opened: root.actionsOpen
        actions: root.actions
        keyHandler: root.handleActionKey
        onActionTriggered: function(id) { root.perform(id) }
      }
      LauncherActionMenu {
        id: filterMenu
        anchors.right: parent.right
        anchors.rightMargin: 13
        anchors.top: parent.top
        anchors.topMargin: header.height + 5
        width: Math.min(240, card.width - 26)
        height: Math.max(1, Math.min(implicitHeight, card.height - header.height - footer.height - 12))
        opened: root.filterOpen
        placeholder: "Filter…"
        actions: root.filters.map((filter, index) => ({ id: filter.id, label: filter.title,
          section: "filter", glyph: index === root.filterIndex ? "✓" : "" }))
        keyHandler: root.handleFilterKey
        onActionTriggered: function(id) { root.selectFilter(root.filters.findIndex(filter => filter.id === id)) }
      }
    }
  }
}
