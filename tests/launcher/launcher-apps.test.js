const test = require('node:test')
const assert = require('node:assert/strict')
const { readFileSync } = require('node:fs')
const { join, resolve } = require('node:path')
const Apps = require('../../modules/launcher/LauncherApps.js')

const repo = resolve(__dirname, '../..')
const qmlPath = join(repo, 'modules/launcher/LauncherApps.qml')
const helperPath = join(repo, 'modules/launcher/launcher_apps.py')

test('descriptors are launcher-model friendly and omit argv commands', () => {
  const entries = Apps.entriesFrom([
    {
      id: 'firefox',
      name: 'Firefox',
      genericName: 'Web Browser',
      comment: 'Browse the web',
      icon: 'firefox',
      keywords: ['browser', 'web'],
      categories: ['Network'],
      startupClass: 'Navigator',
      execString: 'firefox %u'
    },
    { id: 'hidden', name: 'Hidden', hidden: true },
    { id: 'nodisplay', name: 'No display', noDisplay: true },
    { id: 'session-hidden', name: 'Session hidden' }
  ], { 'session-hidden': 'only-show-in' })

  assert.deepEqual(entries.map((entry) => entry.id), ['firefox'])
  const entry = entries[0]
  assert.equal(entry.name, 'Firefox')
  assert.equal(entry.title, 'Firefox')
  assert.equal(entry.description, 'Web Browser')
  assert.equal(entry.subtitle, 'Web Browser')
  assert.equal(entry.genericName, 'Web Browser')
  assert.equal(entry.icon, 'firefox')
  assert.deepEqual(entry.keywords, ['browser', 'web'])
  assert.deepEqual(entry.categories, ['Network'])
  assert.equal(entry.startupClass, 'Navigator')
  assert.equal(entry.runInTerminal, false)
  assert.equal(entry.exec, 'firefox %u')
  // LauncherModel maps an application's command/action field to a command
  // string, so the private argv must not be in the public descriptor.
  assert.equal(entry.command, undefined)
})

test('ids are exact Quickshell desktop ids and are never suffix-normalized', () => {
  const entries = Apps.entriesFrom([
    { id: 'zulu', name: 'zulu' },
    { id: 'org.telegram.desktop', name: 'Telegram' },
    { id: 'alpha', name: 'Alpha' },
    { id: 'foo.desktop', name: 'Foo with suffix' }
  ], { 'foo.desktop': 'only-show-in' })
  assert.deepEqual(entries.map((entry) => entry.id), ['alpha', 'org.telegram.desktop', 'zulu'])
  assert.equal(Apps.desktopId('org.telegram.desktop'), 'org.telegram.desktop')
  assert.equal(Apps.findEntry(entries, 'org.telegram.desktop').name, 'Telegram')
  assert.equal(Apps.findEntry(entries, 'org.telegram'), null)
  assert.equal(Apps.findEntry(entries, 'missing'), null)
  // A hidden key hides that exact id, not the id with its suffix removed.
  assert.equal(Apps.findEntry(entries, 'foo'), null)
  assert.equal(Apps.findEntry(entries, 'foo.desktop'), null)
})

test('visibility maps handle own __proto__ keys without prototype changes', () => {
  const hidden = JSON.parse('{"__proto__":"only-show-in","constructor":"hidden"}')
  const entries = Apps.entriesFrom([
    { id: '__proto__', name: 'Proto' },
    { id: 'constructor', name: 'Constructor' },
    { id: 'kept', name: 'Kept' }
  ], hidden)
  assert.deepEqual(entries.map((entry) => entry.id), ['kept'])

  const parsed = Apps.parseProbe('{"hidden":{"__proto__":"not-show-in","constructor":"hidden"}}')
  assert.equal(Object.getPrototypeOf(parsed.hidden), Object.prototype)
  assert.equal(Object.prototype.hasOwnProperty.call(parsed.hidden, '__proto__'), true)
  assert.equal(parsed.hidden.__proto__, 'not-show-in')
  assert.equal(Object.prototype.hasOwnProperty.call(parsed.hidden, 'constructor'), true)
  assert.equal(parsed.hidden.constructor, 'hidden')
})

