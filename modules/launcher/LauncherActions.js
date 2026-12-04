// Pure contextual action rows and persisted preference edits for the launcher.
//
// This file has no filesystem, process, Quickshell, or ranking dependencies. It
// turns one presentation row into the ordered actions the host can actually
// dispatch, and edits the persisted `preferences` object without mutating it.
// Ranking/frecency math stays in the vendored launcher core; `reset-ranking`
// is only *offered* here, the host performs it with LauncherModel.resetUsage.
//
//   var actions = LauncherActions.actionsFor(row)
//   var prefs = LauncherActions.setAlias(preferences, row.id, "ff")
//
// The action set, ids, labels, shortcuts, and grouping are adapted from
// core/RootSearch.js in typecraft-dev/oma-cast at
// 2c388c71e8d40ff6a4f1f9dcfb642ac2215df81a, MIT licensed, copyright (c) 2026
// typecraft and omacast contributors. The notice is in LICENSES/omacast.txt.
// This is an original, focused reimplementation: it consumes a presentation
// row instead of a search candidate and adds the pure preference operations
// below.
//
// Public API
//   SECTIONS                               ordered section ids
//   ACTION_IDS                             every id this file can return
//   ACTIONS                                id -> id lookup for hosts
//   actionsFor(row)                        ordered action rows
//   setAlias / removeAlias(preferences, id[, alias])
//   addFavorite / removeFavorite(preferences, id)
//   moveFavorite(preferences, id, offset)  "up"/"down" or ±places
//   reorderFavorite(preferences, id, index)
//   disable / restore(preferences, id)
//   aliasOf(preferences, id)               saved alias or ""
//   isFavorite / isDisabled(preferences, id)
//   favoriteContext(preferences, id)       { favorite, canMoveFavoriteUp, canMoveFavoriteDown }
//
// Row contract for actionsFor(row)
//   id                  non-empty candidate id; trimmed, and no id means no actions
//   type                "Application" or "App" (case-insensitive) is an app;
//                       anything else is a command
//   favorite            true when the persisted favorites list contains the id
//   alias               explicitly saved alias, never a command's catalog aliases
//   frecency            Frecency.score(): 1 means unvisited (learned when > 1)
//   canMoveFavoriteUp   true only when this favorite can move toward index 0
//   canMoveFavoriteDown true only when it can move away from index 0
//   hasRanking          optional explicit "learned" flag, equivalent to frecency > 1
//
// Actions are plain { id, label, glyph, shortcut, section } objects returned in
// SECTIONS order, without duplicates:
//
//   open        open (↵; "Open Application" or "Run"), open-new for apps (Shift ↵)
//   copy        copy-id for apps only (Ctrl Shift C; "Copy Desktop ID")
//   favorites   favorite-add (Ctrl Shift F), or favorite-remove plus the
//               favorite-up/favorite-down rows (Ctrl Alt ↑/↓) the row allows
//   configure   set-alias ("Set Alias" or "Change Alias"), remove-alias when one
//               is saved, reset-ranking when the row is learned
//   disable     disable (Alt Shift D; "Disable Application" or "Disable Command").
//               Disabled ids never reach the menu; the search model drops them.
//
// Preference operations take and return the `preferences` object of the state
// document ({ aliases: { "<id>": "<alias>" }, favorites: ["<id>"],
// disabled: ["<id>"] }). Each returns a new object of that shape, never mutates
// its input, leaves unrelated entries and `usage` alone; callers persist it:
//
//     stateStore.update({
//       version: current.version || 1,
//       usage: current.usage,
//       preferences: LauncherActions.addFavorite(current.preferences, id)
//     })
//
// Inputs are normalized first: ids are trimmed strings (blank or non-string
// ids are dropped), duplicate favorites/disabled entries collapse, blank aliases
// are ignored, and alias keys that would touch Object.prototype ("__proto__",
// "prototype", "constructor") are never created. Malformed or missing input
// yields valid empty preferences. An operation that does not apply (already a
// favorite, already first, unknown id) returns an equivalent new object.

var RETURN = "\u21B5"
var SHIFT_RETURN = "Shift " + RETURN
var COPY_ID_SHORTCUT = "Ctrl Shift C"
var FAVORITE_SHORTCUT = "Ctrl Shift F"
var MOVE_UP_SHORTCUT = "Ctrl Alt \u2191"
var MOVE_DOWN_SHORTCUT = "Ctrl Alt \u2193"
var DISABLE_SHORTCUT = "Alt Shift D"

var SECTIONS = ["open", "copy", "favorites", "configure", "disable"]

function byType(applicationLabel, commandLabel) {
  return function (ctx) { return ctx.application ? applicationLabel : commandLabel }
}

