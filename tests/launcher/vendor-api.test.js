const test = require('node:test')
const assert = require('node:assert/strict')
const Frecency = require('../../modules/launcher/vendor/Frecency.js')
const Ranker = require('../../modules/launcher/vendor/Ranker.js')

const NOW = 1_800_000_000_000
const candidates = [
  { id: 'files', type: 'application', title: 'Files' },
  { id: 'firefox', type: 'application', title: 'Firefox' }
]
const titles = (ranked) => ranked.map((entry) => entry.candidate.title)

test('rank returns candidates paired with match records', () => {
  const ranked = Ranker.rank(candidates, 'fi', { nowMs: NOW })
  assert.deepEqual(titles(ranked), ['Files', 'Firefox'])
  assert.equal(ranked[0].candidate, candidates[0])
  assert.equal(ranked[0].record.query, 'fi')
  assert.equal(ranked[0].record.isMatching, true)
  assert.equal(ranked[0].record.frecency, 1)
})

test('recordVisit output feeds rank frecency, openedAt and searchTerms', () => {
  let entry = null
  for (let i = 0; i < 3; i++) entry = Frecency.recordVisit(entry, NOW + i * 1000, 'fi')
  assert.equal(entry.openedAt, NOW + 2000)
  assert.deepEqual(entry.searchTerms, [{ term: 'fi', at: NOW + 2000 }])

  const frecency = Frecency.score(entry.anchor, NOW / 1000)
  assert.ok(frecency > 300, `expected a boosted frecency, got ${frecency}`)
  const ranked = Ranker.rank(
    candidates.map((candidate) => (candidate.id === 'firefox'
      ? { ...candidate, frecency, openedAt: entry.openedAt, searchTerms: entry.searchTerms }
      : candidate)),
    'fi',
    { nowMs: NOW }
  )
  assert.deepEqual(titles(ranked), ['Firefox', 'Files'])
  assert.equal(ranked[0].record.frecency, frecency)
  assert.equal(ranked[0].record.searchTerm.kind, 'exact')
})

test('recordVisit without a search term keeps the stored terms', () => {
  const first = Frecency.recordVisit(null, NOW, 'browser')
  const second = Frecency.recordVisit(first, NOW + 1000, '')
  assert.deepEqual(second.searchTerms, first.searchTerms)
  assert.equal(second.openedAt, NOW + 1000)
  assert.ok(second.anchor > first.anchor)
})

test('empty query keeps pinned candidates ahead of frecency order', () => {
  const ranked = Ranker.rank([
    { id: 'a', type: 'application', title: 'Alpha', frecency: 500 },
    { id: 'p', type: 'command', title: 'Pinned', pinPriority: 1 }
  ], '   ', { nowMs: NOW })
  assert.deepEqual(titles(ranked), ['Pinned', 'Alpha'])
})

test('public API surface used by the launcher integration', () => {
  for (const name of ['rank', 'buildRecord', 'fuzzyMatch', 'transliterate', 'normalize']) {
    assert.equal(typeof Ranker[name], 'function', `Ranker.${name}`)
  }
  for (const name of ['recordVisit', 'score', 'visit']) {
    assert.equal(typeof Frecency[name], 'function', `Frecency.${name}`)
  }
  assert.equal(typeof Frecency.MAX_SEARCH_TERMS, 'number')
  assert.equal(Frecency.SEARCH_TERM_WINDOW_MS, 17 * 86400 * 1000)
})
