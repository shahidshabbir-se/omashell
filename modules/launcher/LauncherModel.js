// Pure launcher catalog, search, and usage state.
//
// This file has no filesystem, process, or Quickshell dependencies. The host
// owns persistence and execution; this module only turns plain candidates into
// ordered, sectioned rows. Ranking and frecency are injected so the same file
// runs in Node and QML:
//
//   var result = Launcher.search(input, { Ranker: Ranker, Frecency: Frecency })
//
// Public API
//   defaults()                         -> { version, commands, routes, usage, settings }
//   defaultCommands()                  -> owned command definitions
//   defaultRoutes()                    -> route groups used for breadcrumbs
//   buildCatalog(input)                -> normalized candidates
//   search(input, deps)                -> { query, filter, rows, sections }
//   recordUsage(usage, id, nowMs, term, deps) -> new usage map
//   resetUsage(usage, id)              -> new usage map
//
// search(input) fields
//   query, applications, commands, routes, includeDefaults,
//   catalog (prebuilt, otherwise built from the above),
//   usage, settings, favorites, disabled, filter, sensitivity, nowMs
//
// settings[id] may contain { alias, aliases, favoriteOrder, enabled }.
// usage[id] is a Frecency entry: { anchor, openedAt, searchTerms }.
// favorites is an ordered id array; disabled is an id array.
// Rows are plain objects with id, name, description, breadcrumbs, section,
// sectionTitle, type, kind, route, action, aliases, alias, favoriteOrder, and
// frecency.

var MODEL_VERSION = 1
var SUGGESTIONS_LIMIT = 6
var DEFAULT_SENSITIVITY = 'medium'

var SECTIONS = {
  favorites: 'favorites',
  suggestions: 'suggestions',
  commands: 'commands',
  applications: 'applications',
  results: 'results'
}

var SECTION_TITLES = {
  favorites: 'Favorites',
  suggestions: 'Suggestions',
  commands: 'Commands',
  applications: 'Applications',
  results: 'Results'
}

// Commands are owned by omashell, not copied from Omarchy. The action string is
// opaque to this model; the host maps it to an IPC call or route.
var DEFAULT_ROUTES = [
  { id: 'appearance', title: 'Appearance', breadcrumbs: ['Omashell'], keywords: ['look', 'theme'] },
  { id: 'connectivity', title: 'Connectivity', breadcrumbs: ['Omashell'], keywords: ['network', 'wireless'] },
  { id: 'sound', title: 'Sound', breadcrumbs: ['Omashell'], keywords: ['audio', 'volume'] },
  { id: 'media', title: 'Media', breadcrumbs: ['Omashell'], keywords: ['player', 'music'] },
  { id: 'notifications', title: 'Notifications', breadcrumbs: ['Omashell'], keywords: ['alerts', 'toast'] },
  { id: 'time', title: 'Time', breadcrumbs: ['Omashell'], keywords: ['clock', 'calendar'] },
  { id: 'capture', title: 'Capture', breadcrumbs: ['Omashell'], keywords: ['screenshot', 'image'] },
  { id: 'system', title: 'System', breadcrumbs: ['Omashell'], keywords: ['session', 'power'] }
]

