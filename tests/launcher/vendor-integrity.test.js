const test = require('node:test')
const assert = require('node:assert/strict')
const { createHash } = require('node:crypto')
const { readFileSync, readdirSync, statSync } = require('node:fs')
const { join, resolve } = require('node:path')
const { spawnSync } = require('node:child_process')

const repo = resolve(__dirname, '../..')
const vendorDir = join(repo, 'modules/launcher/vendor')
const manifestPath = join(vendorDir, 'UPSTREAM')
const verifyScript = join(repo, 'scripts/vendor-launcher-verify.sh')
const updateScript = join(repo, 'scripts/vendor-launcher-update.sh')

const readManifest = () => {
  const meta = {}
  const entries = []
  for (const raw of readFileSync(manifestPath, 'utf8').split('\n')) {
    const line = raw.trim()
    if (!line || line.startsWith('#')) continue
    const [key, ...rest] = line.split(/\s+/)
    assert.ok(['source', 'commit', 'license', 'license_file', 'file'].includes(key), `unknown manifest key: ${key}`)
    if (key === 'file') {
      const [upstream, vendored, sha256] = rest
      assert.ok(upstream && vendored && sha256, `malformed manifest line: ${line}`)
      entries.push({ upstream, vendored, sha256 })
    } else {
      assert.equal(meta[key], undefined, `duplicate manifest key: ${key}`)
      meta[key] = rest.join(' ')
    }
  }
  return { meta, entries }
}

const sha256 = (path) => createHash('sha256').update(readFileSync(path)).digest('hex')

test('manifest pins one upstream commit and the exact vendored file set', () => {
  const { meta, entries } = readManifest()
  assert.match(meta.source, /^[A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+$/)
  assert.match(meta.commit, /^[0-9a-f]{40}$/)
  assert.equal(meta.license, 'MIT')
  assert.equal(meta.license_file, 'LICENSES/omacast.txt')
  assert.deepEqual(entries.map((entry) => entry.upstream).sort(), ['core/Frecency.js', 'core/Ranker.js'])
  assert.deepEqual(entries.map((entry) => entry.vendored).sort(), ['Frecency.js', 'Ranker.js'])
  assert.deepEqual(
    readdirSync(vendorDir).filter((name) => name.endsWith('.js')).sort(),
    ['Frecency.js', 'Ranker.js']
  )
  for (const entry of entries) assert.match(entry.sha256, /^[0-9a-f]{64}$/)
})

test('vendored bytes match their pinned SHA256 checksums', () => {
  for (const entry of readManifest().entries) {
    assert.equal(sha256(join(vendorDir, entry.vendored)), entry.sha256, entry.vendored)
  }
})

test('vendored files have no runtime dependencies beyond the JavaScript built-ins', () => {
  for (const name of ['Ranker.js', 'Frecency.js']) {
    const source = readFileSync(join(vendorDir, name), 'utf8')
    assert.doesNotMatch(source, /\brequire\s*\(/, `${name} must not require modules`)
    assert.doesNotMatch(source, /^\s*(?:import|export)\s/m, `${name} must not use ESM imports`)
    assert.match(source, /module\.exports/, `${name} must keep its CommonJS export guard`)
  }
})

test('MIT notice covers the vendored files', () => {
  const notice = readFileSync(join(repo, 'LICENSES/omacast.txt'), 'utf8')
  assert.match(notice, /MIT License/)
  assert.match(notice, /Copyright \(c\) 2026 typecraft and omacast contributors/)
  assert.match(notice, /typecraft-dev\/oma-cast/)
})

test('offline verifier accepts the checkout and never fetches', () => {
  const source = readFileSync(verifyScript, 'utf8')
  assert.doesNotMatch(source, /\b(?:curl|wget|git|rsync|ssh)\b/, 'verifier must stay offline')
  const result = spawnSync('bash', [verifyScript], { cwd: repo, encoding: 'utf8' })
  assert.equal(result.status, 0, result.stderr)
  assert.match(result.stdout, /ok Ranker\.js [0-9a-f]{64}/)
  assert.match(result.stdout, /ok Frecency\.js [0-9a-f]{64}/)
})

test('updater is an explicit, reviewable CLI', () => {
  assert.ok(statSync(updateScript).mode & 0o111, 'updater must be executable')
  assert.equal(spawnSync('bash', [updateScript, '-h']).status, 0)
  const missing = spawnSync('bash', [updateScript], { encoding: 'utf8' })
  assert.equal(missing.status, 2)
  assert.match(missing.stderr, /--commit is required/)
  const badRef = spawnSync('bash', [updateScript, '--commit', 'HEAD'], { encoding: 'utf8' })
  assert.equal(badRef.status, 2)
  assert.match(badRef.stderr, /40-character lowercase SHA/)

  const help = spawnSync('bash', [updateScript, '-h'], { encoding: 'utf8' }).stdout
  for (const flag of ['--commit SHA', '--dry-run', '--yes']) assert.ok(help.includes(flag), flag)
  for (const script of [verifyScript, updateScript]) {
    assert.equal(spawnSync('bash', ['-n', script]).status, 0, script)
  }
})
