// Fixture-driven tests for the pure launcher model. The ranker and frecency
// implementation are the vendored upstream files, injected exactly as QML does.

const test = require('node:test')
const assert = require('node:assert/strict')

const Ranker = require('../../modules/launcher/vendor/Ranker.js')
const Frecency = require('../../modules/launcher/vendor/Frecency.js')
const Launcher = require('../../modules/launcher/LauncherModel.js')

const NOW = 1_800_000_000_000
const DAY = 86_400_000
const DEPS = { Ranker, Frecency }

const APPS = [
  { id: 'app:firefox', name: 'Firefox', description: 'Browse the web', keywords: ['browser', 'internet', 'mozilla'] },
  { id: 'app:files', name: 'Files', description: 'Browse local files', keywords: ['nautilus', 'folders'] },
  { id: 'app:terminal', name: 'Terminal', description: 'Run shell commands', keywords: ['console', 'shell'] },
  { id: 'app:alpine', name: 'Alpine Mail', description: 'Read mail', keywords: ['email'] }
]

const COMMANDS = [
  { id: 'custom:focus', name: 'Focus Mode', description: 'Mute notification toasts', route: 'notifications', keywords: ['deep work'], aliases: ['fm'] },
  { id: 'custom:empty-only', name: 'Empty Only', description: 'Only in the empty launcher', when: 'empty' },
  { id: 'custom:search-only', name: 'Search Only', description: 'Only while searching', when: 'searching' },
  { id: 'custom:orphan', name: 'Orphan Command', description: 'Has no route group', route: 'unknown-group' },
  { id: 'custom:root', name: 'Root Route Command', description: 'Nested route root', route: 'root' },
  { id: 'custom:child', name: 'Child Route Command', description: 'Nested route child', route: 'child' },
  { id: 'custom:disabled', name: 'Disabled Command', description: 'Never shown', disabled: true }
]

const ROUTES = [
  { id: 'notifications', title: 'Notifications', breadcrumbs: ['Workspace'] },
  { id: 'root', title: 'Root' },
  { id: 'child', title: 'Child', parent: 'root' }
]

const HOSTILE_IDS = ['constructor', 'toString', '__proto__', 'hasOwnProperty']

function hostileCatalog() {
  return Launcher.buildCatalog({
    applications: HOSTILE_IDS.map((id, index) => ({
      id,
      name: `Hostile App ${index}`,
      description: `Literal ${id} application`,
      keywords: [id]
    })),
    commands: HOSTILE_IDS.map((id, index) => ({
      id: `custom:${id}`,
      name: `Hostile Command ${index}`,
      description: `Literal ${id} command`,
      route: id,
      aliases: [id]
    })),
    routes: [
      { id: 'constructor', title: 'Constructor Route' },
      { id: '__proto__', title: 'Proto Route', parent: 'constructor' },
      { id: 'toString', title: 'String Route' },
      { id: 'hasOwnProperty', title: 'Own Property Route' }
    ]
  })
}

function catalog() {
  return Launcher.buildCatalog({
    includeDefaults: true,
    applications: APPS,
    commands: COMMANDS,
    routes: ROUTES
  })
}

function findCatalogEntry(list, id) {
  for (const entry of list) if (entry.id === id) return entry
  return null
}

function run(overrides) {
  return Launcher.search({ catalog: catalog(), nowMs: NOW, ...overrides }, DEPS)
}

function rowIds(result) {
  return result.rows.map((row) => row.id)
}

function sectionIds(result) {
  return result.sections.map((section) => section.id)
}

function allSectionRowIds(result) {
  return result.sections.flatMap((section) => section.rows.map((row) => row.id))
}

test('defaults are owned, stable, and copied per call', () => {
  const first = Launcher.defaults()
  assert.equal(first.version, Launcher.MODEL_VERSION)
  assert.equal(first.commands.length, 17)
  assert.equal(first.routes.length, 8)
  assert.deepEqual(first.usage, {})
  assert.deepEqual(first.settings, {})
  assert.equal(findCatalogEntry(first.commands, 'omashell:display').route, 'appearance')
  const musicKeywords = findCatalogEntry(first.commands, 'omashell:music').keywords
  assert.ok(musicKeywords.includes('mpris'))
  assert.ok(!musicKeywords.includes('mpra'))

  first.commands[0].name = 'Mutated'
  first.routes.length = 0
  first.usage.example = { anchor: 1 }
  const second = Launcher.defaults()
  assert.notEqual(second.commands[0].name, 'Mutated')
  assert.equal(second.routes.length, 8)
  assert.deepEqual(second.usage, {})
})

