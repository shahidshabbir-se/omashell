import QtQuick
import Quickshell
import Quickshell.Io

// Persistent launcher state: usage/frecency entries plus user preferences.
//
// The document is plain versioned JSON:
//
//   {
//     "version": 1,
//     "usage": { "<candidate id>": { "anchor", "openedAt", "searchTerms" } },
//     "preferences": { "aliases": {}, "favorites": [], "disabled": [] }
//   }
//
// `state` is read-only; `update(nextState)` validates and replaces it. Writes
// are coalesced and atomic (FileView with atomicWrites).
//
// It lives in a launcher-owned subdirectory (`omashell/launcher`)
// that is created private (0700) and verified before the document is read or
// written. The shared `omashell` state directory may already be group/world
// readable and is never chmodded; the private subdirectory keeps learned terms
// inaccessible even if FileView creates a umask-permissive file. Without a
// real state directory the object still works in memory and never persists.
QtObject {
  id: root

  readonly property int formatVersion: 1
  readonly property int maxSearchTerms: 20
  readonly property int saveDelay: 300

  readonly property string stateHome: {
    var xdg = Quickshell.env("XDG_STATE_HOME")
    if (typeof xdg === "string" && xdg.charAt(0) === "/") return root.stripTrailingSlashes(xdg)
    var home = Quickshell.env("HOME")
    if (typeof home === "string" && home.charAt(0) === "/") return root.stripTrailingSlashes(home) + "/.local/state"
    return ""
  }
  // The launcher owns this subdirectory. Its parent, `omashell`, is shared
  // with other widgets and is deliberately left untouched.
  readonly property string stateDirectory: root.stateHome === "" ? "" : root.stateHome + "/omashell/launcher"
  readonly property string statePath: root.stateDirectory === "" ? "" : root.stateDirectory + "/launcher.json"

  // False when no XDG state location is available; the state is then
  // memory-only.
  readonly property bool available: root.statePath !== ""
  readonly property bool loaded: root._loaded

  // The on-disk document was unreadable/malformed, or was written by a newer
  // format. A malformed file is only replaced by an explicit update(); a
  // newer-format file is never overwritten.
  readonly property bool malformed: root._malformed
  readonly property bool unsupportedFormat: root._unsupportedFormat
  // The document exists but could not be read (permissions, not a regular
  // file, ...). It is never treated as missing and never overwritten.
  readonly property bool unreadable: root._unreadable
  readonly property bool readOnly: root._unsupportedFormat || root._unreadable || root._writeBlocked
  readonly property bool canPersist: root.available && root._loaded && !root.readOnly

  readonly property var state: root._state

  signal saved()
  signal saveFailed(string error)

  property var _state: root.defaultState()
  property bool _loaded: false
  property bool _malformed: false
  property bool _unsupportedFormat: false
  property bool _unreadable: false
  property bool _writeBlocked: false
  property bool _prepared: false
  property bool _dirty: false
  // An update arrived before the file finished loading. Its values are merged
  // with the on-disk document so a fast first launch cannot drop history.
  property bool _dirtyBeforeLoad: false
  property bool _writing: false
  property string _lastAttempt: ""
  property string _lastPersisted: ""

  function stripTrailingSlashes(path) {
    var out = String(path)
    while (out.length > 1 && out.charAt(out.length - 1) === "/") out = out.slice(0, out.length - 1)
    return out
  }

  function defaultState() {
    return {
      version: root.formatVersion,
      usage: {},
      preferences: {
        aliases: {},
        favorites: [],
        disabled: []
      }
    }
  }

  function isFiniteNumber(value) {
    return typeof value === "number" && isFinite(value)
  }

  function hasOwn(object, key) {
    return Object.prototype.hasOwnProperty.call(object, key)
  }

  // Learned ids and aliases become keys of plain JS objects. `__proto__`
  // mutates the prototype instead of adding an entry, and the other two names
  // shadow Object members that later lookups rely on.
  function isSafeKey(key) {
    return key !== "__proto__" && key !== "prototype" && key !== "constructor"
  }

  function normalizeIdList(value) {
    var out = []
    if (!Array.isArray(value)) return out
    for (var i = 0; i < value.length; i++) {
      var id = value[i]
      if (typeof id !== "string") continue
      id = id.trim()
      if (id === "" || out.indexOf(id) !== -1) continue
      out.push(id)
    }
    return out
  }

  function normalizeUsageEntry(raw) {
    if (!raw || typeof raw !== "object" || Array.isArray(raw)) return null
    if (raw.anchor !== undefined && raw.anchor !== null && !root.isFiniteNumber(raw.anchor)) return null
    var anchor = root.isFiniteNumber(raw.anchor) ? raw.anchor : NaN
    var openedAt = root.isFiniteNumber(raw.openedAt) ? raw.openedAt : NaN
    if (isNaN(anchor) && !isNaN(openedAt)) anchor = openedAt / 1000
    if (isNaN(anchor) || anchor < 0) return null
    if (isNaN(openedAt) || openedAt < 0) openedAt = anchor * 1000

    var terms = []
    if (Array.isArray(raw.searchTerms)) {
      for (var i = 0; i < raw.searchTerms.length; i++) {
        var item = raw.searchTerms[i]
        if (!item || typeof item !== "object" || typeof item.term !== "string") continue
        var term = item.term.trim()
        if (term === "" || !root.isFiniteNumber(item.at) || item.at < 0) continue
        for (var j = terms.length - 1; j >= 0; j--) {
          if (terms[j].term === term) terms.splice(j, 1)
        }
        terms.push({ term: term, at: item.at })
      }
      if (terms.length > root.maxSearchTerms) terms = terms.slice(terms.length - root.maxSearchTerms)
    }

    return { anchor: anchor, openedAt: openedAt, searchTerms: terms }
  }

  // Accepts any parsed/mutated document and returns a complete, valid copy.
  // Invalid entries are dropped rather than failing the whole document.
  function normalizeState(raw) {
    var out = root.defaultState()
    if (!raw || typeof raw !== "object" || Array.isArray(raw)) return out

    if (raw.usage && typeof raw.usage === "object" && !Array.isArray(raw.usage)) {
      for (var id in raw.usage) {
        if (!root.hasOwn(raw.usage, id) || id === "" || !root.isSafeKey(id)) continue
        var entry = root.normalizeUsageEntry(raw.usage[id])
        if (entry) out.usage[id] = entry
      }
    }

    var prefs = raw.preferences
    if (prefs && typeof prefs === "object" && !Array.isArray(prefs)) {
      var aliases = prefs.aliases
      if (aliases && typeof aliases === "object" && !Array.isArray(aliases)) {
        for (var key in aliases) {
          if (!root.hasOwn(aliases, key) || key === "" || !root.isSafeKey(key)) continue
          if (typeof aliases[key] !== "string") continue
          var alias = aliases[key].trim()
          if (alias !== "") out.preferences.aliases[key] = alias
        }
      }
      out.preferences.favorites = root.normalizeIdList(prefs.favorites)
      out.preferences.disabled = root.normalizeIdList(prefs.disabled)
    }

    return out
  }

  function mergeIdLists(base, overlay) {
    var out = root.normalizeIdList(base)
    overlay = root.normalizeIdList(overlay)
    for (var i = 0; i < overlay.length; i++) {
      if (out.indexOf(overlay[i]) === -1) out.push(overlay[i])
    }
    return out
  }

  function mergeStates(base, overlay) {
    base = root.normalizeState(base)
    overlay = root.normalizeState(overlay)
    var out = root.defaultState()

    for (var id in base.usage) {
      if (root.hasOwn(base.usage, id)) out.usage[id] = base.usage[id]
    }
    for (var overlayId in overlay.usage) {
      if (root.hasOwn(overlay.usage, overlayId)) out.usage[overlayId] = overlay.usage[overlayId]
    }
    for (var key in base.preferences.aliases) {
      if (root.hasOwn(base.preferences.aliases, key)) out.preferences.aliases[key] = base.preferences.aliases[key]
    }
    for (var overlayKey in overlay.preferences.aliases) {
      if (root.hasOwn(overlay.preferences.aliases, overlayKey))
        out.preferences.aliases[overlayKey] = overlay.preferences.aliases[overlayKey]
    }
    out.preferences.favorites = root.mergeIdLists(base.preferences.favorites, overlay.preferences.favorites)
    out.preferences.disabled = root.mergeIdLists(base.preferences.disabled, overlay.preferences.disabled)
    return out
  }

  // Stable key order keeps diffs and the redundant-write check predictable.
  function serialize(value) {
    var doc = root.normalizeState(value)
    var usage = {}
    var ids = Object.keys(doc.usage).sort()
    for (var i = 0; i < ids.length; i++) usage[ids[i]] = doc.usage[ids[i]]
    var aliases = {}
    var keys = Object.keys(doc.preferences.aliases).sort()
    for (var j = 0; j < keys.length; j++) aliases[keys[j]] = doc.preferences.aliases[keys[j]]
    return JSON.stringify({
      version: root.formatVersion,
      usage: usage,
      preferences: {
        aliases: aliases,
        favorites: doc.preferences.favorites,
        disabled: doc.preferences.disabled
      }
    }, null, 2) + "\n"
  }

  function parseDocument(text) {
    var result = { ok: false, future: false, state: root.defaultState(), reason: "" }
    var parsed = null
    try {
      parsed = JSON.parse(String(text === undefined || text === null ? "" : text))
    } catch (e) {
      result.reason = e.message
      return result
    }
    if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
      result.reason = "not a JSON object"
      return result
    }

    var version = root.formatVersion
    if (parsed.version !== undefined) {
      if (!root.isFiniteNumber(parsed.version)) {
        result.reason = "invalid version"
        return result
      }
      version = Math.floor(parsed.version)
    }
    if (version > root.formatVersion) {
      result.future = true
      result.reason = "version " + version + " is newer than " + root.formatVersion
      return result
    }
    if (version < 1) {
      result.reason = "invalid version " + parsed.version
      return result
    }

    result.ok = true
    result.state = root.normalizeState(parsed)
    return result
  }

  // The only way to change `state`. Returns true when the document changed.
  function update(nextState) {
    var next = root.normalizeState(nextState)
    if (root.serialize(next) === root.serialize(root._state)) return false

    root._state = next
    root._dirty = true
    if (!root._loaded) {
      root._dirtyBeforeLoad = true
      return true
    }
    if (root.canPersist) root.writeTimer.restart()
    return true
  }

  function usageFor(id) {
    var key = String(id)
    var usage = root._state && root._state.usage ? root._state.usage : null
    return usage && root.hasOwn(usage, key) ? usage[key] : null
  }

  function applyLoaded(text) {
    if (root._loaded) return
    var result = root.parseDocument(text)
    root._loaded = true
    root._malformed = !result.ok && !result.future
    root._unsupportedFormat = result.future

    if (result.future) {
      console.warn("omashell: " + root.statePath + " was written by a newer launcher; not saving")
    } else if (!result.ok) {
      console.warn("omashell: ignoring malformed launcher state " + root.statePath + ": " + result.reason)
    }

    var pending = root._dirtyBeforeLoad
    root._dirtyBeforeLoad = false
    root._state = pending ? root.mergeStates(result.state, root._state) : result.state
    // Treat the document just read as already persisted so a redundant
    // startup write is skipped when nothing changed.
    if (result.ok) root._lastPersisted = root.serialize(result.state)
    if (pending && root._dirty && root.canPersist) root.writeTimer.restart()
  }

  // Only a genuinely absent file is "missing". Permission errors, a
  // non-regular file, and unknown read failures must not be replaced: the
  // document may contain terms we cannot see.
  function applyLoadFailure(error) {
    if (root._loaded) return
    if (error === FileViewError.FileNotFound) {
      root.applyMissing()
      return
    }

    root._loaded = true
    root._unreadable = true
    var pending = root._dirtyBeforeLoad
    root._dirtyBeforeLoad = false
    if (pending) root._state = root.mergeStates(root.defaultState(), root._state)
    console.warn("omashell: could not read launcher state " + root.statePath
      + " (" + FileViewError.toString(error) + "); not overwriting it")
  }

  function applyMissing() {
    if (root._loaded) return
    root._loaded = true
    root._malformed = false
    var pending = root._dirtyBeforeLoad
    root._dirtyBeforeLoad = false
    if (pending) {
      root._state = root.mergeStates(root.defaultState(), root._state)
      if (root._dirty && root.canPersist) root.writeTimer.restart()
    }
  }

  // Write immediately instead of waiting for the debounce.
  function flush() {
    root.writeTimer.stop()
    return root.writeNow()
  }

  function writeNow() {
    if (!root.canPersist || !root._dirty) return false
    if (root._writing) return false

    var text = root.serialize(root._state)
    root._dirty = false
    if (text === root._lastPersisted) return false
    root._lastAttempt = text
    root._writing = true
    if (root._prepared) {
      root.stateFile.setText(text)
      return true
    }
    if (!root.prepareDirectory()) {
      root._writing = false
      root._lastAttempt = ""
      root._dirty = true
      root._writeBlocked = true
      return false
    }
    return true
  }

  property Timer writeTimer: Timer {
    interval: root.saveDelay
    repeat: false
    onTriggered: root.writeNow()
  }

  // Create and verify the private directory before the document is touched.
  // `mkdir -p -m 700` only applies that mode to directories it creates, so the
  // mode and owner are checked afterwards. A pre-existing directory that is
  // not already private is refused rather than chmodded.
  function prepareDirectory() {
    if (!root.available || root._prepared || root._writeBlocked) return false
    if (root.directoryProc.running) return true
    root.directoryProc.running = true
    return true
  }

  property Process directoryProc: Process {
    command: [
      "sh", "-c",
      "mkdir -p -m 700 -- \"$1\" && [ \"$(stat -c '%u:%a' -- \"$1\")\" = \"$(id -u):700\" ]",
      "omashell-launcher-state", root.stateDirectory
    ]
    onExited: function(exitCode) {
      if (exitCode !== 0) {
        root._writeBlocked = true
        root._loaded = true
        var pending = root._dirtyBeforeLoad
        root._dirtyBeforeLoad = false
        if (pending) root._state = root.mergeStates(root.defaultState(), root._state)
        console.warn("omashell: could not create a private launcher state directory "
          + root.stateDirectory + "; not reading or saving launcher state")
        if (root._writing) {
          root._writing = false
          root._lastAttempt = ""
          root.saveFailed("mkdir")
        }
        return
      }
      root._prepared = true
      if (!root._writing) return
      if (!root.canPersist || root._lastAttempt === "") {
        root._writing = false
        return
      }
      root.stateFile.setText(root._lastAttempt)
    }
  }

  property FileView stateFile: FileView {
    // Loading is deferred until the private directory is verified.
    path: root._prepared ? root.statePath : ""
    atomicWrites: true
    watchChanges: false
    printErrors: false

    onLoaded: root.applyLoaded(text())
    onLoadFailed: function(error) { root.applyLoadFailure(error) }
    onSaved: {
      root._writing = false
      root._lastPersisted = root._lastAttempt
      root._lastAttempt = ""
      root.saved()
      if (root._dirty && root.canPersist) root.writeTimer.restart()
    }
    onSaveFailed: function(error) {
      root._writing = false
      root._lastAttempt = ""
      root._dirty = true
      console.warn("omashell: could not write launcher state " + root.statePath + ": " + error)
      root.saveFailed(String(error))
    }
  }

  // Settle immediately without a state location, otherwise make the directory
  // private before FileView reads the document.
  Component.onCompleted: {
    if (!root.available) {
      root._loaded = true
      return
    }
    root.prepareDirectory()
  }
}
