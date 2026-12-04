// Pure helpers for LauncherApps.qml. This file has no Quickshell imports so the
// lookup, visibility, focus, and terminal argument rules can run under Node.

function hasOwn(object, key) {
  return Object.prototype.hasOwnProperty.call(object, key)
}

// DesktopEntries ids are exact: the desktop file's basename without its
// final .desktop suffix, with subdirectory prefixes joined by '-'. A file
// named org.telegram.desktop.desktop therefore has the id
// "org.telegram.desktop". Never strip another suffix here.
function desktopId(value) {
  return String(value === undefined || value === null ? "" : value)
}

function setOwn(object, key, value) {
  Object.defineProperty(object, key, {
    value: value,
    enumerable: true,
    writable: true,
    configurable: true
  })
}

// Metadata lists (keywords, categories, session names) tolerate whitespace and
// empty values. Keep this separate from argvList, where empty arguments are
// meaningful and must be preserved exactly.
function stringList(value) {
  var out = []
  if (value === undefined || value === null) return out
  if (typeof value === "string") {
    var text = value.trim()
    if (text) out.push(text)
    return out
  }
  if (Array.isArray(value)) {
    for (var i = 0; i < value.length; i++) {
      var item = String(value[i] === undefined || value[i] === null ? "" : value[i]).trim()
      if (item) out.push(item)
    }
    return out
  }
  var length = Number(value.length)
  if (isFinite(length) && length >= 0) {
    for (var j = 0; j < length; j++) {
      var entry = String(value[j] === undefined || value[j] === null ? "" : value[j]).trim()
      if (entry) out.push(entry)
    }
    return out
  }
  var single = String(value).trim()
  if (single) out.push(single)
  return out
}

function hiddenSet(hidden) {
  var out = {}
  if (!hidden || typeof hidden !== "object") return out
  for (var id in hidden) {
    if (hasOwn(hidden, id) && hidden[id]) setOwn(out, desktopId(id), String(hidden[id]))
  }
  return out
}

function descriptor(entry) {
  var id = desktopId(entry && entry.id)
  if (!id) return null
  var name = String((entry && (entry.name || entry.title)) || id).trim() || id
  var genericName = String((entry && (entry.genericName || entry.description)) || "").trim()
  var comment = String((entry && entry.comment) || "").trim()
  var subtitle = genericName || comment
  return {
    id: id,
    name: name,
    title: name,
    description: subtitle,
    subtitle: subtitle,
    genericName: genericName,
    comment: comment,
    icon: String((entry && entry.icon) || "").trim(),
    keywords: stringList(entry && entry.keywords),
    categories: stringList(entry && entry.categories),
    startupClass: String((entry && entry.startupClass) || "").trim(),
    runInTerminal: !!(entry && entry.runInTerminal),
    exec: String((entry && entry.execString) || "").trim()
  }
}

// Turn Quickshell DesktopEntry objects into plain candidates. Hidden and
// NoDisplay are checked here as well as in the helper because a launcher must
// not depend on one layer alone for visibility.
function entriesFrom(values, hidden) {
  var out = []
  var hiddenIds = hiddenSet(hidden)
  var list = values && typeof values.length === "number" ? values : []
  for (var i = 0; i < list.length; i++) {
    var entry = list[i]
    if (!entry || entry.hidden === true || entry.noDisplay === true) continue
    var candidate = descriptor(entry)
    if (!candidate || hasOwn(hiddenIds, candidate.id)) continue
    out.push(candidate)
  }
  out.sort(function(a, b) {
    var left = a.name.toLowerCase()
    var right = b.name.toLowerCase()
    if (left < right) return -1
    if (left > right) return 1
    if (a.id < b.id) return -1
    if (a.id > b.id) return 1
    return 0
  })
  return out
}

function findEntry(entries, id) {
  var target = desktopId(id)
  if (!target || !entries) return null
  for (var i = 0; i < entries.length; i++) {
    if (entries[i] && desktopId(entries[i].id) === target) return entries[i]
  }
  return null
}

function entryAliases(entry) {
  var out = []
  var id = desktopId(entry && entry.id).toLowerCase()
  if (id) out.push(id)
  var startupClass = String((entry && entry.startupClass) || "").trim().toLowerCase()
  if (startupClass && out.indexOf(startupClass) < 0) out.push(startupClass)
  return out
}

