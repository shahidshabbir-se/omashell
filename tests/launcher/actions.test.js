// Tests for the pure launcher action contract and preference operations.
//
//   node --test tests/launcher/actions.test.js

const test = require('node:test')
const assert = require('node:assert/strict')

const Actions = require('../../modules/launcher/LauncherActions.js')

const ROW_DEFAULTS = {
  type: 'Command',
  favorite: false,
  alias: '',
  frecency: 1,
  canMoveFavoriteUp: false,
  canMoveFavoriteDown: false
}

function row(overrides) {
  return Object.assign({ id: 'omashell:display' }, ROW_DEFAULTS, overrides)
}

function appRow(overrides) {
  return row(Object.assign({ id: 'app:firefox', type: 'Application' }, overrides))
}

const ids = (actions) => actions.map((action) => action.id)
const find = (actions, id) => actions.find((action) => action.id === id)
const action = (id, label, glyph, shortcut, section) => ({ id, label, glyph, shortcut, section })

function deepFreeze(value) {
  if (value && typeof value === 'object') {
    Object.getOwnPropertyNames(value).forEach((key) => deepFreeze(value[key]))
    Object.freeze(value)
  }
  return value
}

// ─── actionsFor: contextual rows ─────────────────────────────────────────────

test('an application row carries the documented label, glyph, shortcut, and section', () => {
  const actions = Actions.actionsFor(appRow({
    favorite: true,
    alias: 'ff',
    frecency: 101,
    canMoveFavoriteUp: true,
    canMoveFavoriteDown: true
  }))

  assert.deepEqual(actions, [
    action('open', 'Open Application', '\uf35d', '\u21B5', 'open'),
    action('open-new', 'Open New Window', '', 'Shift \u21B5', 'open'),
    action('copy-id', 'Copy Desktop ID', '\uf0c5', 'Ctrl Shift C', 'copy'),
    action('favorite-remove', 'Remove from Favorites', '\uf006', 'Ctrl Shift F', 'favorites'),
    action('favorite-up', 'Move Up in Favorites', '\uf062', 'Ctrl Alt \u2191', 'favorites'),
    action('favorite-down', 'Move Down in Favorites', '\uf063', 'Ctrl Alt \u2193', 'favorites'),
    action('set-alias', 'Change Alias', '\uf02b', '', 'configure'),
    action('remove-alias', 'Remove Alias', '\uf02b', '', 'configure'),
    action('reset-ranking', 'Reset Ranking', '\uf0e2', '', 'configure'),
    action('disable', 'Disable Application', '\uf05e', 'Alt Shift D', 'disable')
  ])
})

test('a command runs, and never offers a new window, copy row, or desktop id', () => {
  const actions = Actions.actionsFor(row())

  assert.deepEqual(actions, [
    action('open', 'Run', '\uf04b', '\u21B5', 'open'),
    action('favorite-add', 'Add to Favorites', '\uf005', 'Ctrl Shift F', 'favorites'),
    action('set-alias', 'Set Alias', '\uf02b', '', 'configure'),
    action('disable', 'Disable Command', '\uf05e', 'Alt Shift D', 'disable')
  ])
})

const PLAIN_APP = ['open', 'open-new', 'copy-id', 'favorite-add', 'set-alias', 'disable']
const PLAIN_COMMAND = ['open', 'favorite-add', 'set-alias', 'disable']
const FAVORITE_APP = ['open', 'open-new', 'copy-id', 'favorite-remove', 'set-alias', 'disable']
const LEARNED_COMMAND = ['open', 'favorite-add', 'set-alias', 'reset-ranking', 'disable']