var DEFAULT_COMMANDS = [
  {
    id: 'omashell:display',
    name: 'Display Settings',
    description: 'Resolution, scale, and display arrangement',
    route: 'appearance',
    action: 'toggleDisplay',
    keywords: ['monitor', 'resolution', 'scale', 'brightness'],
    aliases: ['display']
  },
  {
    id: 'omashell:wallpaper',
    name: 'Wallpaper',
    description: 'Choose and apply a wallpaper',
    route: 'appearance',
    action: 'toggleWallpaper',
    keywords: ['background', 'image', 'desktop'],
    aliases: ['bg', 'background']
  },
  {
    id: 'omashell:network',
    name: 'Network',
    description: 'Wi-Fi, wired connections, and DNS',
    route: 'connectivity',
    action: 'toggleNetwork',
    keywords: ['wifi', 'ethernet', 'dns', 'connection'],
    aliases: ['wifi']
  },
  {
    id: 'omashell:bluetooth',
    name: 'Bluetooth',
    description: 'Devices, pairing, and adapter state',
    route: 'connectivity',
    action: 'toggleBluetooth',
    keywords: ['devices', 'pair', 'adapter'],
    aliases: ['bt']
  },
  {
    id: 'omashell:wifi-share',
    name: 'Share Wi-Fi',
    description: 'Show a QR code for the current network',
    route: 'connectivity',
    action: 'toggleWifiShare',
    keywords: ['qr', 'password', 'guest'],
    aliases: ['share']
  },
  {
    id: 'omashell:audio',
    name: 'Audio',
    description: 'Outputs, inputs, and stream volume',
    route: 'sound',
    action: 'toggleAudio',
    keywords: ['volume', 'speaker', 'microphone', 'sink'],
    aliases: ['sound']
  },
  {
    id: 'omashell:music',
    name: 'Music',
    description: 'Control the current media player',
    route: 'media',
    action: 'toggleMusic',
    keywords: ['player', 'mpris', 'playback'],
    aliases: ['player']
  },
  {
    id: 'omashell:notifications',
    name: 'Notification Center',
    description: 'Review live notifications and history',
    route: 'notifications',
    action: 'toggleNotifications',
    keywords: ['history', 'alerts', 'toast'],
    aliases: ['notifications', 'notif']
  },
  {
    id: 'omashell:dnd',
    name: 'Toggle Do Not Disturb',
    description: 'Silence notification toasts',
    route: 'notifications',
    action: 'toggleDoNotDisturb',
    keywords: ['focus', 'silence', 'mute', 'dnd'],
    aliases: ['dnd', 'focus']
  },
  {
    id: 'omashell:calendar',
    name: 'Calendar',
    description: 'Open the calendar panel',
    route: 'time',
    action: 'toggleCalendar',
    keywords: ['date', 'month', 'schedule'],
    aliases: ['date']
  },
  {
    id: 'omashell:weather',
    name: 'Weather',
    description: 'Current conditions and forecast',
    route: 'time',
    action: 'toggleWeather',
    keywords: ['forecast', 'temperature', 'rain'],
    aliases: ['forecast']
  },
  {
    id: 'omashell:world-clock',
    name: 'World Clock',
    description: 'Times in other time zones',
    route: 'time',
    action: 'toggleWorldClock',
    keywords: ['timezone', 'clocks', 'time'],
    aliases: ['clock']
  },
  {
    id: 'omashell:screenshot',
    name: 'Capture Screenshot',
    description: 'Take a screenshot with Omasnap',
    route: 'capture',
    action: 'captureScreenshot',
    keywords: ['grab', 'capture', 'image'],
    aliases: ['shot', 'screenshot']
  },
  {
    id: 'omashell:open-latest-screenshot',
    name: 'Open Latest Screenshot',
    description: 'Open the newest saved screenshot',
    route: 'capture',
    action: 'openLatestScreenshot',
    keywords: ['image', 'view', 'last'],
    aliases: ['latest']
  },
  {
    id: 'omashell:edit-latest-screenshot',
    name: 'Edit Latest Screenshot',
    description: 'Open the newest screenshot in the editor',
    route: 'capture',
    action: 'editLatestScreenshot',
    keywords: ['image', 'annotate', 'last'],
    aliases: ['annotate']
  },
  {
    id: 'omashell:power',
    name: 'Power',
    description: 'Battery status and power profiles',
    route: 'system',
    action: 'togglePower',
    keywords: ['battery', 'profile', 'energy'],
    aliases: ['battery']
  },
  {
    id: 'omashell:clipboard',
    name: 'Clipboard History',
    description: 'Browse and paste recent clipboard entries',
    route: 'system',
    action: 'toggleClipboard',
    keywords: ['copy', 'paste', 'history', 'clipboard'],
    aliases: ['cb', 'paste']
  }
]