test('focus matching uses id, StartupWMClass, and live app id exactly', () => {
  const entry = { id: 'firefox', startupClass: 'Navigator' }
  const windows = [
    { address: 'aa', appId: 'firefox', focusHistoryID: 3 },
    { address: 'bb', className: 'Navigator', focusHistoryID: 1 },
    { address: 'cc', appId: 'firefox-esr', focusHistoryID: 0 },
    { address: 'dd', initialClass: 'FIREFOX', focusHistoryID: 2 },
    { address: 'ee', appId: 'other', focusHistoryID: 4 }
  ]
  const window = Apps.focusableWindow(windows, entry)
  assert.equal(window.address, 'bb')
  assert.equal(Apps.windowMatches({ address: 'x', className: 'navigator' }, entry), true)
  assert.equal(Apps.windowMatches({ address: 'x', appId: 'firefox-esr' }, entry), false)
  assert.equal(Apps.focusableWindow(windows, { id: 'missing' }), null)
  assert.equal(Apps.focusableWindow([{ address: 'x', appId: 'firefox' }], entry).address, 'x')
})

test('focus dispatch handles Hyprland classic and lua syntax', () => {
  assert.equal(Apps.focusDispatch('abc', false), 'focuswindow address:0xabc')
  assert.equal(Apps.focusDispatch('0xABC', false), 'focuswindow address:0xABC')
  assert.equal(Apps.focusDispatch('abc', true), 'hl.dsp.focus({ window = "address:0xabc" })')
  assert.equal(Apps.focusDispatch('', false), '')
  assert.equal(Apps.focusDispatch('0', false), '')
  assert.equal(Apps.focusDispatch('not-an-address', false), '')
})

test('terminal argv appends the entry command without a shell', () => {
  assert.deepEqual(Apps.terminalCommand(['foot'], ['nvim', 'a file']), ['foot', 'nvim', 'a file'])
  assert.deepEqual(
    Apps.terminalCommand(['wezterm', 'start', '--'], ['htop']),
    ['wezterm', 'start', '--', 'htop']
  )
  assert.deepEqual(Apps.terminalCommand([], ['htop']), null)
  assert.deepEqual(Apps.terminalCommand(['foot'], []), null)
})

test('terminal argv preserves empty and whitespace arguments exactly', () => {
  const command = ['printf', '', 'two  spaces', ' leading', 'trailing ']
  assert.deepEqual(Apps.argvList(command), command)
  assert.deepEqual(
    Apps.terminalCommand(['kitty', '--session= '], command),
    ['kitty', '--session= '].concat(command)
  )
  assert.deepEqual(Apps.terminalCommand([''], ['cmd']), ['', 'cmd'])
  assert.deepEqual(Apps.parseProbe(JSON.stringify({
    terminal: { command: ['foot', '', 'a b'] }
  })).terminal, ['foot', '', 'a b'])
})

test('helper output is parsed defensively', () => {
  const parsed = Apps.parseProbe(JSON.stringify({
    hidden: { foo: 'not-show-in', empty: '' },
    session: ['Hyprland'],
    terminal: { command: ['foot'], name: 'foot', source: 'PATH' }
  }))
  assert.deepEqual(parsed.hidden, { foo: 'not-show-in' })
  assert.deepEqual(parsed.session, ['Hyprland'])
  assert.deepEqual(parsed.terminal, ['foot'])

  assert.equal(Apps.parseProbe('not json').error, 'invalid helper output')
  assert.equal(Apps.parseProbe('[]').error, 'helper output is not an object')
  assert.deepEqual(Apps.parseProbe('{"terminal": null}').terminal, null)
})

test('component exposes the contract and keeps launch path portable', () => {
  const source = readFileSync(qmlPath, 'utf8')
  assert.match(source, /readonly property var entries/)
  assert.match(source, /function activate\(id, forceNew\)/)
  assert.match(source, /function refresh\(\)/)
  assert.match(source, /DesktopEntries\.applications\.values/)
  assert.match(source, /DesktopEntries\.byId/)
  assert.doesNotMatch(source, /key \+ "\.desktop"/)
  assert.match(source, /if \(!root\.probed\) return \[\]/)
  assert.match(source, /onApplicationsChanged\(\) \{\s*root\.revision\+\+\s*root\.startProbe\(\)/)
  assert.match(source, /Apps\.argvList\(desktop\.command\)/)
  assert.match(source, /Hyprland\.dispatch/)
  assert.match(source, /launcher_apps\.py/)
  assert.doesNotMatch(source, /omarchy-|gtk-launch|uwsm-app/)

  const helper = readFileSync(helperPath, 'utf8')
  assert.doesNotMatch(helper, /omarchy-|gtk-launch|uwsm-app/)
})