const CONTEXT_CASES = [
  ['a plain application', appRow(), PLAIN_APP],
  ['a favorite app with both moves', appRow({
    favorite: true, canMoveFavoriteUp: true, canMoveFavoriteDown: true
  }), [...FAVORITE_APP.slice(0, 4), 'favorite-up', 'favorite-down', ...FAVORITE_APP.slice(4)]],
  ['a favorite app with only an up move', appRow({ favorite: true, canMoveFavoriteUp: true }),
    [...FAVORITE_APP.slice(0, 4), 'favorite-up', ...FAVORITE_APP.slice(4)]],
  ['a favorite app with only a down move', appRow({ favorite: true, canMoveFavoriteDown: true }),
    [...FAVORITE_APP.slice(0, 4), 'favorite-down', ...FAVORITE_APP.slice(4)]],
  ['a favorite app without flags advertises no moves', appRow({ favorite: true }), FAVORITE_APP],
  ['move flags never add rows for a non-favorite', appRow({
    canMoveFavoriteUp: true, canMoveFavoriteDown: true
  }), PLAIN_APP],
  ['move flags must be literal true', appRow({
    favorite: true, canMoveFavoriteUp: 1, canMoveFavoriteDown: 'yes'
  }), FAVORITE_APP],
  ['an unknown type is treated as a command',
    { id: 'route:appearance', type: 'Menu' }, PLAIN_COMMAND],
  ['a missing type is treated as a command', { id: 'app:thing' }, PLAIN_COMMAND],
  ['the type is case-insensitive and the id is trimmed', appRow({
    id: '  app:firefox  ', type: 'APPLICATION'
  }), PLAIN_APP],
  ['a saved alias relabels set-alias and adds remove-alias',
    appRow({ alias: ' ff ' }),
    ['open', 'open-new', 'copy-id', 'favorite-add',
      'set-alias', 'remove-alias', 'disable']],
  ['a blank alias is not a saved alias', appRow({ alias: '   ' }), PLAIN_APP],
  ['a non-string alias is not a saved alias', row({ alias: 42 }), PLAIN_COMMAND],
  ['nested catalog aliases never become saved aliases',
    row({ aliases: ['display'] }), PLAIN_COMMAND],
  ['learned frecency offers reset-ranking', row({ frecency: 2 }), LEARNED_COMMAND],
  ['an explicit hasRanking flag offers reset-ranking', row({ hasRanking: true }), LEARNED_COMMAND]
]

for (const [name, input, expected] of CONTEXT_CASES) {
  test(`${name} yields the expected contextual rows`, () => {
    assert.deepEqual(ids(Actions.actionsFor(input)), expected)
  })
}

test('reset-ranking needs learned frecency or an explicit true', () => {
  for (const frecency of [undefined, null, 0, 0.5, 1, NaN, -Infinity, Infinity, '101', true]) {
    const actions = Actions.actionsFor(row({ frecency }))
    assert.equal(find(actions, 'reset-ranking'), undefined, String(frecency))
  }
  for (const frecency of [1.0001, 2, 101, 250.5]) {
    assert.ok(find(Actions.actionsFor(row({ frecency })), 'reset-ranking'), String(frecency))
  }
  for (const hasRanking of [1, 'true', {}, []]) {
    const actions = Actions.actionsFor(row({ hasRanking }))
    assert.equal(find(actions, 'reset-ranking'), undefined, String(hasRanking))
  }
  // Frecency still wins over an explicit false.
  assert.ok(find(Actions.actionsFor(row({ frecency: 101, hasRanking: false })), 'reset-ranking'))
})

test('rows without a usable id get no actions', () => {
  for (const input of [
    null, undefined, 'app:firefox', 42, [], {}, { id: '   ' }, { id: 7 }, new Date()
  ]) {
    assert.deepEqual(Actions.actionsFor(input), [], String(input))
  }
})

test('actionsFor returns fresh plain rows and never mutates the input', () => {
  const input = deepFreeze(appRow({
    favorite: true, alias: 'ff', frecency: 101, canMoveFavoriteUp: true, canMoveFavoriteDown: true
  }))
  const first = Actions.actionsFor(input)
  const second = Actions.actionsFor(input)

  assert.deepEqual(first, second)
  assert.notEqual(first, second)
  first.forEach((entry, index) => assert.notEqual(entry, second[index]))
  for (const entry of first) {
    assert.deepEqual(Object.keys(entry).sort(), ['glyph', 'id', 'label', 'section', 'shortcut'])
  }
})