test('buildCatalog merges apps, commands, and route groups', () => {
  const list = catalog()
  const firefox = findCatalogEntry(list, 'app:firefox')
  assert.equal(firefox.type, 'application')
  assert.equal(firefox.kind, 'app')
  assert.deepEqual(firefox.breadcrumbs, ['Applications'])

  const display = findCatalogEntry(list, 'omashell:display')
  assert.equal(display.type, 'command')
  assert.deepEqual(display.breadcrumbs, ['Omashell', 'Appearance'])

  const focus = findCatalogEntry(list, 'custom:focus')
  assert.deepEqual(focus.breadcrumbs, ['Workspace', 'Notifications'])

  assert.deepEqual(findCatalogEntry(list, 'custom:orphan').breadcrumbs, ['Commands'])
  assert.deepEqual(findCatalogEntry(list, 'custom:root').breadcrumbs, ['Root'])
  assert.deepEqual(findCatalogEntry(list, 'custom:child').breadcrumbs, ['Root', 'Child'])
  assert.equal(findCatalogEntry(list, 'custom:disabled').disabled, true)
})

test('buildCatalog defaults are optional and explicit ids replace defaults', () => {
  const withoutDefaults = Launcher.buildCatalog({ applications: APPS, commands: COMMANDS })
  assert.equal(findCatalogEntry(withoutDefaults, 'omashell:display'), null)
  assert.equal(findCatalogEntry(withoutDefaults, 'app:firefox').name, 'Firefox')

  const overridden = Launcher.buildCatalog({
    includeDefaults: true,
    routes: [{ id: 'appearance', title: 'Monitors' }],
    commands: [{ id: 'omashell:display', name: 'Screen Setup', route: 'appearance' }]
  })
  const allDisplays = overridden.filter((entry) => entry.id === 'omashell:display')
  assert.equal(allDisplays.length, 1)
  assert.equal(allDisplays[0].name, 'Screen Setup')
  assert.deepEqual(allDisplays[0].breadcrumbs, ['Monitors'])
})

test('hostile literal ids and keywords survive catalog building and search', () => {
  const list = hostileCatalog()
  assert.equal(list.length, HOSTILE_IDS.length * 2)

  for (const id of HOSTILE_IDS) {
    const app = findCatalogEntry(list, id)
    assert.ok(app, `application id ${id} is kept`)
    assert.equal(app.type, 'application')
    assert.deepEqual(app.breadcrumbs, ['Applications'])

    const command = findCatalogEntry(list, `custom:${id}`)
    assert.ok(command, `command id ${id} is kept`)
  }

  assert.deepEqual(findCatalogEntry(list, 'custom:constructor').breadcrumbs, ['Constructor Route'])
  assert.deepEqual(findCatalogEntry(list, 'custom:__proto__').breadcrumbs, [
    'Constructor Route',
    'Proto Route'
  ])
  assert.deepEqual(findCatalogEntry(list, 'custom:toString').breadcrumbs, ['String Route'])
  assert.deepEqual(findCatalogEntry(list, 'custom:hasOwnProperty').breadcrumbs, ['Own Property Route'])

  for (const id of HOSTILE_IDS) {
    const ids = rowIds(Launcher.search({ catalog: list, query: id, nowMs: NOW }, DEPS))
    assert.ok(ids.includes(id), `application ${id} matches its literal keyword`)
    assert.ok(ids.includes(`custom:${id}`), `command ${id} matches its literal alias`)
  }
  assert.equal(Object.getPrototypeOf({}), Object.prototype)
  assert.equal({}.constructor, Object)
})