function isObject(value) {
  return value !== null && typeof value === 'object' && !Array.isArray(value)
}

function isFiniteNumber(value) {
  return typeof value === 'number' && isFinite(value)
}

var hasOwn = Object.prototype.hasOwnProperty

// Internal lookup maps are prototype-free so literal ids such as "constructor"
// or "__proto__" behave like any other key instead of hitting Object.prototype.
function createMap() {
  return Object.create(null)
}

function hasKey(map, key) {
  return map !== null && typeof map === 'object' && hasOwn.call(map, key)
}

function getKey(map, key) {
  return hasKey(map, key) ? map[key] : undefined
}

// Public maps stay ordinary objects with their usual shape. A literal
// "__proto__" key is defined explicitly, because assignment would replace the
// map's prototype instead of storing a key.
function setKey(map, key, value) {
  if (key === '__proto__') {
    Object.defineProperty(map, key, {
      value: value,
      enumerable: true,
      configurable: true,
      writable: true
    })
  } else {
    map[key] = value
  }
  return map
}

function copyMap(value) {
  var out = {}
  if (isObject(value)) {
    for (var key in value) {
      if (hasOwn.call(value, key)) setKey(out, key, value[key])
    }
  }
  return out
}

function cloneList(list) {
  var out = []
  if (!Array.isArray(list)) return out
  for (var i = 0; i < list.length; i++) {
    var entry = list[i]
    if (!isObject(entry)) continue
    var copy = {}
    for (var key in entry) {
      var value = entry[key]
      copy[key] = Array.isArray(value) ? value.slice() : value
    }
    out.push(copy)
  }
  return out
}

function stringList(value) {
  var out = []
  function add(item) {
    if (item === undefined || item === null) return
    var text = String(item).trim()
    if (text) out.push(text)
  }
  if (Array.isArray(value)) {
    for (var i = 0; i < value.length; i++) add(value[i])
  } else {
    add(value)
  }
  return out
}

function uniqueStrings(list) {
  var out = []
  var seen = createMap()
  for (var i = 0; i < list.length; i++) {
    var text = String(list[i] || '').trim()
    if (!text) continue
    var key = text.toLowerCase()
    if (seen[key]) continue
    seen[key] = true
    out.push(text)
  }
  return out
}

function slug(value) {
  return String(value || '')
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, '-')
    .replace(/^-+|-+$/g, '')
}

function normalizeWhen(value) {
  var when = String(value || '')
  if (when === 'empty' || when === 'searching') return when
  return 'always'
}

function normalizeRouteList(routes) {
  var list = []
  var indexes = createMap()
  function add(entry) {
    if (typeof entry === 'string') entry = { id: entry, title: entry }
    if (!isObject(entry)) return
    var title = String(entry.title || entry.name || entry.label || entry.id || '').trim()
    var id = String(entry.id || entry.route || slug(title)).trim()
    if (!id) return
    var route = {
      id: id,
      title: title || id,
      description: String(entry.description || entry.subtitle || '').trim(),
      parent: String(entry.parent || '').trim(),
      breadcrumbs: stringList(entry.breadcrumbs || entry.breadcrumb),
      keywords: stringList(entry.keywords)
    }
    if (!hasKey(indexes, id)) {
      indexes[id] = list.length
      list.push(route)
    } else {
      list[indexes[id]] = route
    }
  }
  if (Array.isArray(routes)) for (var i = 0; i < routes.length; i++) add(routes[i])
  return list
}

function routeMap(routes) {
  var out = createMap()
  for (var i = 0; i < routes.length; i++) out[routes[i].id] = routes[i]
  return out
}

