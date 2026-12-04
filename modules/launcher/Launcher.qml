import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.modules.clipboard
import "../clipboard/vendor/ClipboardHistory.js" as History
import "LauncherActions.js" as LauncherActions
import "LauncherModel.js" as LauncherModel
import "vendor/Frecency.js" as Frecency
import "vendor/Ranker.js" as Ranker

// Launcher controller.
//
// The shell owns the launcher's capabilities and dispatch. This object owns
// only the launcher's open/closed state, the ranked rows, and usage learning:
//
//   Launcher {
//     capabilities: shell.launcherCapabilities
//     onOpening: shell.closePanels()
//     onCommandRequested: function(id) { shell.runLauncherCommand(id) }
//   }
//
// `capabilities` is either an array of exact command ids or a map whose keys
// are exact command ids. Only commands in that list are added to the catalog,
// so the launcher never advertises a command the shell cannot dispatch.
//
// Application catalog ids are namespaced as `app:<desktop-id>`; run() maps
// them back to the raw LauncherApps id before activating. run() requires the
// exact catalog id and rejects unknown, disabled, and unwired entries.
Scope {
  id: root

  // Exact command ids the host can dispatch. An object/map is also accepted;
  // only its own keys are used, so a host can keep dispatch targets in the
  // same authoritative table it passes here.
  property var capabilities: []

  readonly property bool opened: root._opened
  property bool _opened: false
  readonly property alias view: view

  property string query: ""
  property string filter: "all"
  property string lastError: ""

  // Inline alias editing. The action menu closes before this opens; the root
  // query is never changed by the editor.
  property bool aliasOpen: false
  property string aliasTargetId: ""
  property string aliasTargetTitle: ""
  property string aliasInitialValue: ""

  // Transient action feedback. Undo is only offered for a disable and is tied
  // to the exact id that was disabled, not to whatever row is selected later.
  property string feedbackMessage: ""
  property bool feedbackUndo: false
  property string feedbackShortcut: "Ctrl T"
  property string _undoDisabledId: ""
  property string _undoTitle: ""

  readonly property bool feedbackVisible: root.feedbackMessage !== ""

  signal opening()
  signal commandRequested(string id)

  // ─── Clipboard history view ───────────────────────────────────────────────
  //
  // Clipboard History is a view of this one window, as in omacast: the host
  // calls openClipboard(), rows come from the vendored omacast model, and the
  // detail pane beside the list is the clipboard module's own surface. The
  // watcher, storage and Wayland transport live in ClipboardService.
  property bool clipboardEnabled: false
  property string clipboardDuration: "P1W"
  property var clipboardDisabledApplications: []
  property string viewKind: "root"
  readonly property bool clipboardView: root.viewKind === "clipboard"
  readonly property var clipboardFilters: History.FILTERS
  property int clipboardFilterIndex: 0
  property double clipboardNow: Date.now()
  property var confirmation: null
  property bool pendingClose: false

  readonly property var clipboardActionGlyphs: ({
    paste: "\uf0ea", copy: "\uf0c5", "open-link": "\uf08e",
    pin: "\uf08d", unpin: "\uf08d",
    "delete-entry": "\uf2ed", "delete-all-entries": "\uf1f8"
  })

  readonly property var ranker: ({
    rank: function(candidates, text, options) {
      return Ranker.rank(candidates, text, options)
    }
  })

  readonly property var frecency: ({
    score: function(anchor, nowSec) {
      return Frecency.score(anchor, nowSec)
    },
    recordVisit: function(entry, nowMs, term) {
      return Frecency.recordVisit(entry, nowMs, term)
    }
  })

  LauncherState {
    id: stateStore
  }

  LauncherApps {
    id: appSource

    onActivationFailed: function(message) {
      root.lastError = String(message || "Application launch failed")
      console.warn("omashell launcher: " + root.lastError)
    }
  }

  LauncherView {
    id: view

    opened: root.opened
    rows: root.rows
    breadcrumb: root.breadcrumb
    actionSupport: true
    errorMessage: root.lastError
    detail: root.clipboardView ? root.clipboardDetail : null
    detailView: Component { ClipboardDetail {} }
    filters: root.clipboardView ? root.clipboardFilters : []
    filterIndex: root.clipboardFilterIndex
    backArrow: root.clipboardView
    placeholderText: root.clipboardView ? "Type to filter entries\u2026" : "Search apps and commands\u2026"
    emptyTitle: root.clipboardEmptyTitle
    emptyHint: root.clipboardEmptyHint
    footerIdentity: root.clipboardView
      ? (root.feedbackVisible ? root.feedbackMessage
        : clipboard.error !== "" ? clipboard.error : "Clipboard History")
      : "omashell"
    feedbackInFooter: root.clipboardView
    primaryActionLabel: root.clipboardView ? root.clipboardPrimaryLabel : ""
    shortPrimaryActionLabel: root.clipboardView ? "Paste" : ""
    confirmation: root.confirmation
    aliasOpen: root.aliasOpen
    aliasTitle: root.aliasTargetTitle
    aliasInitialValue: root.aliasInitialValue
    feedbackMessage: root.feedbackMessage
    feedbackUndoAvailable: root.feedbackUndo
    feedbackShortcut: root.feedbackShortcut

    onQueryEdited: function(value) {
      root.lastError = ""
      root.query = String(value === undefined || value === null ? "" : value)
    }
    onActivated: function(index, forceNew) {
      root.runIndex(index, forceNew)
    }
    onActionTriggered: function(index, actionId, rowId) {
      root.runAction(rowId !== undefined && rowId !== "" ? rowId : index, actionId)
    }
    onAliasSaved: function(value) { root.saveAlias(value) }
    onAliasCanceled: root.cancelAlias()
    onFeedbackUndoRequested: root.undoFeedback()
    onFeedbackDismissed: root.dismissFeedback()
    onDismissed: root.close()
    onBackRequested: root.back()
    onFilterSelected: function(id) {
      for (var i = 0; i < root.clipboardFilters.length; i++) {
        if (String(root.clipboardFilters[i].id) !== String(id)) continue
        root.clipboardFilterIndex = i
        return
      }
    }
    onConfirmationAccepted: {
      if (root.confirmation === null) return
      root.confirmation = null
      if (clipboard.clearUnpinned()) root.showFeedback("History cleared")
    }
    onConfirmationDismissed: root.confirmation = null
  }

  ClipboardService {
    id: clipboard

    enabled: root.clipboardEnabled
    duration: root.clipboardDuration
    disabledApplications: root.clipboardDisabledApplications
    // A copy closes the window once the selection is actually ours, so nothing
    // can read the old clipboard between the request and the write.
    onCopied: {
      if (!root.pendingClose) return
      root.pendingClose = false
      root.close()
    }
  }

  // Hosts and runtime tests read the store through here (ready state, entry
  // count, recording switch) instead of reaching behind this object.
  property alias clipboardService: clipboard

  property Timer clipboardClock: Timer {
    interval: 60000
    repeat: true
    running: root.opened && root.clipboardView
    onTriggered: root.clipboardNow = Date.now()
  }

  function hasOwn(object, key) {
    return Object.prototype.hasOwnProperty.call(object, key)
  }

  function normalizedCapabilities() {
    var out = []
    var source = root.capabilities
    if (!source) return out

    var values = []
    if (Array.isArray(source)) {
      values = source
    } else if (typeof source === "object") {
      var keys = Object.keys(source)
      for (var k = 0; k < keys.length; k++) values.push(keys[k])
    }

    for (var i = 0; i < values.length; i++) {
      var item = values[i]
      var id = ""
      if (typeof item === "string") id = item
      else if (item && typeof item.id === "string") id = item.id
      id = String(id || "").trim()
      if (id !== "" && out.indexOf(id) < 0) out.push(id)
    }
    return out
  }

  readonly property var capabilityIds: root.normalizedCapabilities()

  // The model owns the command definitions. The catalog is limited to the
  // host's exact capabilities so unsupported defaults are never advertised.
  readonly property var supportedCommands: {
    var allowed = {}
    var ids = root.capabilityIds
    for (var i = 0; i < ids.length; i++) allowed[ids[i]] = true

    var defaults = LauncherModel.defaultCommands()
    var out = []
    for (var j = 0; j < defaults.length; j++) {
      var command = defaults[j]
      if (command && root.hasOwn(allowed, String(command.id))) out.push(command)
    }
    return out
  }

  readonly property var supportedCommandIds: {
    var out = {}
    for (var i = 0; i < root.supportedCommands.length; i++)
      out[String(root.supportedCommands[i].id)] = true
    return out
  }

  // Apps are namespaced in the catalog. The raw desktop id stays available to
  // LauncherApps without leaking into command routing.
  readonly property var appCandidates: {
    var entries = appSource.entries || []
    var out = []
    for (var i = 0; i < entries.length; i++) {
      var entry = entries[i]
      var rawId = String((entry && entry.id) || "").trim()
      if (rawId === "") continue
      var description = String((entry && (entry.description || entry.subtitle)) || "").trim()
      out.push({
        id: "app:" + rawId,
        name: String((entry && (entry.name || entry.title)) || rawId),
        title: String((entry && (entry.title || entry.name)) || rawId),
        description: description,
        subtitle: description,
        icon: String((entry && entry.icon) || ""),
        keywords: (entry && entry.keywords) || [],
        categories: (entry && entry.categories) || [],
        genericName: String((entry && entry.genericName) || ""),
        startupClass: String((entry && entry.startupClass) || ""),
        desktopId: rawId,
        type: "application",
        kind: "app",
        breadcrumbs: ["Applications"]
      })
    }
    return out
  }

  readonly property var catalog: LauncherModel.buildCatalog({
    applications: root.appCandidates,
    commands: root.supportedCommands,
    routes: LauncherModel.defaultRoutes()
  })

  readonly property var state: stateStore.state

  readonly property var usage: {
    var value = root.state && root.state.usage
    return value && typeof value === "object" ? value : ({})
  }

  readonly property var preferences: {
    var value = root.state && root.state.preferences
    return value && typeof value === "object" ? value : ({ aliases: {}, favorites: [], disabled: [] })
  }

  readonly property var favorites: {
    var value = root.preferences.favorites
    return Array.isArray(value) ? value : []
  }

  readonly property var disabled: {
    var value = root.preferences.disabled
    return Array.isArray(value) ? value : []
  }

  // LauncherState stores aliases as id -> string; the model expects
  // settings[id] = { alias: string }.
  readonly property var settings: {
    var out = {}
    var aliases = root.state && root.state.preferences && root.state.preferences.aliases
    if (!aliases || typeof aliases !== "object") return out
    var keys = Object.keys(aliases)
    for (var i = 0; i < keys.length; i++) {
      var id = keys[i]
      var alias = aliases[id]
      if (typeof alias !== "string") continue
      alias = alias.trim()
      if (alias === "") continue
      var setting = {}
      setting.alias = alias
      if (id === "__proto__") {
        Object.defineProperty(out, id, {
          value: setting,
          enumerable: true,
          configurable: true,
          writable: true
        })
      } else {
        out[id] = setting
      }
    }
    return out
  }

  readonly property var searchResult: {
    try {
      return LauncherModel.search({
        query: root.query,
        catalog: root.catalog,
        usage: root.usage,
        settings: root.settings,
        favorites: root.favorites,
        disabled: root.disabled,
        filter: root.filter,
        nowMs: Date.now()
      }, { Ranker: root.ranker, Frecency: root.frecency })
    } catch (error) {
      console.warn("omashell launcher: search failed: " + error)
      return { query: root.query, filter: root.filter, rows: [], sections: [] }
    }
  }

  function displayType(value) {
    var type = String(value || "")
    if (type === "application") return "Application"
    if (type === "command") return "Command"
    if (type === "menu") return "Menu"
    if (type === "window") return "Window"
    return type === "" ? "" : type.charAt(0).toUpperCase() + type.slice(1)
  }

  // Commands show their real route ancestry inline. Applications do not: their
  // "Applications" breadcrumb would only repeat the result type, and a desktop
  // entry's GenericName is not a route.
  function inlineBreadcrumb(row, type) {
    if (!row || type === "application") return ""
    var crumbs = row.breadcrumbs
    if (!Array.isArray(crumbs)) return ""
    var parts = []
    for (var i = 0; i < crumbs.length; i++) {
      var text = String(crumbs[i] || "").trim()
      if (text !== "") parts.push(text)
    }
    // Drop the shell name only when it is followed by the useful route; the
    // row itself already lives inside the shell.
    if (parts.length > 1 && parts[0] === "Omashell") parts.shift()
    return parts.join(" \u203A ")
  }

  // Fallback marks, used only when no desktop icon resolves. Applications get
  // a neutral window glyph rather than a distribution logo, and each
  // documented command gets a distinct Material Design glyph from the bundled
  // Nerd Font; unknown commands keep the generic command mark. Glyphs reuse the
  // marks already shown by the matching panel or bar widget where one exists.
  readonly property var commandGlyphs: ({
    "omashell:clipboard": 0xF0147,
    "omashell:wallpaper": 0xF0E09,
    "omashell:display": 0xF0379,
    "omashell:notifications": 0xF009A,
    "omashell:network": 0xF0928,
    "omashell:bluetooth": 0xF00AF,
    "omashell:wifi-share": 0xF0432,
    "omashell:audio": 0xF057E,
    "omashell:music": 0xF0388,
    "omashell:dnd": 0xF009B,
    "omashell:calendar": 0xF00ED,
    "omashell:weather": 0xE33D,
    "omashell:world-clock": 0xF01E7,
    "omashell:screenshot": 0xF0E51,
    "omashell:open-latest-screenshot": 0xF02E9,
    "omashell:edit-latest-screenshot": 0xF11E3,
    "omashell:power": 0xF0079
  })
  readonly property string applicationGlyph: root.glyphFor(0xF08C6)
  readonly property string commandGlyph: root.glyphFor(0xF0633)

  function glyphFor(codePoint) {
    return String.fromCodePoint(codePoint)
  }

  function rowGlyph(row, type) {
    if (type === "application") return root.applicationGlyph
    var id = String((row && row.id) || "")
    return root.hasOwn(root.commandGlyphs, id)
      ? root.glyphFor(root.commandGlyphs[id])
      : root.commandGlyph
  }

  // The surface renders one list either way: the ranked root search, or the
  // clipboard history while that view is active.
  readonly property var rows: root.clipboardView ? root.clipboardRows : root.searchRows

  readonly property var searchRows: {
    var list = root.searchResult && root.searchResult.rows ? root.searchResult.rows : []
    var out = []
    for (var i = 0; i < list.length; i++) {
      var row = list[i] || {}
      var id = String(row.id || "")
      var type = String(row.type || "")
      // The model's `row.alias` is the alias that matched the current query,
      // including catalog aliases. Actions must show the user's saved alias
      // only, so presentation rows take it from persisted preferences.
      var favoriteContext = LauncherActions.favoriteContext(root.preferences, id)
      var presentation = {
        id: id,
        title: String(row.title || row.name || ""),
        subtitle: root.inlineBreadcrumb(row, type),
        section: String(row.sectionTitle || row.section || ""),
        icon: String(row.icon || ""),
        glyph: root.rowGlyph(row, type),
        type: root.displayType(type),
        favorite: favoriteContext.favorite,
        favoriteContext: favoriteContext,
        canMoveFavoriteUp: favoriteContext.canMoveFavoriteUp,
        canMoveFavoriteDown: favoriteContext.canMoveFavoriteDown,
        alias: LauncherActions.aliasOf(root.preferences, id),
        frecency: typeof row.frecency === "number" && isFinite(row.frecency) ? row.frecency : 1,
        desktopId: type === "application" && id.indexOf("app:") === 0 ? id.slice(4) : "",
        breadcrumbs: row.breadcrumbs || [],
        action: String(row.action || "")
      }
      presentation.actions = LauncherActions.actionsFor(presentation)
      out.push(presentation)
    }
    return out
  }

  // Clipboard rows come from the vendored omacast model, so grouping, dedupe,
  // pin order, retention and the action titles are upstream's. Each one is
  // mapped into the same presentation shape the root search uses, and carries
  // its model entry for the detail pane and dispatch.
  readonly property var clipboardRows: {
    if (!root.clipboardView) return []
    var entries = clipboard.entries || []
    var byId = {}
    for (var e = 0; e < entries.length; e++) byId[String(entries[e].id)] = entries[e]
    var filter = String((root.clipboardFilters[root.clipboardFilterIndex] || {}).id || "all")
    var groups = History.sections(entries, root.query, filter, root.clipboardNow)
    var out = []
    for (var g = 0; g < groups.length; g++) {
      var group = groups[g]
      for (var r = 0; r < group.rows.length; r++) {
        var candidate = group.rows[r].candidate
        var entry = byId[String(candidate.id).slice("clipboard:".length)]
        if (!entry) continue
        var actions = History.actionsFor(entry, root.focusedAppName)
        var offered = []
        for (var a = 0; a < actions.length; a++) {
          if (actions[a].id === "open-link" && root.clipboardOpenTarget(entry) === "") continue
          // The launcher's action menu renders `label`; the history model calls
          // it `title`.
          offered.push({
            id: actions[a].id,
            label: actions[a].title,
            shortcut: actions[a].shortcut,
            section: actions[a].section,
            glyph: String(root.clipboardActionGlyphs[actions[a].id] || "")
          })
        }
        out.push({
          id: String(candidate.id),
          title: String(candidate.title || ""),
          subtitle: "",
          section: String(group.title || ""),
          icon: "",
          glyph: String(candidate.glyph || ""),
          type: String(candidate.typeLabel || ""),
          pinned: candidate.pinned === true,
          actions: offered,
          entry: entry,
          clipboard: true
        })
      }
    }
    return out
  }

  readonly property var clipboardEntry: {
    if (!root.clipboardView) return null
    var row = root.rows[view.selected]
    return row && row.entry ? row.entry : null
  }

  readonly property var clipboardDetail: root.clipboardEntry
    ? History.detail(root.clipboardEntry) : null

  readonly property string clipboardPrimaryLabel: {
    if (!root.clipboardView) return ""
    var row = root.rows[view.selected]
    var actions = row && Array.isArray(row.actions) ? row.actions : []
    return actions.length > 0 ? String(actions[0].label || "") : ""
  }

  readonly property string clipboardFilterId: {
    var filter = root.clipboardFilters[root.clipboardFilterIndex]
    return String((filter && filter.id) || "all")
  }

  readonly property string clipboardEmptyTitle: {
    if (!root.clipboardView) return ""
    if (clipboard.error !== "") return clipboard.error
    if (!clipboard.ready) return "Loading\u2026"
    if (root.query !== "" || root.clipboardFilterId !== "all") return "No results"
    return "No Clipboard Entries"
  }

  readonly property string clipboardEmptyHint: {
    if (!root.clipboardView || clipboard.error !== "" || !clipboard.ready) return ""
    if (root.query !== "" || root.clipboardFilterId !== "all") return ""
    if (clipboard.entries.length > 0) return ""
    return root.clipboardEnabled
      ? "Copy something and it shows up here."
      : "Recording is off: clipboard.enabled is false in shell.json."
  }

  // omacast titles the paste action after the app that currently has focus,
  // which is still the window behind this layer surface.
  readonly property string focusedAppName: {
    const target = ToplevelManager.activeToplevel
    const appId = target ? String(target.appId || "") : ""
    if (appId === "") return ""
    const entry = DesktopEntries.heuristicLookup(appId)
    return entry && entry.name ? String(entry.name) : appId
  }

  function clipboardOpenTarget(entry) {
    if (!entry || entry.type !== "text") return ""
    var paths = History.filePaths(entry.text)
    if (paths.length > 0) return paths[0]
    var text = String(entry.text || "").trim()
    return /^(https?:\/\/|mailto:)\S+$/i.test(text) ? text : ""
  }

  // Search rows carry their real command breadcrumb inline. The view only uses
  // this top-level trail for an explicit host route, never for a fake search
  // path.
  readonly property string breadcrumb: ""

  function candidateById(id) {
    var key = String(id === undefined || id === null ? "" : id)
    if (key === "") return null
    for (var i = 0; i < root.catalog.length; i++) {
      if (String(root.catalog[i].id) === key) return root.catalog[i]
    }
    return null
  }

  function isDisabledId(id) {
    var key = String(id || "")
    for (var i = 0; i < root.disabled.length; i++) {
      if (String(root.disabled[i]) === key) return true
    }
    return false
  }

  function isSupportedCommand(id) {
    return root.hasOwn(root.supportedCommandIds, String(id || ""))
  }

  function setQuery(value) {
    root.query = String(value === undefined || value === null ? "" : value)
  }

  function resetInput() {
    if (view) view.resetInput()
  }

  function open() {
    root.viewKind = "root"
    root.show()
  }

  // The clipboard keybind opens this same window with the history in place of
  // the root search, the way omacast hosts Clipboard History in its launcher.
  function openClipboard() {
    root.viewKind = "clipboard"
    root.clipboardFilterIndex = 0
    root.clipboardNow = Date.now()
    root.confirmation = null
    // omacast prunes whenever the view becomes visible.
    if (root.clipboardService.ready) root.clipboardService.prune()
    root.show()
  }

  function show() {
    if (root._opened) return
    root.lastError = ""
    // Notify the host before becoming visible. The shell uses this to close
    // any panel that is already open; because opened is still false, its
    // launcher.close() call is a no-op.
    root.opening()
    root.query = ""
    root.aliasOpen = false
    root.dismissFeedback()
    root.resetInput()
    root._opened = true
    if (!appSource.ready) appSource.refresh()
  }

  function close() {
    if (!root._opened) return
    root._opened = false
    root.query = ""
    root.lastError = ""
    root.aliasOpen = false
    root.confirmation = null
    root.pendingClose = false
    root.resetInput()
  }

  function toggle() {
    // The launcher's own key toggles visibility, whatever view is showing.
    if (root._opened) root.close()
    else root.open()
  }

  function toggleClipboard() {
    if (root._opened && root.clipboardView) root.close()
    else root.openClipboard()
  }

  function back() {
    if (root.aliasOpen) {
      root.cancelAlias()
      return
    }
    if (root.confirmation !== null) {
      root.confirmation = null
      return
    }
    if (root.query !== "") {
      root.query = ""
      root.resetInput()
      return
    }
    // Escape pops the clipboard view back to the search first, as omacast does;
    // one more Escape closes the window.
    if (root.clipboardView) {
      root.viewKind = "root"
      root.resetInput()
      return
    }
    root.close()
  }

  function learn(id, term) {
    if (!id) return
    var next = LauncherModel.recordUsage(
      root.usage, id, Date.now(), term || "", { Frecency: root.frecency })
    var current = root.state || {}
    var preferences = current.preferences || {}
    stateStore.update({
      version: current.version || 1,
      usage: next,
      preferences: {
        aliases: preferences.aliases || {},
        favorites: preferences.favorites || [],
        disabled: preferences.disabled || []
      }
    })
  }

  function runIndex(index, forceNew) {
    if (index < 0 || index >= root.rows.length) return false
    if (root.clipboardView)
      return root.runClipboardAction(root.rows[index], forceNew === true ? "copy" : "paste")
    return root.run(root.rows[index].id, forceNew === true)
  }

  function updateState(usage, preferences) {
    var current = root.state || {}
    return stateStore.update({
      version: current.version || 1,
      usage: usage && typeof usage === "object" ? usage : root.usage,
      preferences: preferences && typeof preferences === "object" ? preferences : root.preferences
    })
  }

  function updatePreferences(preferences) {
    return root.updateState(root.usage, preferences)
  }

  function rowById(id) {
    var key = String(id === undefined || id === null ? "" : id)
    if (key === "") return null
    for (var i = 0; i < root.rows.length; i++) {
      if (String(root.rows[i].id) === key) return root.rows[i]
    }
    return null
  }

  function actionForRow(row, actionId) {
    if (!row || !Array.isArray(row.actions)) return null
    var key = String(actionId === undefined || actionId === null ? "" : actionId)
    for (var i = 0; i < row.actions.length; i++) {
      if (String(row.actions[i].id) === key) return row.actions[i]
    }
    return null
  }

  function selectRowLater(id) {
    if (!view) return
    Qt.callLater(function() { view.selectRow(id) })
  }

  function showFeedback(message, undoDisabledId, undoTitle) {
    root.feedbackTimer.stop()
    root.feedbackMessage = String(message || "")
    root.feedbackUndo = undoDisabledId !== undefined && undoDisabledId !== null
      && String(undoDisabledId) !== ""
    root._undoDisabledId = root.feedbackUndo ? String(undoDisabledId) : ""
    root._undoTitle = root.feedbackUndo ? String(undoTitle || "") : ""
    root.feedbackTimer.interval = root.feedbackUndo ? 12000 : 3500
    if (root.feedbackMessage !== "") root.feedbackTimer.restart()
  }

  function dismissFeedback() {
    root.feedbackTimer.stop()
    root.feedbackMessage = ""
    root.feedbackUndo = false
    root._undoDisabledId = ""
    root._undoTitle = ""
  }

  function undoFeedback() {
    if (!root.feedbackUndo || root._undoDisabledId === "") return false
    var id = root._undoDisabledId
    var title = root._undoTitle
    var preferences = LauncherActions.restore(root.preferences, id)
    if (!root.updatePreferences(preferences)) return false
    root.showFeedback((title === "" ? "Row" : title) + " enabled")
    root.selectRowLater(id)
    return true
  }

  property Timer feedbackTimer: Timer {
    interval: 12000
    repeat: false
    onTriggered: root.dismissFeedback()
  }

  function toggleFavorite(id) {
    var key = String(id === undefined || id === null ? "" : id)
    if (key === "" || !root.candidateById(key)) return false
    var next = LauncherActions.favoriteContext(root.preferences, key).favorite
      ? LauncherActions.removeFavorite(root.preferences, key)
      : LauncherActions.addFavorite(root.preferences, key)
    if (!root.updatePreferences(next)) return false
    root.selectRowLater(key)
    return true
  }

  function requestAlias(row) {
    if (!row || row.alias === undefined || root.candidateById(String(row.id)) === null) return false
    root.aliasTargetId = String(row.id)
    root.aliasTargetTitle = String(row.title || "")
    root.aliasInitialValue = String(row.alias || "")
    root.feedbackTimer.stop()
    root.feedbackMessage = ""
    root.aliasOpen = true
    if (view) view.closeActions(false)
    return true
  }

  function closeAliasEditor(restoreFocus) {
    if (!root.aliasOpen) return
    root.aliasOpen = false
    root.aliasTargetId = ""
    root.aliasTargetTitle = ""
    root.aliasInitialValue = ""
    if (restoreFocus !== false && view && root.opened) Qt.callLater(view.focusInput)
  }

  // The target disappeared while editing. Close the editor and say why; the
  // pending value is dropped because there is no row left to store it on.
  function abandonAlias() {
    if (!root.aliasOpen) return false
    var title = String(root.aliasTargetTitle || "")
    root.closeAliasEditor()
    root.showFeedback(title === "" ? "Alias target is no longer available"
      : title + " is no longer available")
    return false
  }

  // The catalog changed (for example an application or command disappeared).
  // If that removed the item being edited, drop out instead of stranding the
  // editor. Keying this off the catalog rather than a derived target property
  // keeps clearing aliasTargetId from re-entering that derivation, and the
  // lookup is direct so the handler never reads a stale cached value.
  onCatalogChanged: {
    if (root.aliasOpen && root.candidateById(root.aliasTargetId) === null)
      root.abandonAlias()
  }

  // Returns true only when the saved preferences changed. A submit that leaves
  // the alias as it was (the same text, or an empty value on a row without an
  // alias) still closes the editor and restores focus, but writes no state and
  // shows no "saved" message. The target is compared through the same pure
  // getter the rows use, after applying the editor's own cleaning.
  function saveAlias(value) {
    var id = String(root.aliasTargetId || "")
    if (!root.aliasOpen) return false
    if (id === "" || root.candidateById(id) === null) return root.abandonAlias()

    var alias = String(value === undefined || value === null ? "" : value).replace(/[\r\n\u2028\u2029]+/g, " ").trim()
    if (alias === LauncherActions.aliasOf(root.preferences, id)) {
      root.closeAliasEditor()
      return false
    }

    var next = LauncherActions.setAlias(root.preferences, id, alias)
    if (!root.updatePreferences(next)) {
      // A real difference that produced no document change means this id
      // cannot store an alias. Do not strand the editor on an impossible save.
      root.closeAliasEditor()
      root.showFeedback("Could not save alias")
      return false
    }
    root.closeAliasEditor()
    root.showFeedback(alias === "" ? "Alias removed" : "Alias saved")
    root.selectRowLater(id)
    return true
  }

  function cancelAlias() {
    if (!root.aliasOpen) return false
    root.closeAliasEditor()
    return true
  }

  // Desktop ids are copied exactly as the desktop file names them. The
  // .desktop suffix is appended once, so a file named foo.desktop.desktop
  // (LauncherApps id foo.desktop) copies as foo.desktop.desktop.
  function copyText(text) {
    var value = String(text === undefined || text === null ? "" : text)
    if (value === "") return false
    if (root.opened) {
      try {
        Quickshell.clipboardText = value
        return true
      } catch (error) {}
    }
    copyProcess.pendingText = value
    copyProcess.running = true
    return true
  }

  // The fallback helper receives the text on stdin only; the command line
  // carries no clipboard value. `read` ends the helper's stdin so wl-copy can
  // finish and take ownership of the selection.
  property Process copyProcess: Process {
    property string pendingText: ""
    stdinEnabled: true
    command: ["sh", "-c", "IFS= read -r line; printf '%s' \"$line\" | wl-copy"]
    onStarted: {
      if (copyProcess.pendingText === "") return
      copyProcess.write(copyProcess.pendingText + "\n")
      copyProcess.pendingText = ""
    }
    onExited: function(code) {
      if (code === 0) return
      copyProcess.pendingText = ""
      root.showFeedback("Could not copy to clipboard")
    }
    onRunningChanged: {
      if (copyProcess.running) return
      copyProcess.pendingText = ""
    }
  }

  // The view only offers actions from the same row.actions array, and this
  // check rejects stale or unoffered ids even if the row changed while a menu
  // was open. `reference` is a row id (preferred) or an integer index for old
  // callers.
  function runAction(reference, actionId) {
    var row = typeof reference === "number" ? root.rows[reference] || null : root.rowById(reference)
    if (!row) return false
    var action = root.actionForRow(row, actionId)
    if (!action) return false
    var id = String(action.id)

    if (row.clipboard === true) return root.runClipboardAction(row, id)

    if (id === "open") return root.run(row.id, false)
    if (id === "open-new") return root.run(row.id, true)
    if (id === "copy-id") {
      if (row.desktopId === "") return false
      if (!root.copyText(row.desktopId + ".desktop")) return false
      root.showFeedback("Copied Desktop ID")
      return true
    }
    if (id === "favorite-add" || id === "favorite-remove") {
      var adding = id === "favorite-add"
      var nextFavorites = adding
        ? LauncherActions.addFavorite(root.preferences, row.id)
        : LauncherActions.removeFavorite(root.preferences, row.id)
      if (!root.updatePreferences(nextFavorites)) return false
      root.showFeedback(adding ? "Added to Favorites" : "Removed from Favorites")
      root.selectRowLater(row.id)
      return true
    }
    if (id === "favorite-up" || id === "favorite-down") {
      var nextOrder = LauncherActions.moveFavorite(root.preferences, row.id,
        id === "favorite-up" ? "up" : "down")
      if (!root.updatePreferences(nextOrder)) return false
      root.showFeedback(id === "favorite-up" ? "Moved Up" : "Moved Down")
      root.selectRowLater(row.id)
      return true
    }
    if (id === "set-alias") return root.requestAlias(row)
    if (id === "remove-alias") {
      var nextAliases = LauncherActions.removeAlias(root.preferences, row.id)
      if (!root.updatePreferences(nextAliases)) return false
      root.showFeedback("Alias removed")
      root.selectRowLater(row.id)
      return true
    }
    if (id === "reset-ranking") {
      var nextUsage = LauncherModel.resetUsage(root.usage, row.id)
      if (!root.updateState(nextUsage, root.preferences)) return false
      root.showFeedback("Ranking reset")
      root.selectRowLater(row.id)
      return true
    }
    if (id === "disable") {
      var nextDisabled = LauncherActions.disable(root.preferences, row.id)
      if (!root.updatePreferences(nextDisabled)) return false
      root.showFeedback(row.title + " disabled", row.id, row.title)
      return true
    }
    return false
  }

  function run(id, forceNew) {
    var key = String(id === undefined || id === null ? "" : id)
    var candidate = root.candidateById(key)
    if (!candidate || candidate.disabled === true || root.isDisabledId(key)) return false

    // Capture the search text before close() clears the input.
    var term = root.query
    root.lastError = ""

    if (candidate.type === "application") {
      var rawId = key.slice(4)
      if (!rawId) return false

      // Dismiss before activating. The target may be an overlay or panel that
      // takes keyboard focus immediately; closing afterwards lets it map while
      // this fullscreen, keyboard-exclusive surface is still painted, and a
      // compositor that throttles the close animation can leave the dismissed
      // launcher on screen behind the new surface.
      if (root._opened) root.close()

      var launched = false
      try {
        launched = appSource.activate(rawId, forceNew === true)
      } catch (error) {
        root.lastError = "Could not launch " + rawId + ": " + error
      }
      if (!launched) {
        // A dispatch was already attempted, so never leave the overlay up to
        // report the failure. The reason stays available to the host and the
        // inline feedback banner instead.
        if (root.lastError === "") root.lastError = "Could not launch " + rawId
        console.warn("omashell launcher: " + root.lastError)
        root.showFeedback(root.lastError)
        return false
      }
      root.learn(key, term)
      return true
    }

    if (!root.isSupportedCommand(key)) return false
    // Commands open a panel or window, so close first to avoid the layer-shell
    // keyboard focus racing that target.
    if (root._opened) root.close()
    root.commandRequested(key)
    root.learn(key, term)
    return true
  }

  // ─── Clipboard dispatch ───────────────────────────────────────────────────

  // Every clipboard row offers its own actions, so dispatch is keyed off the
  // row the menu or shortcut fired for. Copy writes the entry to the selection;
  // paste additionally returns focus and sends the target's paste key.
  function runClipboardAction(row, actionId) {
    var entry = row && row.entry ? row.entry : null
    if (!entry) return false
    var id = String(actionId || "")

    if (id === "paste" || id === "copy") {
      if (id === "paste") {
        // The paste script waits 0.15 s for this window to unmap before it
        // sends the key, so write and dismiss together.
        if (!clipboard.write(entry, true)) return false
        root.close()
        return true
      }
      root.pendingClose = true
      if (!clipboard.write(entry, false)) {
        root.pendingClose = false
        return false
      }
      return true
    }
    if (id === "open-link") {
      var target = root.clipboardOpenTarget(entry)
      if (target === "") return false
      root.close()
      Quickshell.execDetached(["xdg-open", target])
      return true
    }
    if (id === "pin" || id === "unpin") {
      if (!clipboard.setPinned(entry.id, id === "pin")) return false
      root.showFeedback(id === "pin" ? "Pinned" : "Unpinned")
      // Pinning moves the entry into the Pinned section; follow it instead of
      // leaving the selection on whatever slid into its index.
      Qt.callLater(function() { if (view) view.selectRow(row.id) })
      return true
    }
    if (id === "delete-entry") {
      if (!clipboard.remove(entry.id)) return false
      root.showFeedback("Entry deleted")
      return true
    }
    if (id === "delete-all-entries") {
      root.confirmation = {
        title: "Delete All Entries",
        message: "This removes every unpinned entry from Clipboard History. Pinned entries are kept.",
        confirmLabel: "Delete All",
        destructive: true
      }
      return true
    }
    return false
  }
}