test('hostile ids work as settings, favorites, and prior usage keys', () => {
  const list = hostileCatalog()
  const settings = {
    constructor: { favoriteOrder: 0 },
    ['__proto__']: { favoriteOrder: 1, alias: 'proto-app' },
    toString: { alias: 'string-app' }
  }
  let usage = Launcher.recordUsage({}, '__proto__', NOW, 'proto-app', DEPS)
  usage = Launcher.recordUsage(usage, 'constructor', NOW - DAY, '', DEPS)
  usage = Launcher.recordUsage(usage, 'toString', NOW - 2 * DAY, '', DEPS)

  assert.ok(Object.prototype.hasOwnProperty.call(settings, '__proto__'))
  assert.equal(Object.getPrototypeOf(settings), Object.prototype)
  assert.ok(Object.prototype.hasOwnProperty.call(usage, '__proto__'))
  assert.equal(Object.getPrototypeOf(usage), Object.prototype)
  assert.equal(usage['__proto__'].openedAt, NOW)
  assert.equal(usage['constructor'].openedAt, NOW - DAY)

  const empty = Launcher.search({ catalog: list, settings, usage, nowMs: NOW }, DEPS)
  assert.deepEqual(empty.sections[0].rows.map((row) => row.id), ['constructor', '__proto__'])
  assert.deepEqual(empty.sections[1].rows.map((row) => row.id), ['toString'])

  const alias = Launcher.search({ catalog: list, query: 'proto-app', settings, nowMs: NOW }, DEPS)
  assert.equal(alias.rows[0].id, '__proto__')
  assert.equal(alias.rows[0].alias, 'proto-app')

  const copied = Launcher.recordUsage(usage, 'hasOwnProperty', NOW, '', DEPS)
  assert.equal(Object.getPrototypeOf(copied), Object.prototype)
  assert.equal(copied['__proto__'].openedAt, NOW)
  assert.ok(Object.prototype.hasOwnProperty.call(copied, 'hasOwnProperty'))

  const cleaned = Launcher.resetUsage(usage, '__proto__')
  assert.equal(Object.getPrototypeOf(cleaned), Object.prototype)
  assert.ok(!Object.prototype.hasOwnProperty.call(cleaned, '__proto__'))
  assert.ok(Object.prototype.hasOwnProperty.call(usage, '__proto__'))
  assert.deepEqual(Launcher.resetUsage(usage, 'missing'), usage)
})

test('query returns plain ordered rows with section metadata', () => {
  const result = run({ query: 'fire' })
  assert.equal(result.query, 'fire')
  assert.deepEqual(sectionIds(result), ['results'])
  assert.equal(result.rows[0].id, 'app:firefox')

  const row = result.rows[0]
  assert.equal(row.name, 'Firefox')
  assert.equal(row.description, 'Browse the web')
  assert.deepEqual(row.breadcrumbs, ['Applications'])
  assert.equal(row.section, 'results')
  assert.equal(row.sectionTitle, 'Results')
  assert.equal(row.type, 'application')
  assert.equal(row.kind, 'app')
  assert.equal(Array.isArray(row.aliases), true)
  assert.deepEqual(result.sections[0].rows, result.rows)
  assert.equal(result.sections[0].start, 0)
  assert.equal(result.sections[0].count, result.rows.length)
})

test('fuzzy ranking recognises titles, prefixes, and route groups', () => {
  assert.equal(run({ query: 'displ' }).rows[0].id, 'omashell:display')
  assert.equal(run({ query: 'clip' }).rows[0].id, 'omashell:clipboard')

  const appearance = rowIds(run({ query: 'appearance' }))
  assert.ok(appearance.includes('omashell:display'))
  assert.ok(appearance.includes('omashell:wallpaper'))

  const theme = rowIds(run({ query: 'theme' }))
  assert.ok(theme.includes('omashell:display'))
  assert.ok(theme.includes('omashell:wallpaper'))
})

test('alias matches outrank ordinary title matches', () => {
  const result = run({ query: 'paste' })
  assert.equal(result.rows[0].id, 'omashell:clipboard')
  assert.equal(result.rows[0].alias, 'paste')

  const focus = run({ query: 'fm' })
  assert.equal(focus.rows[0].id, 'custom:focus')
  assert.equal(focus.rows[0].alias, 'fm')

  const settingsAlias = run({ query: 'term', settings: { 'app:terminal': { alias: 'term' } } })
  assert.equal(settingsAlias.rows[0].id, 'app:terminal')
  assert.equal(settingsAlias.rows[0].alias, 'term')
})

test('an exact alias beats an exact title', () => {
  const list = Launcher.buildCatalog({
    applications: [{ id: 'app:firefox', name: 'Firefox', description: 'Browser' }],
    commands: [{ id: 'custom:browser', name: 'Open Browser', description: 'Web', aliases: ['firefox'] }]
  })
  const result = Launcher.search({ catalog: list, query: 'firefox', nowMs: NOW }, DEPS)
  assert.equal(result.rows[0].id, 'custom:browser')
  assert.equal(result.rows[0].alias, 'firefox')
})