function windowAliases(window) {
  var out = []
  var values = [
    window && window.appId,
    window && window.className,
    window && window.initialClass
  ]
  for (var i = 0; i < values.length; i++) {
    var value = String(values[i] || "").trim().toLowerCase()
    if (value && out.indexOf(value) < 0) out.push(value)
  }
  return out
}

function windowMatches(window, entry) {
  if (!window) return false
  var expected = entryAliases(entry)
  if (!expected.length) return false
  var actual = windowAliases(window)
  for (var i = 0; i < expected.length; i++) {
    if (actual.indexOf(expected[i]) >= 0) return true
  }
  return false
}

function focusRank(window) {
  var value = Number(window && window.focusHistoryID)
  return isFinite(value) && value >= 0 ? value : Number.MAX_SAFE_INTEGER
}

// Find the most recently focused window owned by the entry. Matching is exact
// and case-insensitive against the desktop id, StartupWMClass, and the live
// Wayland app id. Hyprland's class/initialClass come from lastIpcObject.
function focusableWindow(windows, entry) {
  var matches = []
  var list = windows && typeof windows.length === "number" ? windows : []
  for (var i = 0; i < list.length; i++) {
    var window = list[i]
    var address = String((window && window.address) || "").trim()
    if (!address || /^(?:0x)?0+$/i.test(address)) continue
    if (windowMatches(window, entry)) matches.push(window)
  }
  if (!matches.length) return null
  matches.sort(function(a, b) {
    var left = focusRank(a)
    var right = focusRank(b)
    if (left !== right) return left - right
    return String(a.address).localeCompare(String(b.address))
  })
  return matches[0]
}

function addressSpec(address) {
  var value = String(address || "").trim()
  if (!value || !/^(?:0x)?[0-9a-f]+$/i.test(value)) return ""
  if (/^(?:0x)?0+$/i.test(value)) return ""
  return /^0x/i.test(value) ? value : "0x" + value
}

function focusDispatch(address, usingLua) {
  var spec = addressSpec(address)
  if (!spec) return ""
  if (usingLua === true) return 'hl.dsp.focus({ window = "address:' + spec + '" })'
  return "focuswindow address:" + spec
}

// Convert a Quickshell QStringList to argv without trimming or dropping
// entries. Arguments such as "" and "a b" are exact process arguments.
function argvList(value) {
  var out = []
  if (value === undefined || value === null) return out
  if (typeof value === "string") {
    if (value.length) out.push(value)
    return out
  }
  var length = Number(value.length)
  if (!isFinite(length) || length < 0) {
    var single = String(value)
    if (single.length) out.push(single)
    return out
  }
  for (var i = 0; i < length; i++) {
    out.push(String(value[i] === undefined || value[i] === null ? "" : value[i]))
  }
  return out
}

function commandList(value) {
  var out = argvList(value)
  return out.length ? out : null
}

function terminalCommand(terminal, command) {
  var prefix = commandList(terminal)
  var words = commandList(command)
  if (!prefix || !words) return null
  return prefix.concat(words)
}

function parseProbe(text) {
  var result = { hidden: {}, terminal: null, session: [], error: "" }
  var parsed = null
  try {
    parsed = JSON.parse(String(text === undefined || text === null ? "" : text))
  } catch (error) {
    result.error = "invalid helper output"
    return result
  }
  if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
    result.error = "helper output is not an object"
    return result
  }
  if (parsed.hidden && typeof parsed.hidden === "object" && !Array.isArray(parsed.hidden)) {
    for (var id in parsed.hidden) {
      if (hasOwn(parsed.hidden, id) && parsed.hidden[id])
        setOwn(result.hidden, desktopId(id), String(parsed.hidden[id]))
    }
  }
  if (Array.isArray(parsed.session)) result.session = stringList(parsed.session)
  var terminal = parsed.terminal
  if (terminal && typeof terminal === "object" && Array.isArray(terminal.command))
    result.terminal = argvList(terminal.command)
  return result
}

if (typeof module !== "undefined") {
  module.exports = {
    desktopId: desktopId,
    stringList: stringList,
    argvList: argvList,
    entriesFrom: entriesFrom,
    findEntry: findEntry,
    entryAliases: entryAliases,
    windowAliases: windowAliases,
    windowMatches: windowMatches,
    focusableWindow: focusableWindow,
    focusDispatch: focusDispatch,
    terminalCommand: terminalCommand,
    parseProbe: parseProbe
  }
}