// Breadcrumb path for a route, including the route itself. An explicit
// breadcrumbs array is the ancestry above that route.
function routePath(routeId, byId) {
  var chain = []
  var seen = createMap()
  var id = String(routeId || '')
  while (id && byId[id] && !seen[id]) {
    seen[id] = true
    var route = byId[id]
    chain.unshift(route.title)
    if (route.breadcrumbs.length) {
      chain = route.breadcrumbs.concat(chain)
      break
    }
    id = route.parent
  }
  return chain
}

function routeKeywords(routeId, byId) {
  var out = []
  var seen = createMap()
  var id = String(routeId || '')
  while (id && byId[id] && !seen[id]) {
    seen[id] = true
    out = out.concat(byId[id].keywords)
    id = byId[id].parent
  }
  return out
}

function breadcrumbsFor(entry, type, byId) {
  var explicit = stringList(entry.breadcrumbs || entry.breadcrumb)
  if (explicit.length) return explicit
  if (type === 'application') return ['Applications']
  var routeId = String(entry.route || entry.group || '').trim()
  if (!routeId) return ['Commands']
  var chain = routePath(routeId, byId)
  return chain.length ? chain : ['Commands']
}

function candidateName(entry, type) {
  var name = String(entry.name || entry.title || entry.label || '').trim()
  if (name) return name
  var id = String(entry.id || entry.desktopId || '').trim()
  return id || (type === 'application' ? 'Application' : 'Command')
}

function candidateId(entry, type, name, index) {
  var id = String(entry.id || entry.desktopId || '').trim()
  if (id) return id
  var base = slug(name) || 'item'
  return (type === 'application' ? 'app:' : 'command:') + base + (index ? ':' + index : '')
}

function normalizeCandidate(entry, type, byId, index) {
  if (!isObject(entry)) return null
  var name = candidateName(entry, type)
  var id = candidateId(entry, type, name, index)
  var description = String(
    entry.description || entry.subtitle || entry.comment || entry.detail || ''
  ).trim()
  var aliases = uniqueStrings(
    stringList(entry.alias).concat(stringList(entry.aliases))
  )
  var keywords = stringList(entry.keywords)
  var breadcrumbs = breadcrumbsFor(entry, type, byId)
  var route = type === 'application' ? '' : String(entry.route || entry.group || '').trim()

  // Route titles and app metadata are useful last-resort search terms without
  // changing the row's visible breadcrumbs.
  keywords = keywords.concat(stringList(entry.genericName))
  keywords = keywords.concat(stringList(entry.categories))
  if (route) {
    keywords = keywords.concat(routePath(route, byId))
    keywords = keywords.concat(routeKeywords(route, byId))
  }
  keywords = keywords.concat(breadcrumbs)
  if (entry.exec) keywords.push(String(entry.exec))
  if (entry.desktopId && entry.desktopId !== id) keywords.push(String(entry.desktopId))

  var favoriteOrder = isFiniteNumber(entry.favoriteOrder) ? entry.favoriteOrder : null
  var action = entry.action !== undefined ? entry.action : entry.command
  if (action === undefined && typeof entry.run === 'string') action = entry.run
  return {
    id: id,
    name: name,
    title: name,
    description: description,
    subtitle: description,
    type: type,
    kind: String(entry.kind || (type === 'application' ? 'app' : 'command')),
    keywords: uniqueStrings(keywords),
    aliases: aliases,
    route: route,
    action: String(action || '').trim(),
    breadcrumbs: breadcrumbs,
    when: normalizeWhen(entry.when || (entry.rootSearch && entry.rootSearch.when)),
    disabled: entry.disabled === true || entry.enabled === false,
    favoriteOrder: favoriteOrder,
    icon: String(entry.icon || '')
  }
}

function addCandidate(out, indexes, candidate) {
  if (!candidate) return
  if (!hasKey(indexes, candidate.id)) {
    indexes[candidate.id] = out.length
    out.push(candidate)
  } else {
    out[indexes[candidate.id]] = candidate
  }
}