test('every returned id is registered, unique, and in section order', () => {
  assert.deepEqual(Actions.SECTIONS, ['open', 'copy', 'favorites', 'configure', 'disable'])
  assert.equal(new Set(Actions.ACTION_IDS).size, Actions.ACTION_IDS.length)
  assert.deepEqual(Object.keys(Actions.ACTIONS).sort(), Actions.ACTION_IDS.slice().sort())
  for (const id of Actions.ACTION_IDS) assert.equal(Actions.ACTIONS[id], id)

  for (const input of [
    appRow(),
    appRow({
      favorite: true, alias: 'ff', frecency: 101, canMoveFavoriteUp: true, canMoveFavoriteDown: true
    }),
    row(),
    row({
      favorite: true, alias: 'd', frecency: 101, canMoveFavoriteUp: true, canMoveFavoriteDown: true
    })
  ]) {
    const actions = Actions.actionsFor(input)
    assert.equal(new Set(ids(actions)).size, actions.length)
    let lastSection = -1
    for (const entry of actions) {
      assert.ok(Actions.ACTION_IDS.includes(entry.id), entry.id)
      const section = Actions.SECTIONS.indexOf(entry.section)
      assert.ok(section >= lastSection, `${entry.id} out of group order`)
      lastSection = section
    }
  }
})

// ─── Preference operations ───────────────────────────────────────────────────

const PREFS = {
  aliases: { 'app:firefox': 'ff', 'omashell:display': 'disp' },
  favorites: ['app:firefox', 'omashell:display'],
  disabled: ['omashell:audio']
}

const isOwn = (object, key) => Object.prototype.hasOwnProperty.call(object, key)

const EDITORS = [
  ['setAlias', (prefs, id) => Actions.setAlias(prefs, id, 'a')],
  ['removeAlias', (prefs, id) => Actions.removeAlias(prefs, id)],
  ['addFavorite', (prefs, id) => Actions.addFavorite(prefs, id)],
  ['removeFavorite', (prefs, id) => Actions.removeFavorite(prefs, id)],
  ['moveFavorite', (prefs, id) => Actions.moveFavorite(prefs, id, 'up')],
  ['reorderFavorite', (prefs, id) => Actions.reorderFavorite(prefs, id, 0)],
  ['disable', (prefs, id) => Actions.disable(prefs, id)],
  ['restore', (prefs, id) => Actions.restore(prefs, id)]
]

test('setAlias trims, adds, replaces, and never mutates its input', () => {
  const input = deepFreeze(JSON.parse(JSON.stringify(PREFS)))

  assert.deepEqual(Actions.setAlias(input, ' app:files ', ' fm ').aliases, {
    'app:firefox': 'ff', 'omashell:display': 'disp', 'app:files': 'fm'
  })
  assert.equal(Actions.setAlias(input, 'app:firefox', 'browser').aliases['app:firefox'], 'browser')
  assert.deepEqual(input, PREFS)
})

test('setAlias removes on a blank or non-string value', () => {
  const expected = { 'omashell:display': 'disp' }
  for (const value of ['   ', null, undefined, 42]) {
    assert.deepEqual(Actions.setAlias(PREFS, 'app:firefox', value).aliases, expected, String(value))
  }
})

test('removeAlias removes one entry and leaves unknown ids alone', () => {
  const removed = Actions.removeAlias(PREFS, ' app:firefox ')
  assert.deepEqual(removed.aliases, { 'omashell:display': 'disp' })
  assert.deepEqual(removed.favorites, PREFS.favorites)

  const unknown = Actions.removeAlias(PREFS, 'app:missing')
  assert.deepEqual(unknown.aliases, PREFS.aliases)
  assert.notEqual(unknown, PREFS)
})