// Ordered action table. `when` names a boolean in the context built by
// contextFor(); a row without `when` always applies. `label` is a string or a
// function of that context.
// Glyphs are the upstream Nerd Font marks (core/RootSearch.js actionsFor).
// Open Application uses nf-md-application, Run nf-fa-play, Copy nf-fa-copy,
// favorites nf-fa-star / nf-fa-star_o and arrows, alias nf-fa-plus, reset
// nf-fa-undo, and disable nf-fa-ban. Upstream leaves Open New Window without a
// mark, so this intentionally stays empty rather than inventing one.
var ROWS = [
  { id: "open", label: byType("Open Application", "Run"),
    glyph: byType("\uf35d", "\uf04b"), shortcut: RETURN, section: "open" },
  { id: "open-new", label: "Open New Window", when: "application",
    glyph: "", shortcut: SHIFT_RETURN, section: "open" },
  { id: "copy-id", label: "Copy Desktop ID", when: "application",
    glyph: "\uf0c5", shortcut: COPY_ID_SHORTCUT, section: "copy" },
  { id: "favorite-add", label: "Add to Favorites", when: "notFavorite",
    glyph: "\uf005", shortcut: FAVORITE_SHORTCUT, section: "favorites" },
  { id: "favorite-remove", label: "Remove from Favorites", when: "favorite",
    glyph: "\uf006", shortcut: FAVORITE_SHORTCUT, section: "favorites" },
  { id: "favorite-up", label: "Move Up in Favorites", when: "moveUp",
    glyph: "\uf062", shortcut: MOVE_UP_SHORTCUT, section: "favorites" },
  { id: "favorite-down", label: "Move Down in Favorites", when: "moveDown",
    glyph: "\uf063", shortcut: MOVE_DOWN_SHORTCUT, section: "favorites" },
  { id: "set-alias", label: function (ctx) { return ctx.hasAlias ? "Change Alias" : "Set Alias" },
    glyph: "\uf02b", shortcut: "", section: "configure" },
  { id: "remove-alias", label: "Remove Alias", when: "hasAlias",
    glyph: "\uf02b", shortcut: "", section: "configure" },
  { id: "reset-ranking", label: "Reset Ranking", when: "learned",
    glyph: "\uf0e2", shortcut: "", section: "configure" },
  { id: "disable", label: byType("Disable Application", "Disable Command"),
    glyph: "\uf05e", shortcut: DISABLE_SHORTCUT, section: "disable" }
]

// Id lists and the id -> id lookup hosts can use instead of literals.
var ACTION_IDS = ROWS.map(function (row) { return row.id })
var ACTIONS = {}
for (var a = 0; a < ACTION_IDS.length; a++) ACTIONS[ACTION_IDS[a]] = ACTION_IDS[a]

function isObject(value) {
  return value !== null && typeof value === "object" && !Array.isArray(value)
}

function hasOwn(object, key) {
  return Object.prototype.hasOwnProperty.call(object, key)
}

// Aliases become keys of plain objects; these names would mutate or shadow
// Object members instead of adding an entry.
function isSafeKey(key) {
  return key !== "__proto__" && key !== "prototype" && key !== "constructor"
}

function cleanId(value) {
  return typeof value === "string" ? value.trim() : ""
}

function cleanList(value) {
  var list = Array.isArray(value) ? value : []
  var out = []
  for (var i = 0; i < list.length; i++) {
    var id = cleanId(list[i])
    if (id !== "" && out.indexOf(id) === -1) out.push(id)
  }
  return out
}

function normalizePreferences(preferences) {
  var source = isObject(preferences) ? preferences : {}
  var keys = isObject(source.aliases) ? Object.keys(source.aliases) : []
  var aliases = {}
  for (var i = 0; i < keys.length; i++) {
    var key = keys[i]
    if (!isSafeKey(key)) continue
    var alias = source.aliases[key]
    if (typeof alias !== "string") continue
    alias = alias.trim()
    if (alias !== "") aliases[key] = alias
  }
  return {
    aliases: aliases,
    favorites: cleanList(source.favorites),
    disabled: cleanList(source.disabled)
  }
}

// ─── Queries ─────────────────────────────────────────────────────────────────

function listOf(preferences, field) {
  return cleanList(isObject(preferences) ? preferences[field] : null)
}

function aliasOf(preferences, id) {
  var key = cleanId(id)
  var aliases = isObject(preferences) ? preferences.aliases : null
  if (key === "" || !isSafeKey(key) || !isObject(aliases) || !hasOwn(aliases, key)) return ""
  var alias = aliases[key]
  return typeof alias === "string" ? alias.trim() : ""
}

function favoriteContext(preferences, id) {
  var list = listOf(preferences, "favorites")
  var key = cleanId(id)
  var at = key === "" ? -1 : list.indexOf(key)
  return {
    favorite: at !== -1,
    canMoveFavoriteUp: at > 0,
    canMoveFavoriteDown: at !== -1 && at < list.length - 1
  }
}

function isFavorite(preferences, id) {
  return favoriteContext(preferences, id).favorite
}

function isDisabled(preferences, id) {
  var key = cleanId(id)
  return key !== "" && listOf(preferences, "disabled").indexOf(key) !== -1
}

// ─── Actions ─────────────────────────────────────────────────────────────────

function isApplicationType(type) {
  var value = String(type === undefined || type === null ? "" : type).trim().toLowerCase()
  return value === "application" || value === "app"
}