// Normalize apps, owned commands, and route groups into one stable catalog.
// includeDefaults merges the owned command/route defaults before explicit
// entries; an explicit entry with the same id replaces the default.
function buildCatalog(input) {
  var source = isObject(input) ? input : {}
  var routeEntries = []
  var commandEntries = []
  if (source.includeDefaults) {
    routeEntries = routeEntries.concat(defaultRoutes())
    commandEntries = commandEntries.concat(defaultCommands())
  }
  if (Array.isArray(source.routes)) routeEntries = routeEntries.concat(source.routes)
  if (Array.isArray(source.commands)) commandEntries = commandEntries.concat(source.commands)

  var routes = normalizeRouteList(routeEntries)
  var byId = routeMap(routes)
  var out = []
  var indexes = createMap()
  for (var i = 0; i < commandEntries.length; i++) {
    addCandidate(out, indexes, normalizeCandidate(commandEntries[i], 'command', byId, i))
  }
  var applications = Array.isArray(source.applications)
    ? source.applications
    : (Array.isArray(source.apps) ? source.apps : [])
  for (var j = 0; j < applications.length; j++) {
    addCandidate(out, indexes, normalizeCandidate(applications[j], 'application', byId, j))
  }
  return out
}

function settingFor(settings, id) {
  var value = getKey(settings, id)
  return isObject(value) ? value : {}
}

function aliasesFor(candidate, setting) {
  var list = candidate.aliases.slice()
  list = list.concat(stringList(setting.alias))
  list = list.concat(stringList(setting.aliases))
  return uniqueStrings(list)
}

function aliasForQuery(aliases, query) {
  if (!aliases.length) return ''
  var q = String(query || '').trim().toLowerCase()
  if (!q) return aliases[0]
  var prefix = ''
  for (var i = 0; i < aliases.length; i++) {
    var alias = aliases[i].toLowerCase()
    if (alias === q) return aliases[i]
    if (!prefix && alias.length > q.length && alias.indexOf(q) === 0) prefix = aliases[i]
  }
  return prefix || aliases[0]
}

function favoriteOrderFor(candidate, setting, favorites) {
  if (Array.isArray(favorites)) {
    for (var i = 0; i < favorites.length; i++) {
      if (String(favorites[i]) === candidate.id) return i
    }
  }
  if (isFiniteNumber(setting.favoriteOrder)) return setting.favoriteOrder
  return candidate.favoriteOrder
}

function isDisabled(candidate, setting, disabled) {
  if (candidate.disabled) return true
  if (setting.enabled === false || setting.disabled === true) return true
  if (Array.isArray(disabled)) {
    for (var i = 0; i < disabled.length; i++) {
      if (String(disabled[i]) === candidate.id) return true
    }
  }
  return false
}

function filterAllows(type, filter) {
  if (filter === 'applications') return type === 'application'
  if (filter === 'commands') return type !== 'application'
  return true
}

// Attach usage and settings metadata in the shape the injected Ranker expects.
function decorate(candidate, ctx) {
  var setting = settingFor(ctx.settings, candidate.id)
  var aliases = aliasesFor(candidate, setting)
  var entry = getKey(ctx.usage, candidate.id)
  var frecency = 1
  if (isObject(entry) && isFiniteNumber(entry.anchor)) {
    frecency = ctx.Frecency.score(entry.anchor, ctx.nowMs / 1000)
  }
  return {
    id: candidate.id,
    name: candidate.name,
    title: candidate.name,
    description: candidate.description,
    subtitle: candidate.description,
    type: candidate.type,
    kind: candidate.kind,
    keywords: candidate.keywords.concat(aliases),
    aliases: aliases,
    alias: aliasForQuery(aliases, ctx.query),
    route: candidate.route,
    action: candidate.action,
    breadcrumbs: candidate.breadcrumbs.slice(),
    when: candidate.when,
    icon: candidate.icon,
    favoriteOrder: favoriteOrderFor(candidate, setting, ctx.favorites),
    frecency: frecency,
    openedAt: isObject(entry) && isFiniteNumber(entry.openedAt) ? entry.openedAt : null,
    searchTerms: isObject(entry) && Array.isArray(entry.searchTerms) ? entry.searchTerms : []
  }
}