test('frecency breaks ranking ties and powers empty-query suggestions', () => {
  const list = Launcher.buildCatalog({
    applications: [
      { id: 'app:alpha', name: 'Alpha Tool', description: 'First' },
      { id: 'app:alpine', name: 'Alpine Tool', description: 'Second' },
      { id: 'app:amber', name: 'Amber Tool', description: 'Third' }
    ]
  })
  let usage = Launcher.recordUsage({}, 'app:alpha', NOW, '', DEPS)
  usage = Launcher.recordUsage(usage, 'app:alpine', NOW - DAY, '', DEPS)

  const ranked = Launcher.search({ catalog: list, query: 'al', usage, nowMs: NOW }, DEPS)
  assert.equal(ranked.rows[0].id, 'app:alpha')
  assert.ok(ranked.rows[0].frecency > ranked.rows[1].frecency)

  const empty = Launcher.search({ catalog: list, usage, nowMs: NOW }, DEPS)
  assert.deepEqual(sectionIds(empty), ['suggestions', 'applications'])
  assert.deepEqual(empty.sections[0].rows.map((row) => row.id), ['app:alpha', 'app:alpine'])
  assert.deepEqual(empty.sections[1].rows.map((row) => row.id), ['app:amber'])
})

test('empty query orders favorites, suggestions, commands, then applications', () => {
  let usage = Launcher.recordUsage({}, 'omashell:dnd', NOW, '', DEPS)
  usage = Launcher.recordUsage(usage, 'app:firefox', NOW - DAY, '', DEPS)
  usage = Launcher.recordUsage(usage, 'app:files', NOW - 2 * DAY, '', DEPS)

  const settings = {
    'app:terminal': { favoriteOrder: 1 },
    'omashell:display': { favoriteOrder: 0 }
  }
  const result = run({ usage, settings })

  assert.deepEqual(sectionIds(result), ['favorites', 'suggestions', 'commands', 'applications'])
  assert.deepEqual(result.sections[0].rows.map((row) => row.id), ['omashell:display', 'app:terminal'])
  assert.equal(result.sections[0].rows[0].favoriteOrder, 0)
  assert.deepEqual(result.sections[1].rows.map((row) => row.id), ['omashell:dnd', 'app:firefox', 'app:files'])
  assert.ok(rowIds(result).includes('omashell:wallpaper'))
  assert.ok(!result.sections[2].rows.some((row) => row.id === 'omashell:display'))
  assert.ok(!result.sections[3].rows.some((row) => row.id === 'app:firefox'))
  assert.deepEqual(result.rows.map((row) => row.id), allSectionRowIds(result))
})

test('favorites array sets order and favorites stay visible while searching-only', () => {
  const result = run({
    favorites: ['app:terminal', 'app:firefox'],
    settings: { 'custom:search-only': { favoriteOrder: 0 } }
  })
  assert.deepEqual(result.sections[0].rows.map((row) => row.id), [
    'custom:search-only',
    'app:terminal',
    'app:firefox'
  ])
  assert.ok(!result.sections[1].rows.some((row) => row.id === 'custom:search-only'))
})

test('disabled commands and apps disappear from every section', () => {
  const settings = { 'custom:focus': { enabled: false } }
  const query = run({ query: 'focus', settings })
  assert.ok(!rowIds(query).includes('custom:focus'))
  assert.equal(query.rows[0].id, 'omashell:dnd')

  const disabledArray = run({ query: 'fire', disabled: ['app:firefox'] })
  assert.ok(!rowIds(disabledArray).includes('app:firefox'))

  const empty = run({ disabled: ['app:firefox', 'custom:focus'] })
  assert.ok(!rowIds(empty).includes('app:firefox'))
  assert.ok(!rowIds(empty).includes('custom:focus'))
  assert.ok(!rowIds(empty).includes('custom:disabled'))
})

test('when=empty and when=searching are honoured', () => {
  const query = run({ query: 'empty only' })
  assert.ok(!rowIds(query).includes('custom:empty-only'))

  const searching = run({ query: 'search only' })
  assert.ok(rowIds(searching).includes('custom:search-only'))

  const empty = run({})
  assert.ok(rowIds(empty).includes('custom:empty-only'))
  assert.ok(!rowIds(empty).includes('custom:search-only'))
})

test('filter restricts both query and empty results', () => {
  const apps = run({ query: 'fire', filter: 'applications' })
  assert.ok(rowIds(apps).includes('app:firefox'))
  assert.ok(apps.rows.every((row) => row.type === 'application'))

  const noCommands = run({ query: 'fire', filter: 'commands' })
  assert.ok(noCommands.rows.every((row) => row.type === 'command'))
  assert.ok(!rowIds(noCommands).includes('app:firefox'))

  const emptyApps = run({ filter: 'applications', settings: { 'app:firefox': { favoriteOrder: 0 } } })
  assert.deepEqual(sectionIds(emptyApps), ['favorites', 'applications'])
  assert.ok(emptyApps.rows.every((row) => row.type === 'application'))

  const emptyCommands = run({ filter: 'commands' })
  assert.ok(emptyCommands.rows.every((row) => row.type === 'command'))
  assert.deepEqual(sectionIds(emptyCommands), ['commands'])
})