test('alias keys that would touch Object.prototype are never created', () => {
  for (const key of ['__proto__', 'prototype', 'constructor']) {
    const next = Actions.setAlias({ favorites: ['app:a'] }, key, 'boom')
    assert.equal(isOwn(next.aliases, key), false)
    assert.deepEqual(next.favorites, ['app:a'])
    assert.equal(Actions.aliasOf(next, key), '')
    assert.equal({}.boom, undefined)
    assert.equal(isOwn(Actions.removeAlias(next, key).aliases, key), false)
  }
  // A JSON document can carry "__proto__" as an own key; normalization drops it.
  const polluted = JSON.parse('{"aliases":{"__proto__":"x"},"favorites":[]}')
  const normalized = Actions.setAlias(polluted, 'app:a', 'a')
  assert.equal(isOwn(normalized.aliases, '__proto__'), false)
  assert.deepEqual(normalized.aliases, { 'app:a': 'a' })
  assert.equal({}.x, undefined)
})

test('list mutators edit only their own list and normalize ids', () => {
  const base = {
    aliases: { 'app:a': '   ' },
    favorites: ['b', 'a', 'b'],
    disabled: ['x', 'x']
  }

  assert.deepEqual(Actions.addFavorite(base, ' c '), {
    aliases: {}, favorites: ['b', 'a', 'c'], disabled: ['x']
  })
  assert.deepEqual(Actions.addFavorite(base, 'b').favorites, ['b', 'a'])
  assert.deepEqual(Actions.removeFavorite(base, ' a '), {
    aliases: {}, favorites: ['b'], disabled: ['x']
  })
  assert.deepEqual(Actions.disable(base, 'y'), {
    aliases: {}, favorites: ['b', 'a'], disabled: ['x', 'y']
  })
  assert.deepEqual(Actions.restore(base, 'x'), {
    aliases: {}, favorites: ['b', 'a'], disabled: []
  })
  for (const missing of ['   ', 5, null]) {
    assert.deepEqual(Actions.addFavorite(base, missing).favorites, ['b', 'a'], String(missing))
    assert.deepEqual(Actions.restore(base, missing).disabled, ['x'], String(missing))
  }
  assert.deepEqual(base.favorites, ['b', 'a', 'b'])
  assert.deepEqual(base.disabled, ['x', 'x'])
})

const FAVORITES = ['a', 'b', 'c', 'd']

const MOVE_CASES = [
  ['c', 'up', ['a', 'c', 'b', 'd']],
  ['b', 'down', ['a', 'c', 'b', 'd']],
  ['a', 2, ['b', 'c', 'a', 'd']],
  ['d', -3, ['d', 'a', 'b', 'c']],
  ['a', 'up', FAVORITES],
  ['d', 'down', FAVORITES],
  ['b', 0, FAVORITES],
  ['b', NaN, FAVORITES],
  ['b', 'sideways', FAVORITES],
  ['missing', 'up', FAVORITES]
]

const REORDER_CASES = [
  ['d', 0, ['d', 'a', 'b', 'c']],
  ['a', 2, ['b', 'c', 'a', 'd']],
  ['a', 99, ['b', 'c', 'd', 'a']],
  ['a', -5, FAVORITES],
  ['a', 0, FAVORITES],
  ['a', NaN, FAVORITES],
  ['missing', 0, FAVORITES]
]

test('moveFavorite shifts by places or direction and clamps at the edges', () => {
  const prefs = deepFreeze({ favorites: FAVORITES.slice() })
  for (const [id, offset, expected] of MOVE_CASES) {
    const moved = Actions.moveFavorite(prefs, id, offset)
    assert.deepEqual(moved.favorites, expected, `${id} ${String(offset)}`)
  }
  assert.deepEqual(prefs.favorites, FAVORITES)
})

test('reorderFavorite places an existing favorite at a clamped index', () => {
  const prefs = deepFreeze({ favorites: FAVORITES.slice() })
  for (const [id, index, expected] of REORDER_CASES) {
    const moved = Actions.reorderFavorite(prefs, id, index)
    assert.deepEqual(moved.favorites, expected, `${id} ${String(index)}`)
  }
  assert.deepEqual(prefs.favorites, FAVORITES)
})