function rowFor(candidate, sectionId) {
  return {
    id: candidate.id,
    name: candidate.name,
    description: candidate.description,
    breadcrumbs: candidate.breadcrumbs.slice(),
    section: sectionId,
    sectionTitle: SECTION_TITLES[sectionId] || sectionId,
    type: candidate.type,
    kind: candidate.kind,
    route: candidate.route,
    action: candidate.action,
    aliases: candidate.aliases.slice(),
    alias: candidate.alias,
    icon: candidate.icon,
    favoriteOrder: candidate.favoriteOrder,
    frecency: candidate.frecency
  }
}

function sectionFor(id, candidates) {
  if (!candidates.length) return null
  var rows = []
  for (var i = 0; i < candidates.length; i++) rows.push(rowFor(candidates[i], id))
  return { id: id, title: SECTION_TITLES[id], start: 0, count: rows.length, rows: rows }
}

function finishResult(query, filter, sections) {
  var rows = []
  var offset = 0
  for (var i = 0; i < sections.length; i++) {
    var section = sections[i]
    section.start = offset
    section.count = section.rows.length
    offset += section.rows.length
    for (var j = 0; j < section.rows.length; j++) rows.push(section.rows[j])
  }
  return { query: query, filter: filter, rows: rows, sections: sections }
}

function finiteOr(value, fallback) {
  return isFiniteNumber(value) ? value : fallback
}

