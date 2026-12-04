import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "vendor/ClipboardHistory.js" as History

// The shell owns transport and persistence; the pinned omacast model owns
// classification, deduplication, pin order, retention and picker rows.
Scope {
  id: root

  property bool enabled: false
  property string duration: "P1W"
  property var disabledApplications: []
  readonly property var blockedApplications: ["org.keepassxc.KeePassXC", "keepassxc", "Bitwarden",
    "com.bitwarden.desktop", "1Password", "com.1password.1password", "org.gnome.seahorse.Application",
    "org.gnome.seahorse", "seahorse"]
    .concat(Array.isArray(root.disabledApplications) ? root.disabledApplications : [])
  readonly property var helper: ["python3", decodeURIComponent(String(Qt.resolvedUrl("clipboard_io.py")).replace(/^file:\/\//, ""))]
  readonly property string directory: {
    const stateHome = Quickshell.env("XDG_STATE_HOME") || ""
    const home = Quickshell.env("HOME") || ""
    const base = stateHome.startsWith("/") ? stateHome : home.startsWith("/") ? home + "/.local/state" : ""
    return base ? base.replace(/\/+$/, "") + "/omashell/clipboard-history" : ""
  }

  readonly property bool ready: root.loaded && !root.readOnly
  readonly property bool listening: root.enabled && root.ready
  readonly property bool busy: writer.running
  property var entries: []
  property string error: ""
  property bool prepared: false
  property bool prepareFailed: false
  property bool loaded: false
  property bool readOnly: false
  property bool retrying: false
  property bool firstObservation: true
  property string selfHash: ""
  property double selfAt: 0
  property bool dirty: false
  property bool saving: false
  property var pendingRemovals: []
  property var savingRemovals: []

  signal copied(bool paste)

  function sourceApp() {
    const toplevel = ToplevelManager.activeToplevel
    const appId = toplevel ? String(toplevel.appId || "") : ""
    if (!appId) return null
    const entry = DesktopEntries.heuristicLookup(appId)
    return { appId: appId, name: entry && entry.name ? String(entry.name) : appId }
  }

  function blobName(path) {
    const prefix = root.directory + "/"
    const raw = String(path || "")
    if (!raw.startsWith(prefix)) return ""
    const name = raw.slice(prefix.length)
    return /^[0-9a-f]{64}\.(png|jpg|webp|gif|bmp|txt)$/.test(name) ? name : ""
  }

  function validObservation(entry) {
    if (!entry || typeof entry.hash !== "string" || !/^[0-9a-f]{64}$/.test(entry.hash)) return false
    const name = entry.path ? root.blobName(entry.path) : ""
    if (entry.path && !name.startsWith(entry.hash + ".")) return false
    if (entry.type === "image") return !!name && /^image\/(png|jpeg|webp|gif|bmp)$/.test(entry.mime)
    return entry.type === "text" && typeof entry.text === "string"
      && (entry.mime === "text/plain;charset=utf-8" || entry.mime === "text/uri-list")
  }

  function load(text) {
    if (root.loaded || root.readOnly) return
    try {
      const document = JSON.parse(text)
      if (document.version !== 1 || !Array.isArray(document.entries)) throw new Error("unsupported clipboard history")
      const seen = new Set()
      root.entries = document.entries.filter(function(entry) {
        if (!root.validObservation(entry) || typeof entry.id !== "string" || seen.has(entry.id)
            || !Number.isFinite(entry.createdAt) || !Number.isFinite(entry.updatedAt)) return false
        seen.add(entry.id)
        return true
      })
      root.loaded = true
      root.prune()
    } catch (_) {
      root.readOnly = true
      root.error = "Clipboard history is unreadable; the saved file was left untouched."
    }
  }

  function setEntries(next, removals) {
    if (!root.ready || next === root.entries) return
    const pruned = History.prune(next, Date.now(), root.duration)
    // Keep the unpinned history bounded by both age and storage. Explicitly
    // pinned clips are exempt, as in omacast.
    var bytes = 0
    const kept = pruned.entries.filter(function(entry) {
      if (typeof entry.pinned === "number") return true
      const size = Math.max(0, Number(entry.bytes) || 0)
      if (bytes + size > 32 * 1024 * 1024) return false
      bytes += size
      return true
    })
    root.pendingRemovals = root.pendingRemovals.concat(
      History.orphanedPaths(root.entries.concat(removals || []), kept))
    root.entries = kept
    root.dirty = true
    saveTimer.restart()
  }

  function prune() {
    if (!root.ready) return
    const result = History.prune(root.entries, Date.now(), root.duration)
    if (result.removed.length) root.setEntries(result.entries, result.removed)
  }

  function dropFiles(paths) {
    const used = new Set(root.entries.map(entry => entry.path))
    const names = [...new Set(paths.filter(path => !used.has(path)).map(path => root.blobName(path)).filter(Boolean))]
    if (names.length) Quickshell.execDetached(root.helper.concat("remove", root.directory, names))
  }

  function record(line) {
    if (!root.listening) return
    var observation
    try { observation = JSON.parse(line) } catch (_) { return }
    if (!root.validObservation(observation)) return
    const initial = root.firstObservation
    root.firstObservation = false
    if (initial && root.entries.some(entry => entry.hash === observation.hash)) return
    observation.source = root.sourceApp()
    if (History.isDisabledSource(observation.source, root.blockedApplications)) {
      if (observation.path) root.dropFiles([observation.path])
      return
    }
    const now = Date.now()
    const self = observation.hash === root.selfHash && now - root.selfAt < 5000
    const id = now.toString(36) + "-" + Math.random().toString(36).slice(2)
    const result = History.add(root.entries, observation, now, id, self)
    if (result.entry) root.setEntries(result.entries, [observation])
  }

  function pin(id, enabled) { root.setEntries(History.setPinned(root.entries, id, enabled)) }
  function remove(id) { root.setEntries(root.entries.filter(entry => entry.id !== id)) }
  function clearUnpinned() { root.setEntries(root.entries.filter(entry => typeof entry.pinned === "number")) }

  function copy(entry, paste) {
    if (!root.ready || writer.running || !root.validObservation(entry)) return
    root.error = ""
    root.selfHash = entry.hash
    root.selfAt = Date.now()
    writer.paste = paste
    writer.text = entry.path ? "" : entry.text
    writer.stdinEnabled = !entry.path
    writer.command = root.helper.concat("copy", root.directory, entry.mime,
      entry.path ? [root.blobName(entry.path)] : [])
    writer.running = true
  }

  function flush() {
    if (!root.ready || !root.dirty || root.saving) return
    root.saving = true
    root.dirty = false
    root.savingRemovals = root.pendingRemovals
    root.pendingRemovals = []
    file.setText(JSON.stringify({ version: 1, entries: root.entries }) + "\n")
  }

  onDurationChanged: root.prune()
  onListeningChanged: if (!root.listening) {
    restartTimer.stop()
    root.retrying = false
  }
  Component.onDestruction: root.flush()

  // Prepare and load regardless of recording: omacast keeps showing the
  // history when recording is turned off. Only the watcher follows enabled.
  Process {
    running: root.directory !== "" && !root.prepared && !root.prepareFailed
    command: root.helper.concat("prepare", root.directory)
    onExited: function(code) {
      if (code === 0) root.prepared = true
      else {
        root.prepareFailed = true
        root.error = "Could not open a private clipboard history directory."
      }
    }
  }

  FileView {
    id: file
    path: root.prepared ? root.directory + "/history.json" : ""
    printErrors: false
    atomicWrites: true
    onLoaded: root.load(text())
    onLoadFailed: function(error) {
      if (error === FileViewError.FileNotFound) root.loaded = true
      else {
        root.readOnly = true
        root.error = "Could not read clipboard history; the saved file was left untouched."
      }
    }
    onSaved: {
      root.saving = false
      root.dropFiles(root.savingRemovals)
      root.savingRemovals = []
      if (root.dirty) saveTimer.restart()
    }
    onSaveFailed: {
      root.saving = false
      root.dirty = true
      root.pendingRemovals = root.pendingRemovals.concat(root.savingRemovals)
      root.savingRemovals = []
      root.error = "Could not save clipboard history."
    }
  }

  Timer { id: saveTimer; interval: 180; onTriggered: root.flush() }
  Timer { interval: 3600000; repeat: true; running: root.listening; onTriggered: root.prune() }

  Process {
    running: root.listening && !root.retrying
    command: root.helper.concat("watch", root.directory)
    onStarted: root.firstObservation = true
    stdout: SplitParser { onRead: function(line) { root.record(line) } }
    stderr: SplitParser {}
    onExited: {
      if (!root.listening) return
      root.retrying = true
      restartTimer.restart()
    }
  }
  Timer { id: restartTimer; interval: 5000; onTriggered: root.retrying = false }

  Process {
    id: writer
    property string text: ""
    property bool paste: false
    onStarted: {
      if (stdinEnabled) {
        write(text)
        text = ""
        stdinEnabled = false
      }
    }
    onExited: function(code) {
      text = ""
      if (code === 0) root.copied(paste)
      else root.error = "Could not copy the clipboard entry."
    }
  }
}