test('recorded search terms boost matches and expire after 17 days', () => {
  const list = Launcher.buildCatalog({
    applications: [
      { id: 'app:alpha', name: 'Alpha Tool', description: 'First' },
      { id: 'app:alpine', name: 'Alpine Tool', description: 'Second' }
    ]
  })
  // Alpha has far more frecency; Alpine has the exact learned search term.
  const usage = {
    'app:alpha': {
      anchor: NOW / 1000 + 60 * DAY,
      openedAt: NOW,
      searchTerms: [{ term: 'other', at: NOW }]
    },
    'app:alpine': {
      anchor: NOW / 1000 + DAY,
      openedAt: NOW,
      searchTerms: [{ term: 'al', at: NOW }]
    }
  }
  const current = Launcher.search({ catalog: list, usage, query: 'al', nowMs: NOW }, DEPS)
  assert.equal(current.rows[0].id, 'app:alpine')

  const stale = Launcher.search({ catalog: list, usage, query: 'al', nowMs: NOW + 18 * DAY }, DEPS)
  assert.equal(stale.rows[0].id, 'app:alpha')
})

test('suggestions are capped while remaining visited items stay in their section', () => {
  const apps = []
  for (let i = 0; i < 8; i++) {
    apps.push({ id: `app:used-${i}`, name: `Used Tool ${i}`, description: `Tool ${i}` })
  }
  const list = Launcher.buildCatalog({ applications: apps })
  let usage = {}
  for (const app of apps) usage = Launcher.recordUsage(usage, app.id, NOW, '', DEPS)

  const result = Launcher.search({ catalog: list, usage, nowMs: NOW }, DEPS)
  assert.equal(result.sections[0].id, 'suggestions')
  assert.equal(result.sections[0].rows.length, Launcher.SUGGESTIONS_LIMIT)
  assert.deepEqual(result.sections[1].id, 'applications')
  assert.equal(result.sections[1].rows.length, apps.length - Launcher.SUGGESTIONS_LIMIT)
  assert.equal(result.rows.length, apps.length)
})

test('no match returns an empty result with no sections', () => {
  const result = run({ query: 'zzzzqqqq' })
  assert.deepEqual(result.rows, [])
  assert.deepEqual(result.sections, [])
})

test('recordUsage is pure, records visits, and preserves search history', () => {
  const original = {}
  const first = Launcher.recordUsage(original, 'app:firefox', NOW, '  QZX  ', DEPS)
  assert.notEqual(first, original)
  assert.deepEqual(original, {})
  assert.equal(first['app:firefox'].openedAt, NOW)
  assert.deepEqual(first['app:firefox'].searchTerms.map((term) => term.term), ['qzx'])
  assert.ok(Frecency.score(first['app:firefox'].anchor, NOW / 1000) > 100)

  const second = Launcher.recordUsage(first, 'app:firefox', NOW + DAY, '', DEPS)
  assert.equal(second['app:firefox'].openedAt, NOW + DAY)
  assert.deepEqual(second['app:firefox'].searchTerms.map((term) => term.term), ['qzx'])
  assert.ok(second['app:firefox'].anchor > first['app:firefox'].anchor)
  assert.equal(first['app:firefox'].openedAt, NOW)

  const third = Launcher.recordUsage(second, 'app:firefox', NOW + 2 * DAY, 'web', DEPS)
  assert.deepEqual(third['app:firefox'].searchTerms.map((term) => term.term), ['qzx', 'web'])

  const noId = Launcher.recordUsage(third, '', NOW, 'ignored', DEPS)
  assert.notEqual(noId, third)
  assert.deepEqual(noId, third)
})

test('resetUsage is pure and drops only the requested entry', () => {
  const usage = Launcher.recordUsage({}, 'app:firefox', NOW, '', DEPS)
  const next = Launcher.resetUsage(usage, 'app:firefox')
  assert.notEqual(next, usage)
  assert.deepEqual(next, {})
  assert.ok(usage['app:firefox'])
  assert.deepEqual(Launcher.resetUsage(usage, 'missing'), usage)
})

test('injected dependencies are required explicitly', () => {
  assert.throws(() => Launcher.search({ catalog: [] }), /deps\.Ranker\.rank/)
  assert.throws(() => Launcher.search({ catalog: [] }, { Ranker }), /deps\.Frecency\.score/)
  assert.throws(() => Launcher.recordUsage({}, 'x', NOW, '', {}), /recordVisit/)
})