// Search returns a flat ordered row list plus the same rows grouped into
// sections. A query produces one Results section; an empty query produces
// Favorites, Suggestions, Commands, and Applications in that order.
function search(input, deps) {
  var source = isObject(input) ? input : {}
  var dependencies = isObject(deps) ? deps : {}
  if (!dependencies.Ranker || typeof dependencies.Ranker.rank !== 'function')
    throw new Error('LauncherModel.search requires deps.Ranker.rank')
  if (!dependencies.Frecency || typeof dependencies.Frecency.score !== 'function')
    throw new Error('LauncherModel.search requires deps.Frecency.score')

  var query = String(source.query === undefined || source.query === null ? '' : source.query).trim()
  var filter = source.filter === 'applications' || source.filter === 'commands'
    ? source.filter
    : 'all'
  var nowMs = finiteOr(source.nowMs, finiteOr(dependencies.nowMs, Date.now()))
  var catalog = Array.isArray(source.catalog) ? source.catalog : buildCatalog(source)
  var ctx = {
    query: query,
    settings: source.settings,
    usage: source.usage,
    favorites: source.favorites,
    disabled: source.disabled,
    nowMs: nowMs,
    Frecency: dependencies.Frecency
  }
  var pool = []
  for (var i = 0; i < catalog.length; i++) {
    var candidate = catalog[i]
    if (!candidate || !filterAllows(candidate.type, filter)) continue
    var setting = settingFor(source.settings, candidate.id)
    if (isDisabled(candidate, setting, source.disabled)) continue
    pool.push(decorate(candidate, ctx))
  }

  var options = {
    sensitivity: source.sensitivity || DEFAULT_SENSITIVITY,
    nowMs: nowMs
  }

  if (query) {
    var searchable = []
    for (var s = 0; s < pool.length; s++) {
      if (pool[s].when !== 'empty') searchable.push(pool[s])
    }
    var ranked = dependencies.Ranker.rank(searchable, query, options)
    var queryRows = []
    for (var r = 0; r < ranked.length; r++) queryRows.push(ranked[r].candidate)
    var results = sectionFor(SECTIONS.results, queryRows)
    return finishResult(query, filter, results ? [results] : [])
  }

  var shown = []
  for (var w = 0; w < pool.length; w++) {
    if (pool[w].when !== 'searching' || pool[w].favoriteOrder !== null) shown.push(pool[w])
  }

  var taken = createMap()
  var favorites = []
  for (var f = 0; f < shown.length; f++) {
    if (shown[f].favoriteOrder === null) continue
    favorites.push(shown[f])
    taken[shown[f].id] = true
  }
  favorites.sort(function(a, b) {
    if (a.favoriteOrder !== b.favoriteOrder) return a.favoriteOrder - b.favoriteOrder
    return a.name.localeCompare(b.name)
  })

  var frequent = []
  for (var g = 0; g < shown.length; g++) {
    if (taken[shown[g].id] || !(shown[g].frecency > 1)) continue
    frequent.push(shown[g])
  }
  var suggestions = dependencies.Ranker.rank(frequent, '', options).slice(0, SUGGESTIONS_LIMIT)
  for (var h = 0; h < suggestions.length; h++) taken[suggestions[h].candidate.id] = true

  var commandPool = []
  var appPool = []
  for (var p = 0; p < shown.length; p++) {
    if (taken[shown[p].id]) continue
    if (shown[p].type === 'application') appPool.push(shown[p])
    else commandPool.push(shown[p])
  }
  var commands = dependencies.Ranker.rank(commandPool, '', options)
  var applications = dependencies.Ranker.rank(appPool, '', options)

  var sections = []
  var favoriteSection = sectionFor(SECTIONS.favorites, favorites)
  var suggestionSection = sectionFor(SECTIONS.suggestions, suggestions.map(function(item) { return item.candidate }))
  var commandSection = sectionFor(SECTIONS.commands, commands.map(function(item) { return item.candidate }))
  var appSection = sectionFor(SECTIONS.applications, applications.map(function(item) { return item.candidate }))
  if (favoriteSection) sections.push(favoriteSection)
  if (suggestionSection) sections.push(suggestionSection)
  if (commandSection) sections.push(commandSection)
  if (appSection) sections.push(appSection)
  return finishResult('', filter, sections)
}

// Pure usage bookkeeping. Returns a new map; the caller persists it.
function recordUsage(usage, id, nowMs, searchTerm, deps) {
  var dependencies = isObject(deps) ? deps : {}
  if (!dependencies.Frecency || typeof dependencies.Frecency.recordVisit !== 'function')
    throw new Error('LauncherModel.recordUsage requires deps.Frecency.recordVisit')
  var next = copyMap(usage)
  var key = String(id || '').trim()
  if (!key) return next
  var at = finiteOr(nowMs, Date.now())
  setKey(next, key, dependencies.Frecency.recordVisit(getKey(usage, key), at, searchTerm))
  return next
}

function resetUsage(usage, id) {
  var next = copyMap(usage)
  var key = String(id || '').trim()
  if (key) delete next[key]
  return next
}

function defaultCommands() {
  return cloneList(DEFAULT_COMMANDS)
}

function defaultRoutes() {
  return cloneList(DEFAULT_ROUTES)
}

function defaults() {
  return {
    version: MODEL_VERSION,
    commands: defaultCommands(),
    routes: defaultRoutes(),
    usage: {},
    settings: {}
  }
}

if (typeof module !== 'undefined') {
  module.exports = {
    MODEL_VERSION: MODEL_VERSION,
    SUGGESTIONS_LIMIT: SUGGESTIONS_LIMIT,
    SECTIONS: SECTIONS,
    defaults: defaults,
    defaultCommands: defaultCommands,
    defaultRoutes: defaultRoutes,
    buildCatalog: buildCatalog,
    search: search,
    recordUsage: recordUsage,
    resetUsage: resetUsage
  }
}