test('malformed preferences yield valid empty preferences', () => {
  const inputs = [undefined, null, [], 'text', 42, true, { aliases: [] }, { favorites: 'a' }]
  for (const input of inputs) {
    for (const [name, run] of EDITORS) {
      const output = run(input, 'app:a')
      assert.deepEqual(Object.keys(output).sort(), ['aliases', 'disabled', 'favorites'], name)
      assert.ok(output.aliases !== null && typeof output.aliases === 'object')
      assert.ok(!Array.isArray(output.aliases))
      assert.ok(Array.isArray(output.favorites))
      assert.ok(Array.isArray(output.disabled))
    }
  }
})

test('no preference operation mutates another list or its input', () => {
  const input = deepFreeze({
    aliases: { 'app:a': 'a' },
    favorites: ['app:a', 'app:b'],
    disabled: ['app:c']
  })
  for (const [name, run] of EDITORS) {
    run(input, 'app:a')
    assert.deepEqual(input, {
      aliases: { 'app:a': 'a' },
      favorites: ['app:a', 'app:b'],
      disabled: ['app:c']
    }, name)
  }
  assert.deepEqual(Actions.removeFavorite(input, 'app:a').aliases, { 'app:a': 'a' })
  assert.deepEqual(Actions.removeFavorite(input, 'app:a').disabled, ['app:c'])
  assert.deepEqual(Actions.disable(input, 'app:a').favorites, ['app:a', 'app:b'])
  assert.deepEqual(Actions.setAlias(input, 'app:b', 'bee').favorites, ['app:a', 'app:b'])
})

test('favoriteContext tracks add and move order, and feeds actionsFor', () => {
  let prefs = {}
  assert.deepEqual(Actions.favoriteContext(prefs, 'app:a'), {
    favorite: false, canMoveFavoriteUp: false, canMoveFavoriteDown: false
  })

  for (const id of ['app:a', 'app:b', 'app:c']) prefs = Actions.addFavorite(prefs, id)
  const contexts = ['app:a', 'app:b', 'app:c', 'app:missing']
    .map((id) => Actions.favoriteContext(prefs, id))
  assert.deepEqual(contexts, [
    { favorite: true, canMoveFavoriteUp: false, canMoveFavoriteDown: true },
    { favorite: true, canMoveFavoriteUp: true, canMoveFavoriteDown: true },
    { favorite: true, canMoveFavoriteUp: true, canMoveFavoriteDown: false },
    { favorite: false, canMoveFavoriteUp: false, canMoveFavoriteDown: false }
  ])

  const context = Actions.favoriteContext(prefs, 'app:b')
  const actions = Actions.actionsFor(appRow(Object.assign({ id: 'app:b' }, context)))
  assert.deepEqual(ids(actions), [
    'open', 'open-new', 'copy-id', 'favorite-remove',
    'favorite-up', 'favorite-down', 'set-alias', 'disable'
  ])

  const moved = Actions.moveFavorite(prefs, 'app:b', 'down')
  assert.deepEqual(moved.favorites, ['app:a', 'app:c', 'app:b'])
  assert.deepEqual(Actions.favoriteContext(moved, 'app:b'), {
    favorite: true, canMoveFavoriteUp: true, canMoveFavoriteDown: false
  })
  assert.deepEqual(Actions.moveFavorite(moved, 'app:b', 'up').favorites, prefs.favorites)
})

test('queries read only stored own values', () => {
  assert.equal(Actions.aliasOf(PREFS, '  app:firefox  '), 'ff')
  assert.equal(Actions.aliasOf(PREFS, 'app:missing'), '')
  assert.equal(Actions.aliasOf({ aliases: Object.create({ 'app:x': 'inherited' }) }, 'app:x'), '')
  for (const key of ['__proto__', 'constructor', 'prototype']) {
    assert.equal(Actions.aliasOf({ aliases: { [key]: 'x' } }, key), '', key)
  }
  assert.equal(Actions.isFavorite(PREFS, 'omashell:display'), true)
  assert.equal(Actions.isFavorite(PREFS, 'app:missing'), false)
  assert.equal(Actions.isDisabled(PREFS, 'omashell:audio'), true)
  assert.equal(Actions.isDisabled(PREFS, 'omashell:display'), false)
  assert.equal(Actions.isDisabled(PREFS, '   '), false)
})