function isLearned(row) {
  if (row.hasRanking === true) return true
  var frecency = row.frecency
  return typeof frecency === "number" && isFinite(frecency) && frecency > 1
}

function contextFor(row) {
  var favorite = row.favorite === true
  var alias = typeof row.alias === "string" ? row.alias.trim() : ""
  return {
    application: isApplicationType(row.type),
    favorite: favorite,
    notFavorite: !favorite,
    hasAlias: alias !== "",
    alias: alias,
    learned: isLearned(row),
    moveUp: favorite && row.canMoveFavoriteUp === true,
    moveDown: favorite && row.canMoveFavoriteDown === true
  }
}

// Ordered, contextual actions for one launcher row. Returns a new array of new
// objects on every call; the input row is never modified. Move rows appear only
// when the row says the move is possible, never for a non-favorite.
function actionsFor(row) {
  if (!isObject(row) || cleanId(row.id) === "") return []
  var ctx = contextFor(row)
  var out = []
  for (var i = 0; i < ROWS.length; i++) {
    var spec = ROWS[i]
    if (spec.when !== undefined && ctx[spec.when] !== true) continue
    out.push({
      id: spec.id,
      label: typeof spec.label === "function" ? spec.label(ctx) : spec.label,
      glyph: typeof spec.glyph === "function" ? spec.glyph(ctx) : spec.glyph,
      shortcut: spec.shortcut,
      section: spec.section
    })
  }
  return out
}

// ─── Preference operations ───────────────────────────────────────────────────

// Normalize once, then apply an edit to one list. Blank or non-string ids skip
// the edit, so every operation still returns valid preferences.
function edit(preferences, id, apply) {
  var out = normalizePreferences(preferences)
  var key = cleanId(id)
  if (key !== "") apply(out, key)
  return out
}

function append(list, key) {
  if (list.indexOf(key) === -1) list.push(key)
}

function drop(list, key) {
  var at = list.indexOf(key)
  if (at !== -1) list.splice(at, 1)
}

function moveTo(list, key, target) {
  var at = list.indexOf(key)
  if (at === -1 || at === target) return
  list.splice(at, 1)
  list.splice(target, 0, key)
}

function setAlias(preferences, id, alias) {
  return edit(preferences, id, function (out, key) {
    // Normalized aliases are own keys only, so removal is always safe; only
    // creating an entry can reach Object.prototype.
    var value = typeof alias === "string" ? alias.trim() : ""
    if (value === "") delete out.aliases[key]
    else if (isSafeKey(key)) out.aliases[key] = value
  })
}

function removeAlias(preferences, id) {
  return edit(preferences, id, function (out, key) {
    delete out.aliases[key]
  })
}

function addFavorite(preferences, id) {
  return edit(preferences, id, function (out, key) { append(out.favorites, key) })
}

function removeFavorite(preferences, id) {
  return edit(preferences, id, function (out, key) { drop(out.favorites, key) })
}

function moveStep(offset) {
  if (offset === "up") return -1
  if (offset === "down") return 1
  if (typeof offset !== "number" || !isFinite(offset) || offset === 0) return 0
  return offset < 0 ? Math.ceil(offset) : Math.floor(offset)
}

function clamp(value, min, max) {
  return value < min ? min : value > max ? max : value
}

// Moves an existing favorite by `offset` places ("up"/"down" or an integer),
// clamped to the list. Unknown ids and zero offsets leave the order unchanged.
function moveFavorite(preferences, id, offset) {
  return edit(preferences, id, function (out, key) {
    var step = moveStep(offset)
    var at = out.favorites.indexOf(key)
    if (step === 0 || at === -1) return
    moveTo(out.favorites, key, clamp(at + step, 0, out.favorites.length - 1))
  })
}

// Places an existing favorite at `index` (clamped). Unknown ids are a no-op;
// use addFavorite to append a new one.
function reorderFavorite(preferences, id, index) {
  return edit(preferences, id, function (out, key) {
    var at = out.favorites.indexOf(key)
    if (at === -1) return
    var target = typeof index === "number" && isFinite(index)
      ? clamp(Math.floor(index), 0, out.favorites.length - 1)
      : at
    moveTo(out.favorites, key, target)
  })
}

function disable(preferences, id) {
  return edit(preferences, id, function (out, key) { append(out.disabled, key) })
}

function restore(preferences, id) {
  return edit(preferences, id, function (out, key) { drop(out.disabled, key) })
}

if (typeof module !== "undefined") {
  module.exports = {
    SECTIONS: SECTIONS,
    ACTION_IDS: ACTION_IDS,
    ACTIONS: ACTIONS,
    actionsFor: actionsFor,
    setAlias: setAlias,
    removeAlias: removeAlias,
    addFavorite: addFavorite,
    removeFavorite: removeFavorite,
    moveFavorite: moveFavorite,
    reorderFavorite: reorderFavorite,
    disable: disable,
    restore: restore,
    aliasOf: aliasOf,
    isFavorite: isFavorite,
    isDisabled: isDisabled,
    favoriteContext: favoriteContext
  }
}
