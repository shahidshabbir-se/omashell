import QtQuick
import Quickshell
import qs.modules.launcher

// Offscreen harness for modules/launcher/LauncherState.qml. The runner
// (run-launcher-state-tests.sh) supplies a disposable XDG state directory and
// picks the phase with OMASHELL_LAUNCHER_STATE_PHASE.
ShellRoot {
  id: harness

  readonly property string phase: String(Quickshell.env("OMASHELL_LAUNCHER_STATE_PHASE") || "")

  property LauncherState store: LauncherState {}
  property bool finished: false
  property int savedCount: 0

  Connections {
    target: harness.store
    function onSaved() { harness.savedCount++ }
    function onSaveFailed(error) { harness.fail("save failed in phase " + harness.phase + ": " + error) }
  }

  Timer {
    id: globalTimeout
    interval: 15000
    running: true
    onTriggered: harness.fail("timeout in phase " + harness.phase)
  }

  Timer {
    id: pollTimer
    interval: 10
    repeat: false
    property var callback: null
    onTriggered: if (callback) callback()
  }

  Timer {
    id: delayTimer
    repeat: false
    property var callback: null
    onTriggered: if (callback) callback()
  }

  Item {
    Component.onCompleted: harness.start()
  }

  function finish(code) {
    if (harness.finished) return
    harness.finished = true
    globalTimeout.stop()
    Qt.exit(code)
  }

  function fail(message) {
    if (harness.finished) return
    console.log("TEST FAIL: " + message)
    finish(1)
  }

  function pass(message) {
    console.log("TEST PASS: " + message)
    finish(0)
  }

  function check(condition, message) {
    if (condition) {
      console.log("CHECK OK: " + message)
      return true
    }
    fail("failed check: " + message)
    return false
  }

  function waitUntil(description, predicate, callback, timeout) {
    var deadline = Date.now() + (timeout || 5000)
    function poll() {
      if (harness.finished) return
      var matched = false
      try {
        matched = !!predicate()
      } catch (e) {
        harness.fail("exception waiting for " + description + ": " + e)
        return
      }
      if (matched) {
        callback()
        return
      }
      if (Date.now() >= deadline) {
        harness.fail("timeout waiting for " + description)
        return
      }
      pollTimer.callback = poll
      pollTimer.restart()
    }
    poll()
  }

  function delay(milliseconds, callback) {
    delayTimer.interval = milliseconds
    delayTimer.callback = callback
    delayTimer.restart()
  }

  function waitLoaded(callback) {
    harness.waitUntil("state load", function() { return harness.store.loaded }, callback)
  }

  function waitForSave(baseline, callback) {
    harness.waitUntil("save", function() { return harness.savedCount > baseline }, callback)
  }

  function sampleState() {
    // Parsed JSON (like the on-disk document) can hold own `__proto__` keys;
    // object literals would instead set the prototype.
    return JSON.parse('{'
      + '"version": 1,'
      + '"usage": {'
      + '"firefox": {"anchor": 1800000000, "openedAt": 1800000000000,'
      + '  "searchTerms": [{"term": "web", "at": 1800000000000}]},'
      + '"bad": {"anchor": "nope", "openedAt": 5},'
      + '"ghost": {"anchor": -5},'
      + '"": {"anchor": 5},'
      + '"__proto__": {"anchor": 7, "openedAt": 7000},'
      + '"constructor": {"anchor": 8, "openedAt": 8000},'
      + '"prototype": {"anchor": 9, "openedAt": 9000}'
      + '},'
      + '"preferences": {'
      + '"aliases": {"firefox": "  web  ", "": "x", "term": 3,'
      + '  "__proto__": "evil", "constructor": "evil"},'
      + '"favorites": ["firefox", "firefox", "", 7],'
      + '"disabled": ["noise", "noise"]'
      + '}}')
  }

  function checkNormalizedState() {
    var state = harness.store.state
    check(state.version === 1, "document version is 1")
    check(Object.keys(state.usage).length === 1, "only valid usage entries are kept")
    check(state.usage.bad === undefined, "usage entry with a string anchor is dropped")
    check(state.usage.ghost === undefined, "usage entry with a negative anchor is dropped")
    check(state.usage.firefox !== undefined, "valid usage entry is kept")
    check(state.usage.firefox.searchTerms.length === 1, "valid search term is kept")
    check(harness.store.usageFor("firefox") !== null, "usageFor finds a stored id")
    check(harness.store.usageFor("missing") === null, "usageFor returns null for unknown ids")
    check(state.preferences.aliases.firefox === "web", "alias is trimmed")
    check(!Object.prototype.hasOwnProperty.call(state.preferences.aliases, "term"),
      "non-string alias is dropped")
    check(state.preferences.favorites.length === 1 && state.preferences.favorites[0] === "firefox",
      "favorites are deduplicated and filtered")
    check(state.preferences.disabled.length === 1 && state.preferences.disabled[0] === "noise",
      "disabled list is deduplicated")

    check(!Object.prototype.hasOwnProperty.call(state.usage, "__proto__"),
      "a __proto__ usage id is rejected")
    check(!Object.prototype.hasOwnProperty.call(state.usage, "constructor"),
      "a constructor usage id is rejected")
    check(!Object.prototype.hasOwnProperty.call(state.usage, "prototype"),
      "a prototype usage id is rejected")
    check(!Object.prototype.hasOwnProperty.call(state.preferences.aliases, "__proto__"),
      "a __proto__ alias key is rejected")
    check(!Object.prototype.hasOwnProperty.call(state.preferences.aliases, "constructor"),
      "a constructor alias key is rejected")
    var probe = {}
    check(probe.anchor === undefined && probe.firefox === undefined,
      "rejected map keys do not pollute Object.prototype")
    check(state.usage.anchor === undefined,
      "the usage map prototype is not replaced by a __proto__ entry")
  }

  function writeSample() {
    var before = harness.savedCount
    check(harness.store.update(harness.sampleState()) === true, "update reports a change")
    check(harness.store.update(harness.sampleState()) === false, "unchanged update reports no change")
    harness.checkNormalizedState()
    check(harness.store.flush() === true, "flush starts a write")
    harness.waitForSave(before, function() { harness.pass("saved " + harness.phase) })
  }

  function start() {
    var store = harness.store
    if (harness.phase === "preload") {
      check(store.loaded === false, "document has not loaded yet")
      check(store.update(harness.sampleState()) === true, "a pre-load update is accepted")
      harness.waitLoaded(function() {
        check(store.usageFor("firefox") !== null, "the pre-load usage entry survives loading")
        check(store.usageFor("seeded") !== null, "the pre-load update merges with existing usage")
        check(store.state.preferences.favorites.indexOf("seeded") !== -1,
          "the pre-load update merges with existing favorites")
        harness.waitForSave(0, function() { harness.pass("preload") })
      })
      return
    }

    if (harness.phase === "nodir") {
      check(store.available === false, "no state directory without XDG_STATE_HOME or HOME")
      check(store.statePath === "", "no state path without a state directory")
      check(store.canPersist === false, "cannot persist without a state directory")
      harness.waitLoaded(function() {
        check(store.update(harness.sampleState()) === true, "memory-only update is accepted")
        check(store.usageFor("firefox") !== null, "memory-only state is readable")
        check(store.flush() === false, "flush is a no-op without a state directory")
        check(harness.savedCount === 0, "nothing is saved without a state directory")
        harness.pass("nodir")
      })
      return
    }

    if (harness.phase === "missing") {
      harness.waitLoaded(function() {
        check(store.malformed === false, "a missing document is not malformed")
        check(JSON.stringify(store.state) === JSON.stringify(store.defaultState()),
          "a missing document yields defaults")
        check(store.canPersist === true, "a missing document can be created later")
        harness.delay(250, function() {
          check(harness.savedCount === 0, "loading a missing document does not write one")
          harness.pass("missing")
        })
      })
      return
    }

    if (harness.phase === "write" || harness.phase === "malformed") {
      harness.waitLoaded(function() {
        if (harness.phase === "malformed") {
          check(store.malformed === true, "a malformed document is reported")
          check(JSON.stringify(store.state) === JSON.stringify(store.defaultState()),
            "a malformed document yields defaults")
        }
        harness.writeSample()
      })
      return
    }

    if (harness.phase === "read" || harness.phase === "verify") {
      harness.waitLoaded(function() {
        check(store.malformed === false, "a seeded document loads cleanly")
        check(store.readOnly === false, "a seeded document is writable")
        harness.checkNormalizedState()
        harness.delay(250, function() {
          check(harness.savedCount === 0, "loading does not rewrite an existing document")
          harness.pass("read")
        })
      })
      return
    }

    if (harness.phase === "future") {
      harness.waitLoaded(function() {
        check(store.unsupportedFormat === true, "a newer document version is detected")
        check(store.readOnly === true, "a newer document version is read-only")
        check(store.canPersist === false, "a newer document version is not persisted")
        check(store.update(harness.sampleState()) === true, "in-memory update still works")
        check(store.flush() === false, "flush refuses to overwrite a newer document")
        harness.delay(300, function() {
          check(harness.savedCount === 0, "nothing is saved over a newer document")
          harness.pass("future")
        })
      })
      return
    }

    if (harness.phase === "unreadable") {
      harness.waitLoaded(function() {
        check(store.malformed === false, "an unreadable document is not malformed")
        check(store.unreadable === true, "an unreadable document is reported")
        check(store.readOnly === true, "an unreadable document is read-only")
        check(store.canPersist === false, "an unreadable document cannot be persisted")
        check(store.update(harness.sampleState()) === true, "in-memory update still works")
        check(store.flush() === false, "flush refuses to overwrite an unreadable document")
        harness.delay(300, function() {
          check(harness.savedCount === 0, "nothing is saved over an unreadable document")
          harness.pass("unreadable")
        })
      })
      return
    }

    if (harness.phase === "fallback") {
      harness.waitLoaded(function() {
        var home = String(Quickshell.env("HOME") || "")
        check(store.statePath === home + "/.local/state/omashell/launcher/launcher.json",
          "state path falls back to HOME/.local/state")
        harness.writeSample()
      })
      return
    }

    harness.fail("unknown phase '" + harness.phase + "'")
  }
}
